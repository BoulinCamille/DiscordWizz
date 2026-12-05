# Wizz - fenêtre d'installation / désinstallation (Windows Forms, PowerShell 5.1).
# ENCODAGE : UTF-8 AVEC BOM (obligatoire : Windows PowerShell 5.1 ne lit l'UTF-8 que s'il y a un BOM), fins de ligne CRLF.
# Seuls les textes affichés dans la fenêtre portent des accents ; les moteurs et les .bat/.vbs restent en ASCII pur.
#
# Lancee par Wizz-Installateur.vbs (appele par Wizz-Installateur.bat), sans console visible (voir Hide-OwnConsole). Deux boutons : "Installer Wizz" et
# "Desinstaller (Wizz + BetterDiscord)". La fenetre ne contient AUCUNE logique d'installation : elle
# lance le moteur (install-windows.ps1 ou uninstall-windows.ps1, TOUJOURS dans le meme dossier que
# cette fenetre, jamais ailleurs) dans un PROCESSUS ENFANT
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File <moteur>     (WIZZ_NO_PAUSE=1)
# dont la sortie standard + erreur est lue en arriere-plan (classe C# WizzProcRunner) et placee dans une
# file thread-safe (ConcurrentQueue) ; un Timer Windows Forms vide la file dans le journal : aucun
# controle n'est jamais modifie depuis un autre thread. La fin du moteur est detectee en bouclant sur
# HasExited (jamais WaitForExit sans delai : un petit-enfant, par exemple le Discord relance, peut garder
# les tubes ouverts pour toujours), puis ~2 s de purge de la sortie restante. L'enfant ne herite d'aucune
# variable WIZZ_* sauf WIZZ_NO_PAUSE.
#
# EXCLUSION MUTUELLE : les moteurs prennent le mutex "Local\Wizz-Installer". La fenetre ne le prend PAS (son
# enfant, un autre processus, ne pourrait plus le prendre) : elle refuse de lancer un 2e moteur tant que le
# sien tourne, et verifie (Test-InstallerBusy : prise puis liberation immediate) qu'aucun autre processus ne
# le tient avant de lancer.
#
# Avant toute action, une boite de confirmation. Pour la desinstallation, le plan est obtenu par
# "uninstall-windows.ps1 -PlanOnly" (lecture seule, aucun effet de bord) dans un processus enfant.
#
# WIZZ_LIB_ONLY=1 : charge uniquement les fonctions (pour les tests), n'affiche aucune fenetre et NE DETACHE
# ni ne masque aucune console (Hide-OwnConsole refuse de s'executer dans ce mode).
# Aucune autre variable d'environnement ne modifie le comportement (en particulier le moteur n'est
# jamais cherche ailleurs que dans le dossier de ce script).

$ErrorActionPreference = 'Stop'

$script:GuiDir = $PSScriptRoot
$script:AppTitle = 'Wizz - Installateur'
$script:GuiState = @{ Running = $false; Kind = ''; Runner = $null; Queue = $null; Ui = $null; Timer = $null; LastExit = $null; Tail = $null }
$script:MessageHandler = $null   # crochet de TEST (jamais defini en production) : remplace toute boite de dialogue

$script:RunnerSource = @'
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
using System.Threading;

public class WizzProcRunner
{
    public readonly ConcurrentQueue<string> Lines;
    public Process Proc;
    private volatile bool done;
    private int exitCode = -1;
    private int pid;
    private int lineCount;

    public WizzProcRunner(ConcurrentQueue<string> lines) { Lines = lines; }

    public bool Done { get { return done; } }
    public int ExitCode { get { return exitCode; } }
    public int Pid { get { return pid; } }

    public void Start(string file, string args, string workDir, string[] envNames, string[] envValues, Encoding enc)
    {
        ProcessStartInfo psi = new ProcessStartInfo(file, args);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.RedirectStandardInput = true;
        if (enc != null) { psi.StandardOutputEncoding = enc; psi.StandardErrorEncoding = enc; }
        if (!string.IsNullOrEmpty(workDir)) { psi.WorkingDirectory = workDir; }
        // L'enfant n'herite d'aucune variable WIZZ_* (sauf WIZZ_NO_PAUSE, fixee plus bas).
        System.Collections.Generic.List<string> drop = new System.Collections.Generic.List<string>();
        foreach (string k in psi.EnvironmentVariables.Keys)
        {
            if (k.StartsWith("WIZZ_", StringComparison.OrdinalIgnoreCase) && !k.Equals("WIZZ_NO_PAUSE", StringComparison.OrdinalIgnoreCase)) { drop.Add(k); }
        }
        foreach (string k in drop) { psi.EnvironmentVariables.Remove(k); }
        if (envNames != null)
        {
            for (int i = 0; i < envNames.Length; i++) { psi.EnvironmentVariables[envNames[i]] = envValues[i]; }
        }
        Process p = new Process();
        p.StartInfo = psi;
        p.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) { Lines.Enqueue(e.Data); Interlocked.Increment(ref lineCount); } };
        p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) { Lines.Enqueue(e.Data); Interlocked.Increment(ref lineCount); } };
        p.Start();
        Proc = p;
        pid = p.Id;
        try { p.StandardInput.Close(); } catch (Exception) { }
        p.BeginOutputReadLine();
        p.BeginErrorReadLine();
        Thread t = new Thread(delegate()
        {
            try
            {
                // Jamais WaitForExit sans delai : il attend la fermeture des tubes, que le moteur ou un
                // petit-enfant (Discord relance) peut garder ouverts indefiniment.
                while (!p.HasExited) { Thread.Sleep(100); }
                exitCode = p.ExitCode;
                // Purge : on laisse arriver la sortie encore en route (300 ms de silence, 2 s au plus).
                int last = Thread.VolatileRead(ref lineCount);
                int quiet = 0;
                for (int i = 0; (i < 20) && (quiet < 3); i++)
                {
                    Thread.Sleep(100);
                    int now = Thread.VolatileRead(ref lineCount);
                    if (now == last) { quiet++; } else { quiet = 0; last = now; }
                }
            }
            catch (Exception) { exitCode = -1; }
            done = true;
        });
        t.IsBackground = true;
        t.Start();
    }

    public void Kill()
    {
        try { if (Proc != null && !Proc.HasExited) { Proc.Kill(); } } catch (Exception) { }
    }
}
'@

# ---------- Console cachee ----------

# Windows Terminal (terminal par defaut de Windows 11) ignore -WindowStyle Hidden : la console de PowerShell
# reste visible. On detache donc la console du processus (FreeConsole) apres l'avoir masquee (ShowWindow SW_HIDE),
# mais SEULEMENT si ce processus est le seul attache a cette console (GetConsoleProcessList = 1) : lance depuis
# le terminal de l'utilisateur, on ne touche a rien. Le moteur enfant est lance avec CreateNoWindow + redirections.
$script:ConsoleSource = @'
using System;
using System.Runtime.InteropServices;

public static class WizzConsole
{
    [DllImport("kernel32.dll")] private static extern IntPtr GetConsoleWindow();
    [DllImport("kernel32.dll")] private static extern bool FreeConsole();
    [DllImport("kernel32.dll")] private static extern uint GetConsoleProcessList(uint[] list, uint count);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    // Renvoie un court texte d'etat : "none" (pas de console), "shared" (console partagee : rien fait),
    // "hidden+freed" (masquee puis detachee).
    public static string Hide()
    {
        IntPtr h = GetConsoleWindow();
        uint[] list = new uint[8];
        uint n = GetConsoleProcessList(list, (uint)list.Length);
        if (n == 0) { return "none"; }
        if (n > 1) { return "shared"; }
        if (h != IntPtr.Zero) { ShowWindow(h, 0); }
        FreeConsole();
        return "hidden+freed";
    }
}
'@

function Hide-OwnConsole {
    # Masque puis detache la console de ce processus. Ne leve JAMAIS d'exception. Renvoie un texte d'etat.
    # Inoperant sous WIZZ_LIB_ONLY=1 (tests) : le processus de test n'est jamais detache.
    if ($env:WIZZ_LIB_ONLY -eq '1') { return 'lib-only' }
    try {
        if (-not ('WizzConsole' -as [type])) { Add-Type -TypeDefinition $script:ConsoleSource -ErrorAction Stop }
        return [string][WizzConsole]::Hide()
    } catch { return 'error' }
}

# ---------- Utilitaires ----------

function Get-NormPath([string]$p) {
    try { return [IO.Path]::GetFullPath($p).TrimEnd('\', '/') } catch { return $p.TrimEnd('\', '/') }
}

function Initialize-GuiAssemblies {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
}

function Initialize-Runner {
    if ('WizzProcRunner' -as [type]) { return }
    Add-Type -TypeDefinition $script:RunnerSource -ReferencedAssemblies 'System.dll'
}

function New-LineQueue {
    # La virgule empeche PowerShell de "derouler" la file en sortie de fonction.
    return , (New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]')
}

function Read-QueuedLines($Queue, $Sink, [int]$Max = 400) {
    # Vide (au plus $Max lignes) la file dans $Sink (ArrayList). Renvoie le nombre de lignes lues.
    $n = 0
    $line = $null
    while (($n -lt $Max) -and $Queue.TryDequeue([ref]$line)) {
        [void]$Sink.Add([string]$line)
        $n++
    }
    return $n
}

function Show-Message([string]$Text, [string]$Title = '', [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    # SEUL point d'entree des boites de dialogue. Renvoie 'OK' / 'Yes' / 'No' (nom de l'enum DialogResult).
    if (-not $Title) { $Title = $script:AppTitle }
    if ($null -ne $script:MessageHandler) { return [string](& $script:MessageHandler $Text $Title $Buttons $Icon) }
    Initialize-GuiAssemblies
    $b = [System.Windows.Forms.MessageBoxButtons]$Buttons
    $i = [System.Windows.Forms.MessageBoxIcon]$Icon
    $owner = $null
    if ($script:GuiState.Ui -and $script:GuiState.Ui.Form -and $script:GuiState.Ui.Form.Visible) { $owner = $script:GuiState.Ui.Form }
    if ($owner) { return [string][System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title, $b, $i) }
    return [string][System.Windows.Forms.MessageBox]::Show($Text, $Title, $b, $i)
}

function Test-InstallerBusy {
    # Vrai si une autre installation / desinstallation (un autre processus) tient le mutex "Local\Wizz-Installer".
    # Le mutex est pris puis relache aussitot : la fenetre ne le garde jamais (son enfant doit pouvoir le prendre).
    # En cas d'erreur, on refuse par prudence.
    $m = $null
    try {
        $m = New-Object System.Threading.Mutex($false, 'Local\Wizz-Installer')
        $got = $false
        try { $got = $m.WaitOne(0) } catch {
            $ex = $_.Exception
            if (($ex -is [System.Threading.AbandonedMutexException]) -or ($ex.InnerException -is [System.Threading.AbandonedMutexException])) { $got = $true } else { throw }
        }
        if ($got) { try { $m.ReleaseMutex() } catch { }; return $false }
        return $true
    } catch { return $true } finally { if ($m) { try { $m.Dispose() } catch { } } }
}

$script:BusyText = 'Une installation ou désinstallation est déjà en cours (dans une autre fenêtre ou un autre script Wizz). Attends sa fin, puis recommence. Rien n''a été modifié.'

# ---------- Moteur : recherche et lancement ----------

function Get-EnginePath([string]$Kind) {
    # Le moteur est cherche UNIQUEMENT dans le dossier de cette fenetre (pas de variable d'environnement,
    # pas de dossier courant, pas de PATH).
    if ($Kind -eq 'install') { return (Join-Path $script:GuiDir 'install-windows.ps1') }
    if ($Kind -eq 'uninstall') { return (Join-Path $script:GuiDir 'uninstall-windows.ps1') }
    throw ('Type d''action inconnu : ' + $Kind)
}

function Get-PowerShellExe {
    $p = ''
    if ($env:SystemRoot) { $p = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) { return $p }
    return 'powershell.exe'
}

function Start-EngineRun {
    # Lance un moteur (.ps1 situe dans le dossier de la fenetre) dans un processus enfant, SANS bloquer.
    # Chaque ligne de sortie (standard + erreur) est placee dans $Queue (ConcurrentQueue[string]).
    # Renvoie l'objet WizzProcRunner : .Done (bool), .ExitCode (int, valable quand Done), .Kill().
    param(
        [Parameter(Mandatory = $true)][string]$EnginePath,
        [string[]]$EngineArgs = @(),
        [Parameter(Mandatory = $true)]$Queue,
        [string]$PowerShellExe = ''
    )
    $full = [IO.Path]::GetFullPath($EnginePath)
    if ((Get-NormPath (Split-Path -Parent $full)) -ine (Get-NormPath $script:GuiDir)) {
        throw ('Moteur refusé : il doit se trouver dans le dossier de la fenêtre (' + $script:GuiDir + ').')
    }
    if ([IO.Path]::GetExtension($full) -ine '.ps1') { throw 'Moteur refusé : seul un script .ps1 est lancé.' }
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw ('Moteur introuvable : ' + $full) }
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $full + '"'
    foreach ($a in @($EngineArgs)) {
        if ($a -notmatch '^-?[A-Za-z0-9]+$') { throw ('Argument refusé : ' + $a) }
        $argLine += ' ' + $a
    }
    if (-not $PowerShellExe) { $PowerShellExe = Get-PowerShellExe }
    Initialize-Runner
    $enc = $null
    try { $enc = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) } catch { $enc = $null }
    $runner = [WizzProcRunner]::new($Queue)
    $runner.Start($PowerShellExe, $argLine, $script:GuiDir, [string[]]@('WIZZ_NO_PAUSE'), [string[]]@('1'), $enc)
    return $runner
}

function ConvertFrom-PlanLines($Lines) {
    # Lit les lignes "PLAN-xxx=valeur" ecrites par uninstall-windows.ps1 -PlanOnly.
    $p = @{ Found = $false; Injected = 0; Unknown = 0; OtherUse = 0; Wizz = $false; Others = @(); Nothing = $false }
    foreach ($l in @($Lines)) {
        $s = [string]$l
        if ($s -match '^PLAN-INJECTED=(\d+)\s*$') { $p.Injected = [int]$Matches[1]; $p.Found = $true }
        elseif ($s -match '^PLAN-UNKNOWN=(\d+)\s*$') { $p.Unknown = [int]$Matches[1] }
        elseif ($s -match '^PLAN-OTHERUSE=(\d+)\s*$') { $p.OtherUse = [int]$Matches[1] }
        elseif ($s -match '^PLAN-WIZZ=(\d+)\s*$') { $p.Wizz = ([int]$Matches[1] -gt 0) }
        elseif ($s -match '^PLAN-NOTHING=(\d+)\s*$') { $p.Nothing = ([int]$Matches[1] -gt 0) }
        elseif ($s -match '^PLAN-OTHERS=(.*)$') { $p.Others = @(($Matches[1] -split '\|') | Where-Object { $_ -and $_.Trim() }) }
    }
    return $p
}

function Invoke-PlanQuery {
    # Execute "uninstall-windows.ps1 -PlanOnly" (lecture seule) et attend la fin (delai max). Renvoie
    # @{ Ok; ExitCode; Lines; Plan }. $Pump : scriptblock appele pendant l'attente (DoEvents dans la fenetre).
    param([Parameter(Mandatory = $true)][string]$EnginePath, [int]$TimeoutSec = 40, [scriptblock]$Pump = $null, [string]$PowerShellExe = '')
    $q = New-LineQueue
    $res = @{ Ok = $false; ExitCode = -1; Lines = @(); Plan = $null }
    $run = Start-EngineRun -EnginePath $EnginePath -EngineArgs @('-PlanOnly') -Queue $q -PowerShellExe $PowerShellExe
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((-not $run.Done) -and ($sw.Elapsed.TotalSeconds -lt $TimeoutSec)) {
        Start-Sleep -Milliseconds 40
        if ($Pump) { & $Pump }
    }
    if (-not $run.Done) { $run.Kill(); $res.ExitCode = -2 }
    else { $res.ExitCode = [int]$run.ExitCode }
    $all = New-Object System.Collections.ArrayList
    [void](Read-QueuedLines $q $all 100000)
    $res.Lines = @($all.ToArray())
    $res.Plan = ConvertFrom-PlanLines $res.Lines
    $res.Ok = (($res.ExitCode -eq 0) -and $res.Plan.Found)
    return $res
}

function Get-ConfirmText([string]$Kind, $Plan) {
    $nl = "`r`n"
    if ($Kind -eq 'install') {
        return ('Discord va être fermé puis relancé s''il tourne. BetterDiscord sera installé si besoin.' + $nl + $nl +
            'Si BetterDiscord manque, l''outil officiel de BetterDiscord est téléchargé depuis GitHub (vérifié par SHA256). Le plugin Wizz est ensuite copié.' + $nl + $nl +
            'Continuer ?')
    }
    $t = 'Cette opération va retirer de ton PC :' + $nl +
        '  - le plugin Wizz' + $nl +
        '  - BetterDiscord (Discord est remis dans son état d''origine)' + $nl + $nl +
        'Tes réglages BetterDiscord et tes autres plugins / thèmes ne sont pas supprimés.' + $nl + $nl +
        'Discord va être fermé puis relancé s''il tourne.'
    if ($Plan -and (@($Plan.Others).Count -gt 0)) {
        $t += $nl + $nl + 'ATTENTION : d''autres plugins / thèmes ont été détectés (' + ((@($Plan.Others)) -join ', ') + '). ' +
            'Ils seront CONSERVÉS dans leur dossier, mais ne fonctionneront plus tant que BetterDiscord n''est pas réinstallé.'
    }
    if ($Plan -and ($Plan.Unknown -gt 0)) {
        $t += $nl + $nl + 'ATTENTION : ' + $Plan.Unknown + ' version(s) de Discord sont dans un état inconnu : elles ne seront pas modifiées (le journal donnera la réparation manuelle).'
    }
    if ($Plan -and ($Plan.OtherUse -gt 0)) {
        $t += $nl + $nl + 'ATTENTION : BetterDiscord est aussi utilisé ailleurs (' + $Plan.OtherUse + ' élément(s) détecté(s) : autre canal Discord ou installateur officiel). betterdiscord.asar et ton dossier BetterDiscord seront CONSERVÉS et le résultat sera "partiel".'
    }
    $t += $nl + $nl + 'Continuer ?'
    return $t
}

# ---------- Etat de la fenetre ----------

function Set-StatusLabel([string]$Text, [string]$Tone = '') {
    $ui = $script:GuiState.Ui
    if (-not $ui) { return }
    $ui.Status.Text = $Text
    if ($Tone -eq 'ok') { $ui.Status.ForeColor = [System.Drawing.Color]::FromArgb(0, 128, 0) }
    elseif ($Tone -eq 'partial') { $ui.Status.ForeColor = [System.Drawing.Color]::FromArgb(204, 102, 0) }
    elseif ($Tone -eq 'error') { $ui.Status.ForeColor = [System.Drawing.Color]::FromArgb(200, 0, 0) }
    else { $ui.Status.ForeColor = [System.Drawing.SystemColors]::ControlText }
}

function Set-UiBusy([bool]$Busy) {
    $st = $script:GuiState
    $ui = $st.Ui
    $st.Running = $Busy
    if (-not $ui) { return }
    $ui.BtnInstall.Enabled = (-not $Busy)
    $ui.BtnUninstall.Enabled = (-not $Busy)
    $ui.BtnClose.Enabled = (-not $Busy)
    if ($Busy) {
        $ui.Progress.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
        $ui.Progress.MarqueeAnimationSpeed = 30
    } else {
        $ui.Progress.MarqueeAnimationSpeed = 0
        $ui.Progress.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
        $ui.Progress.Value = 0
    }
}

function Add-LogLines($Lines) {
    $ui = $script:GuiState.Ui
    $arr = @($Lines)
    if ($arr.Count -eq 0) { return }
    if ($ui) { $ui.Log.AppendText((($arr -join "`r`n") + "`r`n")) }
    $tail = $script:GuiState.Tail
    if ($null -ne $tail) { foreach ($l in $arr) { [void]$tail.Add([string]$l) }; while ($tail.Count -gt 80) { $tail.RemoveAt(0) } }
}

function Invoke-FormClosingGuard($E) {
    # Refuse la fermeture tant que le moteur tourne.
    if ($script:GuiState.Running) {
        $E.Cancel = $true
        [void](Show-Message 'Une opération est en cours. Attends la fin (le bouton Fermer se réactive) avant de fermer la fenêtre.' '' 'OK' 'Warning')
    }
}

function Get-RemainingFromLog($Lines) {
    # Relit, dans le journal, la liste "  - xxx" qui suit la derniere ligne "... reste a faire a la main :"
    # ecrite par le desinstalleur (resultat partiel, code 2).
    $arr = @($Lines)
    $idx = -1
    for ($i = 0; $i -lt $arr.Count; $i++) { if ([string]$arr[$i] -match 'reste a faire a la main') { $idx = $i } }
    $out = New-Object System.Collections.ArrayList
    if ($idx -ge 0) {
        for ($j = $idx + 1; $j -lt $arr.Count; $j++) {
            if ([string]$arr[$j] -match '^\s{2}-\s+(.+)$') { [void]$out.Add($Matches[1].Trim()) } else { break }
        }
    }
    return @($out.ToArray())   # les appelants enveloppent l'appel dans @(...) : tableau meme vide ou a un element
}

function Complete-Run {
    $st = $script:GuiState
    $code = -1
    if ($st.Runner) { $code = [int]$st.Runner.ExitCode }
    $kind = [string]$st.Kind
    if ($st.Timer) { $st.Timer.Stop() }
    $st.Runner = $null
    $st.LastExit = $code
    Set-UiBusy $false
    if ($code -eq 0) {
        Set-StatusLabel 'Terminé' 'ok'
        if ($kind -eq 'uninstall') { [void](Show-Message 'Désinstallation terminée. Wizz et BetterDiscord ont été retirés (le journal détaille ce qui a été conservé).' '' 'OK' 'Information') }
        else { [void](Show-Message 'Installation terminée. Dans Discord : Paramètres > Plugins > vérifie que Wizz est actif (Ctrl+R recharge Discord).' '' 'OK' 'Information') }
    } elseif (($code -eq 2) -and ($kind -eq 'uninstall')) {
        Set-StatusLabel 'Partiel (voir le journal)' 'partial'
        $items = @(Get-RemainingFromLog $st.Tail)
        $nl = "`r`n"
        $txt = 'Désinstallation PARTIELLE. Ce qui pouvait être retiré l''a été, mais BetterDiscord peut rester actif.' + $nl + $nl + 'Reste à faire à la main :'
        if ($items.Count -eq 0) { $txt += $nl + '  (voir la liste dans le journal)' }
        foreach ($it in ($items | Select-Object -First 8)) { $txt += $nl + '  - ' + $it }
        if ($items.Count -gt 8) { $txt += $nl + '  ... (' + ($items.Count - 8) + ' autre(s) dans le journal)' }
        [void](Show-Message $txt '' 'OK' 'Warning')
    } else {
        Set-StatusLabel 'Échec (voir le journal)' 'error'
        [void](Show-Message ('L''opération a échoué (code ' + $code + '). Lis le journal dans la fenêtre : il indique la cause et la réparation manuelle.') '' 'OK' 'Error')
    }
}

function Invoke-UiTick {
    # Appele par le Timer Windows Forms (thread de l'interface) : vide la file dans le journal.
    $st = $script:GuiState
    if (-not $st.Runner) { return }
    $done = [bool]$st.Runner.Done
    $sink = New-Object System.Collections.ArrayList
    [void](Read-QueuedLines $st.Queue $sink 400)
    if ($sink.Count -gt 0) { Add-LogLines @($sink.ToArray()) }
    if ($done -and $st.Queue.IsEmpty) { Complete-Run }
}

function Start-Run([string]$Kind, [string]$Engine) {
    $st = $script:GuiState
    if ($st.Running -or ($st.Runner -and (-not $st.Runner.Done))) { return }
    if (Test-InstallerBusy) { [void](Show-Message $script:BusyText '' 'OK' 'Warning'); return }
    $q = New-LineQueue
    $runner = $null
    $engArgs = @()
    if ($Kind -eq 'uninstall') { $engArgs = @('-Yes') }   # la confirmation vient d'etre donnee dans la fenetre
    try {
        $runner = Start-EngineRun -EnginePath $Engine -EngineArgs $engArgs -Queue $q
    } catch {
        [void](Show-Message ('Impossible de lancer l''opération : ' + $_.Exception.Message) '' 'OK' 'Error')
        return
    }
    $st.Queue = $q
    $st.Runner = $runner
    $st.Kind = $Kind
    $st.Tail = New-Object System.Collections.ArrayList
    if ($st.Ui) { $st.Ui.Log.Clear() }
    Add-LogLines @('> Lancement : ' + (Split-Path -Leaf $Engine))
    Set-UiBusy $true
    Set-StatusLabel $(if ($Kind -eq 'uninstall') { 'Désinstallation en cours...' } else { 'Installation en cours...' })
    if ($st.Timer) { $st.Timer.Start() }
}

function Start-Action([string]$Kind) {
    # Clic sur un bouton : verifications, boite de confirmation, puis lancement du moteur.
    $st = $script:GuiState
    if ($st.Running) { return }
    if (Test-InstallerBusy) { [void](Show-Message $script:BusyText '' 'OK' 'Warning'); return }
    $engine = Get-EnginePath $Kind
    if (-not (Test-Path -LiteralPath $engine -PathType Leaf)) {
        [void](Show-Message ('Fichier introuvable à côté de la fenêtre : ' + (Split-Path -Leaf $engine) + '. Dézippe TOUT le contenu de l''archive dans un dossier, puis relance.') '' 'OK' 'Error')
        return
    }
    $plan = $null
    if ($Kind -eq 'install') {
        if (-not (Test-Path -LiteralPath (Join-Path $script:GuiDir 'Wizz.plugin.js') -PathType Leaf)) {
            [void](Show-Message 'Wizz.plugin.js est introuvable à côté de la fenêtre. Dézippe TOUT le contenu de l''archive dans un dossier, puis relance.' '' 'OK' 'Error')
            return
        }
    } else {
        Set-UiBusy $true
        Set-StatusLabel 'Analyse en cours (lecture seule)...'
        $pr = $null
        try {
            $pr = Invoke-PlanQuery -EnginePath $engine -Pump { [System.Windows.Forms.Application]::DoEvents() }
        } catch {
            $pr = @{ Ok = $false; ExitCode = -1; Lines = @($_.Exception.Message); Plan = $null }
        } finally {
            Set-UiBusy $false
            Set-StatusLabel ''
        }
        if (-not $pr.Ok) {
            $tail = (@($pr.Lines) | Select-Object -Last 8) -join "`r`n"
            [void](Show-Message ('Impossible d''analyser l''état actuel (rien n''a été modifié).' + "`r`n`r`n" + $tail) '' 'OK' 'Error')
            return
        }
        $plan = $pr.Plan
        if ($plan.Nothing) {
            # Un etat inconnu ou une autre installation est teste AVANT : jamais "deja dans son etat d'origine" dans ce cas.
            if (($plan.Unknown -gt 0) -or ($plan.OtherUse -gt 0)) {
                $why = @()
                if ($plan.Unknown -gt 0) { $why += ($plan.Unknown.ToString() + ' version(s) de Discord sont dans un état inconnu') }
                if ($plan.OtherUse -gt 0) { $why += 'BetterDiscord est aussi utilisé ailleurs (autre canal Discord ou installateur officiel)' }
                [void](Show-Message ('Rien n''a pu être désinstallé automatiquement : ' + ($why -join ' ; ') + '. Aucun fichier n''a été modifié. Lance desinstaller-windows.bat pour voir le détail et la réparation manuelle.') '' 'OK' 'Warning')
            } else {
                [void](Show-Message 'Rien à désinstaller : Discord est déjà dans son état d''origine et Wizz est absent.' '' 'OK' 'Information')
            }
            return
        }
    }
    $answer = Show-Message (Get-ConfirmText $Kind $plan) '' 'YesNo' 'Question'
    if ($answer -ne 'Yes') { return }
    Start-Run $Kind $engine
}

# ---------- Construction de la fenetre (rien n'est affiche ici) ----------

function New-MainForm {
    Initialize-GuiAssemblies
    $form = New-Object System.Windows.Forms.Form
    $form.Text = $script:AppTitle
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $form.ClientSize = New-Object System.Drawing.Size(700, 520)
    $form.MinimumSize = New-Object System.Drawing.Size(560, 440)
    $form.MaximizeBox = $true

    $tbl = New-Object System.Windows.Forms.TableLayoutPanel
    $tbl.Name = 'layout'
    $tbl.Dock = [System.Windows.Forms.DockStyle]::Fill
    $tbl.ColumnCount = 1
    $tbl.RowCount = 6
    $tbl.Padding = New-Object System.Windows.Forms.Padding(12)
    [void]$tbl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    foreach ($h in @(64, 46, 26, 18)) {
        [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, $h)))
    }
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 44)))

    $intro = New-Object System.Windows.Forms.Label
    $intro.Name = 'lblIntro'
    $intro.Dock = [System.Windows.Forms.DockStyle]::Fill
    $intro.Text = 'Wizz fait trembler Discord et joue un son quand un ami t''envoie un wizz, comme sur MSN Messenger. Cet assistant installe BetterDiscord si besoin puis le plugin Wizz, ou retire Wizz et BetterDiscord. Discord sera fermé puis relancé s''il tourne.'

    $flow = New-Object System.Windows.Forms.FlowLayoutPanel
    $flow.Name = 'flowButtons'
    $flow.Dock = [System.Windows.Forms.DockStyle]::Fill
    $flow.WrapContents = $false

    $btnInstall = New-Object System.Windows.Forms.Button
    $btnInstall.Name = 'btnInstall'
    $btnInstall.Text = 'Installer Wizz'
    $btnInstall.Size = New-Object System.Drawing.Size(190, 34)

    $btnUninstall = New-Object System.Windows.Forms.Button
    $btnUninstall.Name = 'btnUninstall'
    $btnUninstall.Text = 'Désinstaller (Wizz + BetterDiscord)'
    $btnUninstall.Size = New-Object System.Drawing.Size(280, 34)
    $flow.Controls.Add($btnInstall)
    $flow.Controls.Add($btnUninstall)

    $status = New-Object System.Windows.Forms.Label
    $status.Name = 'lblStatus'
    $status.Dock = [System.Windows.Forms.DockStyle]::Fill
    $status.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $status.Text = 'Prêt.'

    $progress = New-Object System.Windows.Forms.ProgressBar
    $progress.Name = 'progress'
    $progress.Dock = [System.Windows.Forms.DockStyle]::Fill
    $progress.Style = [System.Windows.Forms.ProgressBarStyle]::Continuous
    $progress.MarqueeAnimationSpeed = 0

    $log = New-Object System.Windows.Forms.TextBox
    $log.Name = 'txtLog'
    $log.Multiline = $true
    $log.ReadOnly = $true
    $log.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $log.WordWrap = $true
    $log.Font = New-Object System.Drawing.Font('Consolas', 9)
    $log.BackColor = [System.Drawing.Color]::White
    $log.Dock = [System.Windows.Forms.DockStyle]::Fill

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Name = 'btnClose'
    $btnClose.Text = 'Fermer'
    $btnClose.Size = New-Object System.Drawing.Size(110, 32)
    $btnClose.Anchor = [System.Windows.Forms.AnchorStyles]::Right

    $tbl.Controls.Add($intro, 0, 0)
    $tbl.Controls.Add($flow, 0, 1)
    $tbl.Controls.Add($status, 0, 2)
    $tbl.Controls.Add($progress, 0, 3)
    $tbl.Controls.Add($log, 0, 4)
    $tbl.Controls.Add($btnClose, 0, 5)
    $form.Controls.Add($tbl)

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 100

    $script:GuiState.Ui = @{ Form = $form; BtnInstall = $btnInstall; BtnUninstall = $btnUninstall; Status = $status; Progress = $progress; Log = $log; BtnClose = $btnClose; Intro = $intro }
    $script:GuiState.Timer = $timer
    $script:GuiState.Running = $false

    $btnInstall.Add_Click({ Start-Action 'install' })
    $btnUninstall.Add_Click({ Start-Action 'uninstall' })
    $btnClose.Add_Click({ $script:GuiState.Ui.Form.Close() })
    $timer.Add_Tick({ Invoke-UiTick })
    $form.Add_FormClosing({ param($s, $e) Invoke-FormClosingGuard $e })
    $form.Add_FormClosed({ if ($script:GuiState.Timer) { $script:GuiState.Timer.Stop() } })
    return $form
}

function Show-StartupFailure($ErrRecord) {
    # La fenetre n'a pas pu demarrer : journal %TEMP%\wizz-gui-erreur.log + boite de dialogue lisible (jamais d'exception).
    $nl = "`r`n"
    $msg = ''; $detail = ''
    try {
        $msg = [string]$ErrRecord.Exception.Message
        $detail = [string]$ErrRecord.Exception.GetType().FullName + ' : ' + $msg
        if ($ErrRecord.ScriptStackTrace) { $detail += $nl + [string]$ErrRecord.ScriptStackTrace }
        if ($ErrRecord.InvocationInfo -and $ErrRecord.InvocationInfo.PositionMessage) { $detail += $nl + [string]$ErrRecord.InvocationInfo.PositionMessage }
    } catch { if (-not $msg) { $msg = [string]$ErrRecord } }
    $logPath = ''
    try {
        $logPath = Join-Path ([IO.Path]::GetTempPath()) 'wizz-gui-erreur.log'
        $line = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] Échec au démarrage de la fenêtre Wizz (dossier : ' + $script:GuiDir + ')' + $nl + $detail + $nl + $nl
        [IO.File]::AppendAllText($logPath, $line, (New-Object System.Text.UTF8Encoding($true)))
    } catch { $logPath = '' }
    $text = 'La fenêtre Wizz n''a pas pu démarrer.' + $nl + $nl + 'Détail : ' + $msg + $nl + $nl
    if ($logPath) { $text += 'Journal : ' + $logPath + $nl + $nl }
    $text += 'Repli : utilise install-windows.bat (installer) ou desinstaller-windows.bat (désinstaller), dans le même dossier.'
    $shown = $false
    try { [void](Show-Message $text '' 'OK' 'Error'); $shown = $true } catch { }
    if (-not $shown) {
        # Windows Forms indisponible (Add-Type a echoue) : boite de dialogue de repli, sans Windows Forms.
        try { $wsh = New-Object -ComObject WScript.Shell; [void]$wsh.Popup($text, 0, $script:AppTitle, 16) } catch { }
    }
    return $logPath
}

if ($env:WIZZ_LIB_ONLY -eq '1') { return }

# ---------- Point d'entree ----------

try {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne [Threading.ApartmentState]::STA) {
        # Windows PowerShell 5.1 est STA par defaut ; sinon on se relance en STA (Windows Forms l'exige).
        Start-Process -FilePath (Get-PowerShellExe) -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', ('"' + $PSCommandPath + '"'))
        exit 0
    }
    [void](Hide-OwnConsole)
    Initialize-GuiAssemblies
    [System.Windows.Forms.Application]::EnableVisualStyles()
    [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)
    $mainForm = New-MainForm
    [void]$mainForm.ShowDialog()
    exit 0
} catch {
    [void](Show-StartupFailure $_)
    exit 1
}
