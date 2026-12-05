# Tests de install/wizz-installer-gui.ps1 (fenetre Windows Forms) SANS JAMAIS AFFICHER DE FENETRE.
# Usage (depuis Windows ou WSL) :
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File test\gui.test.ps1
# Ou via Node : node test/gui.test.mjs
#
# SURE PAR CONSTRUCTION :
#  - le script teste est COPIE dans un dossier factice puis charge avec WIZZ_LIB_ONLY=1 (aucune fenetre,
#    aucun ShowDialog). La fenetre est construite (New-MainForm) mais jamais affichee : on verifie
#    IsHandleCreated = faux, Visible = faux. Aucun controle n'est dessine, aucun Timer demarre.
#  - toute boite de dialogue passe par Show-Message ; le harnais installe un crochet ($script:MessageHandler)
#    qui enregistre le message et repond a la place de l'utilisateur : AUCUNE MessageBox reelle.
#  - les moteurs install-windows.ps1 / uninstall-windows.ps1 du dossier factice sont des FAUX (stubs ecrits
#    par ce harnais : ils affichent quelques lignes et sortent) ; les vrais moteurs ne sont JAMAIS lances.
#    Les faux moteurs ne sont executes que par la fonction Start-EngineRun testee (processus enfant powershell.exe).
#  - %LOCALAPPDATA% / %APPDATA% / %TEMP% factices (marqueurs .wizz-fake-root), WIZZ_NO_PROCESS=1,
#    WIZZ_NO_NETWORK=1, WIZZ_BDCLI_PATH = stub piege, proxy .NET mort, Invoke-WebRequest qui leve une erreur.
#  - temoin de non-contamination (lecture seule) du vrai Discord avant/apres.
#  - la console n'est jamais masquee ni detachee dans le processus de test (WIZZ_LIB_ONLY) ; les lanceurs .vbs / .bat sont
#    exerces avec une FAUSSE fenetre (un stub qui ecrit un fichier-marqueur), depuis un dossier aux espaces, accents,
#    parentheses et & : aucune fenetre n'est affichee, les vrais moteurs ne sont jamais lances.
#  - ENCODAGE : ce fichier est en UTF-8 AVEC BOM (accents dans les attendus), comme la fenetre testee.
# Ce qui n'est PAS testable sans ecran : voir le rapport (rendu visuel, ShowDialog, vraie boucle de messages,
# Timer reel, AppendText sur un controle affiche, mise a l'echelle DPI, apparence des boites de dialogue).
# Code de sortie : 0 si tout passe ET si le nombre d'assertions est celui attendu, 1 sinon.
param()

$ErrorActionPreference = 'Stop'

# =====================================================================================
# 0) PROTECTIONS
# =====================================================================================
$GuiSource = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\wizz-installer-gui.ps1'))
$LauncherPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\Wizz-Installateur.bat'))
$VbsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\Wizz-Installateur.vbs'))
foreach ($pp in @($GuiSource, $LauncherPath, $VbsPath)) {
    if (-not (Test-Path -LiteralPath $pp -PathType Leaf)) { Write-Host ('FAIL  fichier introuvable : ' + $pp); exit 1 }
}
$GuiText = [IO.File]::ReadAllText($GuiSource)
foreach ($marker in @('WIZZ_LIB_ONLY', 'Show-Message', 'MessageHandler', 'Start-EngineRun', 'Get-EnginePath')) {
    if (-not $GuiText.Contains($marker)) {
        Write-Host ('FAIL  la fenetre ne contient pas le marqueur "' + $marker + '" : abandon, rien n''a ete execute.')
        exit 1
    }
}
try {
    $realTemp = [IO.Path]::GetTempPath()
    foreach ($od in @(Get-ChildItem -LiteralPath $realTemp -Directory -Force -ErrorAction SilentlyContinue)) {
        if (($od.Name -match '^wizz-test-[0-9a-f]{32}$') -and ($od.LastWriteTime -lt (Get-Date).AddDays(-1)) -and (-not ($od.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            Remove-Item -LiteralPath $od.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
} catch { }

$Base = Join-Path ([IO.Path]::GetTempPath()) ('wizz-test-' + [guid]::NewGuid().ToString('N'))
$FakeLocal = Join-Path $Base 'fakeenv\Local'
$FakeRoam = Join-Path $Base 'fakeenv\Roaming'
$FakeTmp = Join-Path $Base 'fakeenv\Tmp'
$TrapDir = Join-Path $Base 'trap'
$PkgDir = Join-Path $Base 'pkg'
$DecoyDir = Join-Path $Base 'decoy'
New-Item -ItemType Directory -Path $FakeLocal, $FakeRoam, $FakeTmp, $TrapDir, $PkgDir, $DecoyDir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $FakeLocal '.wizz-fake-root'), 'x')
[IO.File]::WriteAllText((Join-Path $FakeRoam '.wizz-fake-root'), 'x')
$TrapMarker = Join-Path $TrapDir 'TRAP-CALLED.txt'
$TrapStub = Join-Path $TrapDir 'bdcli-trap.cmd'
[IO.File]::WriteAllText($TrapStub, ("@echo off`r`necho CALLED > `"" + $TrapMarker + "`"`r`nexit /b 1`r`n"))
$env:LOCALAPPDATA = $FakeLocal
$env:APPDATA = $FakeRoam
$env:TEMP = $FakeTmp
$env:TMP = $FakeTmp
$env:WIZZ_NO_PROCESS = '1'
$env:WIZZ_NO_NETWORK = '1'
$env:WIZZ_BDCLI_PATH = $TrapStub
[Net.WebRequest]::DefaultWebProxy = New-Object Net.WebProxy('http://127.0.0.1:9')
function Invoke-WebRequest { throw 'reseau interdit en test' }

$script:Pass = 0; $script:Fail = 0; $script:Skip = 0; $script:Declared = 0; $script:Meta = 0

function Get-RealWitness {
    $sb = New-Object System.Text.StringBuilder
    $rl = [Environment]::GetFolderPath('LocalApplicationData')
    $ra = [Environment]::GetFolderPath('ApplicationData')
    $disc = Join-Path $rl 'Discord'
    if (Test-Path -LiteralPath $disc -PathType Container) {
        foreach ($d in @(Get-ChildItem -LiteralPath $disc -Directory -Filter 'app-*' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $r0 = Join-Path $d.FullName 'resources'
            [void]$sb.AppendLine('res|' + $d.Name + '|app=' + (Test-Path -LiteralPath (Join-Path $r0 'app')) + '|asar=' + (Test-Path -LiteralPath (Join-Path $r0 'app.asar')) + '|bdasar=' + (Test-Path -LiteralPath (Join-Path $r0 'betterdiscord.app.asar')))
        }
    } else { [void]$sb.AppendLine('discord-dir-absent') }
    $bdr = Join-Path $ra 'BetterDiscord'
    [void]$sb.AppendLine('bd-root|' + (Test-Path -LiteralPath $bdr))
    [void]$sb.AppendLine('wizz-plugin|' + (Test-Path -LiteralPath (Join-Path $bdr 'plugins\Wizz.plugin.js')))
    $procs = @()
    foreach ($p in @(Get-Process -Name 'Discord' -ErrorAction SilentlyContinue)) {
        $t = $null; try { $t = $p.StartTime } catch { }
        if ($t) { $procs += [pscustomobject]@{ Id = $p.Id; T = $t } }
    }
    $main = 'none'
    if ($procs.Count -gt 0) { $m = $procs | Sort-Object T | Select-Object -First 1; $main = [string]$m.Id + '@' + $m.T.Ticks }
    [void]$sb.AppendLine('main|' + $main)
    return $sb.ToString()
}
$WitnessBefore = Get-RealWitness

# =====================================================================================
# Infrastructure d'assertions
# =====================================================================================
function Report([string]$name, [bool]$ok, [string]$detail) {
    if ($ok) { $script:Pass++; Write-Host ('PASS  ' + $name) }
    else { $script:Fail++; Write-Host ('FAIL  ' + $name + '  -> ' + $detail) }
}
function Skip([string]$name, [string]$why) { $script:Skip++; Write-Host ('SKIP  ' + $name + '  (' + $why + ')') }
function Check([string]$name, [scriptblock]$cond, [scriptblock]$detail = { '' }) {
    $ok = $false
    try { $ok = [bool](& $cond) } catch { Report $name $false ('exception : ' + $_.Exception.Message); return }
    $d = ''
    if (-not $ok) { try { $d = [string](& $detail) } catch { $d = 'detail illisible : ' + $_.Exception.Message } }
    Report $name $ok $d
}
function Run-Section([string]$id, [int]$expected, [scriptblock]$body) {
    $script:Declared += $expected
    $before = $script:Pass + $script:Fail + $script:Skip
    $ex = $null
    try { & $body } catch { $ex = $_.Exception.Message }
    $got = $script:Pass + $script:Fail + $script:Skip - $before
    if ($ex) {
        $script:Fail++; $script:Meta++
        Write-Host ('FAIL  ' + $id + ') section interrompue par une exception -> ' + $ex)
    }
    if ($got -ne $expected) {
        $script:Fail++; $script:Meta++
        Write-Host ('FAIL  ' + $id + ') assertions attendues : ' + $expected + ', obtenues : ' + $got + ' (assertions perdues ou en trop)')
    }
}
function Write-F([string]$path, [string]$text) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($path, $text)
}
function Set-EnvTemp([hashtable]$vars) {
    $old = @{}
    foreach ($k in @($vars.Keys)) {
        $old[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
        [Environment]::SetEnvironmentVariable($k, $vars[$k], 'Process')
    }
    return $old
}
function Restore-Env([hashtable]$old) {
    foreach ($k in @($old.Keys)) { [Environment]::SetEnvironmentVariable($k, $old[$k], 'Process') }
}
$PsExe = if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { 'powershell.exe' } else { 'powershell' }
# Mutex "Local\Wizz-Installer" tenu par un AUTRE processus (powershell.exe enfant) jusqu'a Stop-MutexHolder.
function Start-MutexHolder {
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $flag = Join-Path $Base ('mx-' + $id + '.flag')
    $rel = Join-Path $Base ('mx-' + $id + '.release')
    $cmd = '$m = New-Object System.Threading.Mutex($false, ''Local\Wizz-Installer''); ' +
        'if ($m.WaitOne(0)) { [IO.File]::WriteAllText(''' + $flag + ''', ''held''); $t = 0; ' +
        'while ((-not (Test-Path -LiteralPath ''' + $rel + ''')) -and ($t -lt 600)) { Start-Sleep -Milliseconds 100; $t++ }; $m.ReleaseMutex() } ' +
        'else { [IO.File]::WriteAllText(''' + $flag + ''', ''busy'') }'
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    $p = Start-Process -FilePath $PsExe -ArgumentList @('-NoProfile', '-NonInteractive', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $state = ''
    while ((-not $state) -and ($sw.Elapsed.TotalSeconds -lt 40)) {
        if (Test-Path -LiteralPath $flag) { try { $state = [IO.File]::ReadAllText($flag) } catch { $state = '' } }
        if (-not $state) { Start-Sleep -Milliseconds 100 }
    }
    return [pscustomobject]@{ Proc = $p; Rel = $rel; State = $state }
}
function Stop-MutexHolder($h) {
    [IO.File]::WriteAllText($h.Rel, 'x')
    try { [void]$h.Proc.WaitForExit(20000) } catch { }
}
# Controle par arbre syntaxique (voir uninstall-windows.test.ps1) : la garde WIZZ_LIB_ONLY avec return est au niveau
# du script, apres toutes les fonctions et avant tout point d'entree. Renvoie '' si OK, sinon la raison.
function Test-LibOnlyOrder([string]$Text) {
    $errs = $null; $tok = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tok, [ref]$errs)
    if ($errs.Count -gt 0) { return 'erreur de syntaxe' }
    $stmts = @($ast.EndBlock.Statements)
    $gi = -1
    for ($i = 0; $i -lt $stmts.Count; $i++) {
        $x = $stmts[$i]
        if (($x -is [System.Management.Automation.Language.IfStatementAst]) -and ($x.Clauses[0].Item1.Extent.Text -match 'WIZZ_LIB_ONLY')) {
            $rets = @($x.FindAll({ param($n) $n -is [System.Management.Automation.Language.ReturnStatementAst] }, $true))
            if ($rets.Count -gt 0) { $gi = $i; break }
        }
    }
    if ($gi -lt 0) { return 'garde WIZZ_LIB_ONLY avec return introuvable au niveau du script' }
    for ($i = 0; $i -lt $gi; $i++) {
        $x = $stmts[$i]
        if ($x -is [System.Management.Automation.Language.FunctionDefinitionAst]) { continue }
        if ($x.Extent.Text -match '(?im)Invoke-(Uninstall)?Main|ShowDialog|New-MainForm|^\s*exit\b') { return 'point d''entree AVANT la garde' }
    }
    for ($i = $gi + 1; $i -lt $stmts.Count; $i++) {
        if ($stmts[$i] -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return 'fonction definie APRES la garde : ' + $stmts[$i].Name }
    }
    return ''
}

# =====================================================================================
# p) protections
# =====================================================================================
Run-Section 'p' 5 {
    Check 'p) LOCALAPPDATA/APPDATA/TEMP factices (sous le dossier de test) + marqueurs .wizz-fake-root' {
        $env:LOCALAPPDATA.StartsWith($Base) -and $env:APPDATA.StartsWith($Base) -and $env:TEMP.StartsWith($Base) -and
        (Test-Path (Join-Path $FakeLocal '.wizz-fake-root')) -and (Test-Path (Join-Path $FakeRoam '.wizz-fake-root'))
    } { 'LOCALAPPDATA=' + $env:LOCALAPPDATA }
    Check 'p) WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1 et WIZZ_BDCLI_PATH = stub piege' {
        ($env:WIZZ_NO_PROCESS -eq '1') -and ($env:WIZZ_NO_NETWORK -eq '1') -and ($env:WIZZ_BDCLI_PATH -eq $TrapStub)
    } { 'variables de protection absentes' }
    Check 'p) proxy .NET du processus = proxy mort 127.0.0.1:9' {
        ([Net.WebRequest]::DefaultWebProxy.GetProxy([uri]'https://github.com')).Authority -eq '127.0.0.1:9'
    } { 'proxy non neutralise' }
    Check 'p) Invoke-WebRequest est une fonction qui leve "reseau interdit en test"' {
        $t = $null
        try { Invoke-WebRequest -Uri 'https://github.com' -UseBasicParsing | Out-Null } catch { $t = $_.Exception.Message }
        ((Get-Command Invoke-WebRequest).CommandType -eq 'Function') -and ($t -match 'reseau interdit en test')
    } { 'Invoke-WebRequest non neutralise' }
    Check 'p) marqueur du stub piege absent au depart' { -not (Test-Path $TrapMarker) } { 'stub piege deja appele' }
}
$ErrorActionPreference = 'Continue'
if ($script:Fail -gt 0) {
    Write-Host 'FAIL  protections de la section 0 absentes : arret immediat (aucun test execute).'
    Remove-Item -LiteralPath $Base -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

# =====================================================================================
# Preparation : copie de la fenetre + FAUX moteurs dans le dossier factice, chargement en mode bibliotheque
# =====================================================================================
$GuiCopy = Join-Path $PkgDir 'wizz-installer-gui.ps1'
Copy-Item -LiteralPath $GuiSource -Destination $GuiCopy
Write-F (Join-Path $PkgDir 'Wizz.plugin.js') "/** @name Wizz */`n"
Write-F (Join-Path $PkgDir 'install-windows.ps1') @'
Write-Host 'stub install'
Write-Host ('NO_PAUSE=' + $env:WIZZ_NO_PAUSE)
exit 0
'@
Write-F (Join-Path $PkgDir 'uninstall-windows.ps1') @'
param([switch]$PlanOnly, [switch]$Yes)
$mode = ''
$mf = Join-Path $PSScriptRoot 'stub-mode.txt'
if (Test-Path -LiteralPath $mf) { $mode = ([IO.File]::ReadAllText($mf)).Trim() }
if ($PlanOnly) {
    if ($mode -eq 'plan-nothing') {
        Write-Host 'PLAN-INJECTED=0'; Write-Host 'PLAN-UNKNOWN=0'; Write-Host 'PLAN-WIZZ=0'; Write-Host 'PLAN-OTHERS='; Write-Host 'PLAN-OTHERUSE=0'; Write-Host 'PLAN-NOTHING=1'
        exit 0
    }
    if ($mode -eq 'plan-unknown') {
        Write-Host 'PLAN-INJECTED=0'; Write-Host 'PLAN-UNKNOWN=2'; Write-Host 'PLAN-WIZZ=0'; Write-Host 'PLAN-OTHERS='; Write-Host 'PLAN-OTHERUSE=0'; Write-Host 'PLAN-NOTHING=1'
        exit 0
    }
    Write-Host 'PLAN-INJECTED=1'; Write-Host 'PLAN-UNKNOWN=0'; Write-Host 'PLAN-WIZZ=1'; Write-Host 'PLAN-OTHERS=Autre.plugin.js|Mien.theme.css'; Write-Host 'PLAN-OTHERUSE=0'; Write-Host 'PLAN-NOTHING=0'
    exit 0
}
Write-Host 'stub uninstall'
Write-Host ('YES=' + $Yes.IsPresent)
if ($mode -eq 'run-fail') { exit 1 }
if ($mode -eq 'run-partial') {
    Write-Host 'Desinstallation partielle: ce qui pouvait etre retire l''a ete, mais il reste a faire a la main :'
    Write-Host '  - item un : DiscordCanary'
    Write-Host '  - item deux : data\canary'
    exit 2
}
exit 0
'@
Write-F (Join-Path $PkgDir 'fake-ok.ps1') @'
Write-Host 'ligne 1'
[Console]::Error.WriteLine('erreur sur stderr')
Write-Host ('NO_PAUSE=' + $env:WIZZ_NO_PAUSE)
Start-Sleep -Milliseconds 300
Write-Host 'ligne 2'
exit 0
'@
Write-F (Join-Path $PkgDir 'fake-grandchild.ps1') @'
Write-Host 'avant'
$gp = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-Command', 'Start-Sleep -Seconds 90' -NoNewWindow -PassThru
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'grandchild.pid'), [string]$gp.Id)
Write-Host 'apres'
exit 0
'@
Write-F (Join-Path $PkgDir 'fake-env.ps1') @'
Write-Host ('ENV_FAKE=[' + $env:WIZZ_FAKE_VAR + ']')
Write-Host ('ENV_NOPROC=[' + $env:WIZZ_NO_PROCESS + ']')
Write-Host ('ENV_LOCAL=[' + $env:WIZZ_LOCALAPPDATA + ']')
Write-Host ('ENV_PAUSE=[' + $env:WIZZ_NO_PAUSE + ']')
exit 0
'@
Write-F (Join-Path $PkgDir 'fake-fail.ps1') @'
Write-Host 'echec simule'
exit 1
'@
Write-F (Join-Path $PkgDir 'fake-slow.ps1') @'
Write-Host 'debut'
Start-Sleep -Seconds 4
Write-Host 'fin'
exit 0
'@
Write-F (Join-Path $PkgDir 'fake-plan-slow.ps1') @'
param([switch]$PlanOnly)
Start-Sleep -Seconds 25
Write-Host 'PLAN-INJECTED=1'
exit 0
'@
Write-F (Join-Path $DecoyDir 'x.ps1') "Write-Host 'decoy'`n"
Write-F (Join-Path $DecoyDir 'install-windows.ps1') "Write-Host 'decoy install'`n"
Write-F (Join-Path $DecoyDir 'uninstall-windows.ps1') "Write-Host 'decoy uninstall'`n"
Write-F (Join-Path $PkgDir 'fake.cmd') "@echo off`r`necho cmd`r`n"

$o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
try { . $GuiCopy } finally { Restore-Env $o }
$ErrorActionPreference = 'Continue'
Initialize-GuiAssemblies

# Crochet de messages : AUCUNE MessageBox reelle.
$script:Msgs = New-Object System.Collections.ArrayList
$script:MsgAnswer = 'Yes'
$script:MessageHandler = {
    param($Text, $Title, $Buttons, $Icon)
    [void]$script:Msgs.Add([pscustomobject]@{ Text = [string]$Text; Title = [string]$Title; Buttons = [string]$Buttons; Icon = [string]$Icon })
    if ($Buttons -eq 'YesNo') { return $script:MsgAnswer }
    return 'OK'
}
function Reset-GuiState {
    $st = $script:GuiState
    $st.Running = $false; $st.Runner = $null; $st.Queue = $null; $st.Kind = ''; $st.LastExit = $null; $st.Tail = $null; $st.Timer = $null; $st.Ui = $null
    $script:Msgs.Clear()
}
function Wait-Done($run, [int]$timeoutSec = 40) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((-not $run.Done) -and ($sw.Elapsed.TotalSeconds -lt $timeoutSec)) { Start-Sleep -Milliseconds 50 }
    return [bool]$run.Done
}
function Drain-Queue($q) {
    $all = New-Object System.Collections.ArrayList
    [void](Read-QueuedLines $q $all 100000)
    return , @($all.ToArray())
}
function Pump-Ticks([int]$timeoutSec = 40) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($script:GuiState.Running -and ($sw.Elapsed.TotalSeconds -lt $timeoutSec)) { Invoke-UiTick; Start-Sleep -Milliseconds 60 }
}
function Start-TestRun([string]$engineName, [string]$kind) {
    $st = $script:GuiState
    $q = New-LineQueue
    $st.Ui = $null; $st.Timer = $null
    $st.Queue = $q
    $st.Runner = Start-EngineRun -EnginePath (Join-Path $PkgDir $engineName) -EngineArgs @() -Queue $q
    $st.Kind = $kind
    $st.Tail = New-Object System.Collections.ArrayList
    Set-UiBusy $true
}
function Get-Ctl($form, [string]$name) { return @($form.Controls.Find($name, $true))[0] }

# ---- a) fichiers : syntaxe, encodage, CRLF, lanceurs, controles statiques ----
Run-Section 'a' 13 {
    foreach ($f in @($GuiSource, $PSCommandPath)) {
        $ff = $f
        Check ('a) syntaxe ' + (Split-Path -Leaf $ff)) {
            $errs = $null; $tok = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($ff, [ref]$tok, [ref]$errs)
            $script:LastParseErrs = ($errs | ForEach-Object { $_.Message }) -join '; '
            $errs.Count -eq 0
        } { $script:LastParseErrs }
    }
    $bytes = [IO.File]::ReadAllBytes($GuiSource)
    Check 'a) wizz-installer-gui.ps1 : UTF-8 AVEC BOM (EF BB BF), contenu UTF-8 valide (decodage strict), aucun caractere de remplacement U+FFFD, accents presents (Désinstaller, Prêt., fermé)' {
        $strict = New-Object System.Text.UTF8Encoding($false, $true)
        $dec = $strict.GetString($bytes, 3, $bytes.Length - 3)
        ($bytes.Length -gt 3) -and ($bytes[0] -eq 0xEF) -and ($bytes[1] -eq 0xBB) -and ($bytes[2] -eq 0xBF) -and (-not $dec.Contains([string][char]0xFFFD)) -and
        $dec.Contains('Désinstaller (Wizz + BetterDiscord)') -and $dec.Contains('Prêt.') -and $dec.Contains('fermé puis relancé') -and (-not $dec.Contains('Ã'))
    } { 'BOM absent, UTF-8 invalide ou U+FFFD / accents manquants' }
    Check 'a) wizz-installer-gui.ps1 en CRLF' { $GuiText.Contains("`r`n") -and ($GuiText -notmatch "[^`r]`n") } { 'fins de ligne non CRLF' }
    Check 'a) Wizz-Installateur.bat : CRLF, ASCII, appelle wscript.exe (System32) sur Wizz-Installateur.vbs entre guillemets ("%~dp0..."), repli si wscript/.vbs absent ou echec (errorlevel), puis exit /b 0' {
        $by = [IO.File]::ReadAllBytes($LauncherPath); $t = [IO.File]::ReadAllText($LauncherPath)
        ($by.Length -gt 0) -and (@($by | Where-Object { $_ -gt 127 }).Count -eq 0) -and $t.Contains("`r`n") -and ($t -notmatch "[^`r]`n") -and
        $t.Contains('set "WSC=%SystemRoot%\System32\wscript.exe"') -and $t.Contains('if not exist "%WSC%" goto :fallback') -and $t.Contains('if not exist "%~dp0Wizz-Installateur.vbs" goto :fallback') -and
        ($t -match '"%WSC%" //nologo "%~dp0Wizz-Installateur\.vbs"\r\nif errorlevel 1 goto :fallback\r\nexit /b 0')
    } { 'lanceur non conforme' }
    Check 'a) Wizz-Installateur.bat : verifie les 4 fichiers necessaires et l existence de powershell.exe, message ERREUR lisible' {
        $t = [IO.File]::ReadAllText($LauncherPath)
        $t.Contains('wizz-installer-gui.ps1 install-windows.ps1 uninstall-windows.ps1 Wizz.plugin.js') -and $t.Contains('if not exist "%~dp0%%F"') -and
        $t.Contains('set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"') -and $t.Contains('if not exist "%PS%" goto :nops') -and $t.Contains('ERREUR')
    } { 'verifications absentes' }
    Check 'a) Wizz-Installateur.bat (repli) : sonde Add-Type (System.Windows.Forms + System.Drawing) AVANT le lancement, lancement par Process.Start avec CreateNoWindow + -STA, chemins passes par variables d environnement (pas de guillemets imbriques), codes 4 (lancement) puis 3 (Forms) testes, :fail -> exit /b 1' {
        $t = [IO.File]::ReadAllText($LauncherPath)
        $iProbe = $t.IndexOf('Add-Type -AssemblyName System.Windows.Forms'); $iStart = $t.IndexOf('[Diagnostics.Process]::Start')
        ($iProbe -ge 0) -and ($iStart -gt $iProbe) -and $t.Contains('Add-Type -AssemblyName System.Drawing') -and $t.Contains('$psi.CreateNoWindow = $true') -and $t.Contains('-NoProfile -ExecutionPolicy Bypass -STA -File') -and
        $t.Contains('set "WIZZ_LAUNCH_GUI=%~dp0wizz-installer-gui.ps1"') -and $t.Contains('$env:WIZZ_LAUNCH_GUI') -and
        ($t -match 'if errorlevel 4 goto :nops\r\nif errorlevel 1 goto :noforms\r\nexit /b 0') -and $t.Contains(':noforms') -and ($t -match ':fail[\s\S]*exit /b 1')
    } { 'repli non conforme' }
    Check 'a) fenetre : fin du moteur detectee par HasExited (jamais WaitForExit() sans delai), purge de la sortie, WIZZ_* retirees de l environnement de l enfant (sauf WIZZ_NO_PAUSE)' {
        $GuiText.Contains('HasExited') -and ($GuiText -notmatch 'WaitForExit\(\s*\)') -and $GuiText.Contains('"WIZZ_"') -and $GuiText.Contains('WIZZ_NO_PAUSE') -and $GuiText.Contains('Local\Wizz-Installer') -and $GuiText.Contains('Test-InstallerBusy')
    } { 'WaitForExit() sans delai ou filtre WIZZ_* absent' }
    Check 'a) wizz-installer-gui.ps1 : le return de WIZZ_LIB_ONLY precede le point d entree et suit toutes les fonctions (arbre syntaxique) ; le detecteur refuse un point d entree place avant la garde' {
        ((Test-LibOnlyOrder $GuiText) -eq '') -and ((Test-LibOnlyOrder "function F { 1 }`nexit 3`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`n") -ne '') -and ((Test-LibOnlyOrder "function F { 1 }`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`nfunction G { 2 }`n") -ne '')
    } { Test-LibOnlyOrder $GuiText }
    Check 'a) fenetre : un seul point de MessageBox (Show-Message), pas d Invoke-Expression ni taskkill / Stop-Process, seules variables d environnement lues : SystemRoot et WIZZ_LIB_ONLY, pas de SetProcessDPIAware' {
        $errs = $null; $tok = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($GuiText, [ref]$tok, [ref]$errs)
        $bad = New-Object System.Collections.ArrayList
        foreach ($m in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
            if ($m.Static -and ($m.Expression -is [System.Management.Automation.Language.TypeExpressionAst]) -and ($m.Expression.TypeName.Name -match 'MessageBox$') -and ($m.Member.Extent.Text -eq 'Show')) {
                $fn = $null; $p = $m.Parent
                while ($p) { if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $p.Name; break }; $p = $p.Parent }
                if ($fn -ne 'Show-Message') { [void]$bad.Add('MessageBox hors Show-Message') }
            }
        }
        foreach ($cmd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $n = $cmd.GetCommandName()
            if ($n -match '^(Invoke-Expression|iex|taskkill(\.exe)?|Stop-Process|Invoke-WebRequest|Invoke-RestMethod)$') { [void]$bad.Add($n) }
        }
        $envs = @([regex]::Matches($GuiText, '\$env:([A-Za-z_]+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        foreach ($e in $envs) { if (@('SystemRoot', 'WIZZ_LIB_ONLY') -notcontains $e) { [void]$bad.Add('env:' + $e) } }
        if ($GuiText -match 'SetProcessDPIAware|SetProcessDpiAwareness') { [void]$bad.Add('DPI') }
        @($bad).Count -eq 0
    } { ($bad -join ',') }
    Check 'a) Wizz-Installateur.vbs : ASCII pur, CRLF, WScript.Shell.Run(cmd, 0, False) (style 0 = cache), powershell.exe (System32) -NoProfile -ExecutionPolicy Bypass -STA -File, guillemets DOUBLES autour du chemin du script (""), verifications FileExists + boites MsgBox lisibles + Err apres Run' {
        $by = [IO.File]::ReadAllBytes($VbsPath); $v = [IO.File]::ReadAllText($VbsPath)
        ($by.Length -gt 0) -and (@($by | Where-Object { $_ -gt 127 }).Count -eq 0) -and $v.Contains("`r`n") -and ($v -notmatch "[^`r]`n") -and
        $v.Contains('rc = sh.Run(cmd, 0, False)') -and $v.Contains('\System32\WindowsPowerShell\v1.0\powershell.exe') -and
        $v.Contains('" -NoProfile -ExecutionPolicy Bypass -STA -File """ & gui & """"') -and $v.Contains('cmd = """" & ps & """') -and
        $v.Contains('fso.FileExists(ps)') -and $v.Contains('fso.FileExists(gui)') -and ([regex]::Matches($v, 'MsgBox').Count -ge 3) -and $v.Contains('If Err.Number <> 0 Then') -and $v.Contains('WScript.Quit 1') -and
        $v.Contains('fso.GetParentFolderName(WScript.ScriptFullName)')
    } { 'lanceur .vbs non conforme' }
    Check 'a) moteurs et lanceurs restent en ASCII pur : install-windows.ps1, uninstall-windows.ps1, install-windows.bat, desinstaller-windows.bat (la sortie des moteurs dans le journal reste sans accents)' {
        $bad = @()
        foreach ($n in @('install-windows.ps1', 'uninstall-windows.ps1', 'install-windows.bat', 'desinstaller-windows.bat')) {
            $bb = [IO.File]::ReadAllBytes((Join-Path (Split-Path -Parent $GuiSource) $n))
            if (@($bb | Where-Object { $_ -gt 127 }).Count -gt 0) { $bad += $n }
        }
        @($bad).Count -eq 0
    } { 'non ASCII : ' + ($bad -join ',') }
    Check 'a) fenetre : console cachee (Hide-OwnConsole : GetConsoleWindow + ShowWindow(SW_HIDE) + FreeConsole, seulement si GetConsoleProcessList = 1, inoperant sous WIZZ_LIB_ONLY, appele UNIQUEMENT dans le point d entree) ; point d entree dans try/catch -> Show-StartupFailure (journal wizz-gui-erreur.log + MessageBox, repli WScript.Shell Popup)' {
        $iGuard = $GuiText.IndexOf("if (`$env:WIZZ_LIB_ONLY -eq '1') { return }")
        $iCall = $GuiText.IndexOf('[void](Hide-OwnConsole)')
        $iTry = $GuiText.IndexOf('try {', $iGuard)
        $GuiText.Contains('GetConsoleWindow') -and $GuiText.Contains('ShowWindow(h, 0)') -and $GuiText.Contains('FreeConsole()') -and $GuiText.Contains('if (n > 1) { return "shared"; }') -and
        $GuiText.Contains("if (`$env:WIZZ_LIB_ONLY -eq '1') { return 'lib-only' }") -and ($iGuard -gt 0) -and ($iCall -gt $iTry) -and ($iTry -gt $iGuard) -and ([regex]::Matches($GuiText, '\[void\]\(Hide-OwnConsole\)').Count -eq 1) -and
        $GuiText.Contains("catch {`r`n    [void](Show-StartupFailure `$_)") -and $GuiText.Contains('wizz-gui-erreur.log') -and $GuiText.Contains('New-Object -ComObject WScript.Shell') -and $GuiText.Contains('.Popup(')
    } { 'iGuard=' + $iGuard + ' iCall=' + $iCall + ' iTry=' + $iTry }
}

# ---- c) construction de la fenetre (sans l'afficher) ----
Run-Section 'c' 11 {
    Reset-GuiState
    $form = New-MainForm
    try {
        $st = $script:GuiState
        Check 'c) fenetre construite sans etre affichee : titre "Wizz - Installateur", handle NON cree, non visible' {
            ($form -is [System.Windows.Forms.Form]) -and ($form.Text -eq 'Wizz - Installateur') -and (-not $form.IsHandleCreated) -and (-not $form.Visible)
        } { 'Text=' + $form.Text + ' handle=' + $form.IsHandleCreated + ' visible=' + $form.Visible }
        $bi = Get-Ctl $form 'btnInstall'; $bu = Get-Ctl $form 'btnUninstall'; $bc = Get-Ctl $form 'btnClose'
        Check 'c) boutons "Installer Wizz", "Désinstaller (Wizz + BetterDiscord)" et "Fermer" presents' {
            ($bi.Text -eq 'Installer Wizz') -and ($bu.Text -eq 'Désinstaller (Wizz + BetterDiscord)') -and ($bc.Text -eq 'Fermer') -and ($bi -is [System.Windows.Forms.Button]) -and ($bu -is [System.Windows.Forms.Button]) -and ($bc -is [System.Windows.Forms.Button])
        } { 'boutons manquants ou mal nommes' }
        $log = Get-Ctl $form 'txtLog'
        Check 'c) journal : TextBox multiligne, LECTURE SEULE, police Consolas, defilement vertical' {
            ($log -is [System.Windows.Forms.TextBox]) -and $log.Multiline -and $log.ReadOnly -and ($log.Font.Name -eq 'Consolas') -and ($log.ScrollBars -eq [System.Windows.Forms.ScrollBars]::Vertical)
        } { 'ReadOnly=' + $log.ReadOnly + ' Font=' + $log.Font.Name }
        $pg = Get-Ctl $form 'progress'
        Check 'c) barre de progression au repos : pas en mode marquee' { ($pg -is [System.Windows.Forms.ProgressBar]) -and ($pg.Style -ne [System.Windows.Forms.ProgressBarStyle]::Marquee) -and ($pg.MarqueeAnimationSpeed -eq 0) } { [string]$pg.Style }
        Set-UiBusy $true
        Check 'c) pendant l execution : progression en mode MARQUEE (animee), les 3 boutons desactives, etat Running' {
            ($pg.Style -eq [System.Windows.Forms.ProgressBarStyle]::Marquee) -and ($pg.MarqueeAnimationSpeed -gt 0) -and (-not $bi.Enabled) -and (-not $bu.Enabled) -and (-not $bc.Enabled) -and $st.Running
        } { 'Style=' + $pg.Style + ' Fermer.Enabled=' + $bc.Enabled }
        Set-UiBusy $false
        Check 'c) apres l execution : progression non marquee, boutons reactives, plus Running' {
            ($pg.Style -ne [System.Windows.Forms.ProgressBarStyle]::Marquee) -and $bi.Enabled -and $bu.Enabled -and $bc.Enabled -and (-not $st.Running)
        } { 'etat non restaure' }
        # FormClosing : fonction de garde appelee directement
        $script:Msgs.Clear()
        $e1 = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
        $st.Running = $true
        Invoke-FormClosingGuard $e1
        $cancelRunning = $e1.Cancel; $msgRunning = @($script:Msgs).Count
        $st.Running = $false
        $e2 = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
        $script:Msgs.Clear()
        Invoke-FormClosingGuard $e2
        Check 'c) garde de fermeture : refusee (Cancel) avec message pendant l execution, acceptee au repos sans message' {
            $cancelRunning -and ($msgRunning -eq 1) -and (-not $e2.Cancel) -and (@($script:Msgs).Count -eq 0)
        } { 'cancelRunning=' + $cancelRunning + ' msgs=' + $msgRunning + ' idleCancel=' + $e2.Cancel }
        # FormClosing : evenement REEL de la fenetre (OnFormClosing protege, appele par reflexion, sans handle)
        $mi = [System.Windows.Forms.Form].GetMethod('OnFormClosing', [Reflection.BindingFlags]'NonPublic,Instance')
        $e3 = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
        $st.Running = $true; $script:Msgs.Clear()
        [void]$mi.Invoke($form, [object[]]@($e3.psobject.BaseObject))
        $e4 = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
        $st.Running = $false
        [void]$mi.Invoke($form, [object[]]@($e4.psobject.BaseObject))
        Check 'c) evenement FormClosing branche sur la fenetre : annule tant que le moteur tourne, laisse fermer au repos' { $e3.Cancel -and (-not $e4.Cancel) } { 'e3=' + $e3.Cancel + ' e4=' + $e4.Cancel }
        Check 'c) redimensionnable (bordure Sizable, agrandissement permis, taille minimale), mise en page TableLayoutPanel Dock=Fill, journal Dock=Fill, mise a l echelle DPI par defaut (Dpi)' {
            ($form.FormBorderStyle -eq [System.Windows.Forms.FormBorderStyle]::Sizable) -and $form.MaximizeBox -and ($form.MinimumSize.Width -ge 400) -and ($form.MinimumSize.Height -ge 300) -and
            ((Get-Ctl $form 'layout') -is [System.Windows.Forms.TableLayoutPanel]) -and ((Get-Ctl $form 'layout').Dock -eq [System.Windows.Forms.DockStyle]::Fill) -and ($log.Dock -eq [System.Windows.Forms.DockStyle]::Fill) -and
            ($form.AutoScaleMode -eq [System.Windows.Forms.AutoScaleMode]::Dpi)
        } { 'mise en page inattendue' }
        Check 'c) textes affichés avec accents corrects (Prêt., Désinstaller (Wizz + BetterDiscord), fermé puis relancé), non vides, sans U+FFFD ni mojibake ; titre "Wizz - Installateur" inchangé (ASCII)' {
            $texts = New-Object System.Collections.ArrayList
            [void]$texts.Add($form.Text)
            foreach ($n in @('lblIntro', 'lblStatus', 'btnInstall', 'btnUninstall', 'btnClose')) { [void]$texts.Add((Get-Ctl $form $n).Text) }
            $ok = $true
            foreach ($t in $texts) { if ((-not $t) -or $t.Contains([string][char]0xFFFD) -or $t.Contains('Ã') -or $t.Contains('Â')) { $ok = $false } }
            $ok -and ($form.Text -ceq 'Wizz - Installateur') -and ((Get-Ctl $form 'lblStatus').Text -ceq 'Prêt.') -and ((Get-Ctl $form 'btnUninstall').Text -ceq 'Désinstaller (Wizz + BetterDiscord)') -and
            ((Get-Ctl $form 'lblIntro').Text -match 'fermé puis relancé s.il tourne') -and ((Get-Ctl $form 'btnInstall').Text -ceq 'Installer Wizz')
        } { 'texte vide, mojibake ou accents manquants' }
        Check 'c) Timer d interface : intervalle 100 ms, non demarre' { ($st.Timer -is [System.Windows.Forms.Timer]) -and ($st.Timer.Interval -eq 100) -and (-not $st.Timer.Enabled) } { 'timer inattendu' }
    } finally {
        if ($script:GuiState.Timer) { $script:GuiState.Timer.Dispose() }
        $form.Dispose()
        Reset-GuiState
    }
}

# ---- d) le moteur n'est cherche QUE dans le dossier de la fenetre ----
Run-Section 'd' 6 {
    Reset-GuiState
    Check 'd) Get-EnginePath : install-windows.ps1 et uninstall-windows.ps1 dans le dossier de la fenetre (et dossier de la fenetre = dossier du script charge)' {
        ($script:GuiDir -eq $PkgDir) -and ((Get-EnginePath 'install') -eq (Join-Path $PkgDir 'install-windows.ps1')) -and ((Get-EnginePath 'uninstall') -eq (Join-Path $PkgDir 'uninstall-windows.ps1'))
    } { 'GuiDir=' + $script:GuiDir }
    $envNames = @('WIZZ_ENGINE_DIR', 'WIZZ_ENGINE', 'WIZZ_INSTALL_DIR', 'WIZZ_INSTALLER', 'WIZZ_UNINSTALLER', 'INSTALL_DIR', 'PATH')
    $vars = @{}
    foreach ($n in $envNames) { $vars[$n] = $DecoyDir }
    $vars['PATH'] = $DecoyDir + ';' + $env:PATH
    $oldEnv = Set-EnvTemp $vars
    $oldLoc = Get-Location
    try {
        Set-Location -LiteralPath $DecoyDir
        $pi = Get-EnginePath 'install'; $pu = Get-EnginePath 'uninstall'
    } finally {
        Set-Location -LiteralPath $oldLoc
        Restore-Env $oldEnv
    }
    Check 'd) ni variable d environnement (WIZZ_ENGINE_DIR, PATH...), ni dossier courant, ne redirigent le moteur (leurre place ailleurs ignore)' {
        ($pi -eq (Join-Path $PkgDir 'install-windows.ps1')) -and ($pu -eq (Join-Path $PkgDir 'uninstall-windows.ps1'))
    } { $pi + ' / ' + $pu }
    $t1 = $null; try { $null = Get-EnginePath 'autre' } catch { $t1 = $_.Exception.Message }
    Check 'd) type d action inconnu -> erreur' { $t1 -match 'inconnu' } { [string]$t1 }
    $q = New-LineQueue
    $t2 = $null
    try { $null = Start-EngineRun -EnginePath (Join-Path $PkgDir '..\decoy\x.ps1') -EngineArgs @() -Queue $q } catch { $t2 = $_.Exception.Message }
    $t2b = $null
    try { $null = Start-EngineRun -EnginePath (Join-Path $DecoyDir 'install-windows.ps1') -EngineArgs @() -Queue $q } catch { $t2b = $_.Exception.Message }
    Check 'd) Start-EngineRun refuse un moteur hors du dossier de la fenetre (meme nomme install-windows.ps1, meme via ..\), sans lancer de processus' {
        ($t2 -match 'dossier de la fenêtre') -and ($t2b -match 'dossier de la fenêtre') -and ($q.IsEmpty)
    } { 't2=' + $t2 + ' t2b=' + $t2b }
    $t3 = $null
    try { $null = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake.cmd') -EngineArgs @() -Queue $q } catch { $t3 = $_.Exception.Message }
    Check 'd) Start-EngineRun refuse tout fichier qui n est pas un script .ps1' { $t3 -match '\.ps1' } { [string]$t3 }
    $t4 = $null
    try { $null = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-ok.ps1') -EngineArgs @('-PlanOnly; calc') -Queue $q } catch { $t4 = $_.Exception.Message }
    Check 'd) Start-EngineRun refuse un argument douteux (injection de commande), sans lancer de processus' { ($t4 -match 'Argument refusé') -and $q.IsEmpty } { [string]$t4 }
}

# ---- e) lancement du moteur : sortie ligne par ligne via la file, code de sortie, sans bloquer ----
Run-Section 'e' 12 {
    Reset-GuiState
    Initialize-Runner
    # e1 : non bloquant
    $q = New-LineQueue
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $run = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-slow.ps1') -EngineArgs @() -Queue $q
    $sw.Stop()
    $notDone = (-not $run.Done); $elapsed = $sw.Elapsed.TotalSeconds
    $finished = Wait-Done $run 40
    $lines = Drain-Queue $q
    Check 'e) Start-EngineRun ne bloque pas : retour avant la fin du moteur (qui dure 4 s), puis fin constatee et lignes "debut" / "fin" recues' {
        $notDone -and ($elapsed -lt 3.0) -and $finished -and ($run.ExitCode -eq 0) -and ($lines -contains 'debut') -and ($lines -contains 'fin')
    } { 'notDone=' + $notDone + ' elapsed=' + $elapsed + ' finished=' + $finished + ' lines=' + ($lines -join '|') }
    # e2..e4, e6 : moteur ok
    $q = New-LineQueue
    $run = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-ok.ps1') -EngineArgs @() -Queue $q
    $null = Wait-Done $run 40
    $lines = Drain-Queue $q
    Check 'e) sortie standard lue LIGNE PAR LIGNE dans l ordre ("ligne 1" avant "ligne 2")' { ($lines -contains 'ligne 1') -and ($lines -contains 'ligne 2') -and ([array]::IndexOf($lines, 'ligne 1') -lt [array]::IndexOf($lines, 'ligne 2')) } { $lines -join '|' }
    Check 'e) sortie d ERREUR (stderr) egalement capturee' { $lines -contains 'erreur sur stderr' } { $lines -join '|' }
    Check 'e) code de sortie 0 propage' { $run.Done -and ($run.ExitCode -eq 0) } { 'ExitCode=' + $run.ExitCode }
    Check 'e) le moteur recoit WIZZ_NO_PAUSE=1 (pas de pause dans la fenetre cachee)' { $lines -contains 'NO_PAUSE=1' } { $lines -join '|' }
    # e5 : code 1
    $q = New-LineQueue
    $run = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-fail.ps1') -EngineArgs @() -Queue $q
    $null = Wait-Done $run 40
    $lines = Drain-Queue $q
    Check 'e) code de sortie 1 propage, ligne "echec simule" recue' { $run.Done -and ($run.ExitCode -eq 1) -and ($lines -contains 'echec simule') } { 'ExitCode=' + $run.ExitCode + ' ' + ($lines -join '|') }
    # e7 : plan via -PlanOnly (faux desinstalleur)
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'plan-others'
    $pr = Invoke-PlanQuery -EnginePath (Join-Path $PkgDir 'uninstall-windows.ps1') -TimeoutSec 40
    Check 'e) Invoke-PlanQuery : lance le moteur avec -PlanOnly, lit les lignes PLAN-xxx (injecte 1, Wizz, 2 autres elements)' {
        $pr.Ok -and ($pr.ExitCode -eq 0) -and ($pr.Plan.Injected -eq 1) -and $pr.Plan.Wizz -and (-not $pr.Plan.Nothing) -and (@($pr.Plan.Others).Count -eq 2) -and (@($pr.Plan.Others) -contains 'Mien.theme.css')
    } { 'Ok=' + $pr.Ok + ' code=' + $pr.ExitCode + ' lines=' + ($pr.Lines -join '|') }
    # e8 : delai depasse -> arret du processus enfant, Ok = faux
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $pr2 = Invoke-PlanQuery -EnginePath (Join-Path $PkgDir 'fake-plan-slow.ps1') -TimeoutSec 2
    $sw.Stop()
    Check 'e) Invoke-PlanQuery : delai depasse -> processus enfant arrete, Ok = faux, code -2, retour en moins de 15 s (le faux moteur dure 25 s)' { (-not $pr2.Ok) -and ($pr2.ExitCode -eq -2) -and ($sw.Elapsed.TotalSeconds -lt 15) } { 'Ok=' + $pr2.Ok + ' code=' + $pr2.ExitCode + ' t=' + $sw.Elapsed.TotalSeconds }
    # e9 : analyse des lignes PLAN
    $pl = ConvertFrom-PlanLines @('bruit', 'PLAN-INJECTED=2', 'PLAN-UNKNOWN=1', 'PLAN-WIZZ=0', 'PLAN-OTHERS=a.js|b.css|', 'PLAN-OTHERUSE=2', 'PLAN-NOTHING=1')
    $pl0 = ConvertFrom-PlanLines @('rien')
    Check 'e) ConvertFrom-PlanLines : valeurs lues, liste des autres elements nettoyee ; sans ligne PLAN -> Found = faux' {
        $pl.Found -and ($pl.Injected -eq 2) -and ($pl.Unknown -eq 1) -and ($pl.OtherUse -eq 2) -and (-not $pl.Wizz) -and $pl.Nothing -and (@($pl.Others).Count -eq 2) -and (-not $pl0.Found)
    } { ($pl | Out-String) }
    # e10 : Read-QueuedLines respecte le maximum
    $q = New-LineQueue
    foreach ($i in 1..5) { $q.Enqueue('l' + $i) }
    $sink = New-Object System.Collections.ArrayList
    $n1 = Read-QueuedLines $q $sink 3
    $n2 = Read-QueuedLines $q $sink 3
    Check 'e) Read-QueuedLines : au plus N lignes par appel, ordre conserve, file videe' { ($n1 -eq 3) -and ($n2 -eq 2) -and (($sink -join ',') -eq 'l1,l2,l3,l4,l5') -and $q.IsEmpty } { $sink -join ',' }
    # e11 : un PETIT-ENFANT garde les tubes ouverts (comme un Discord relance) : la fin du moteur doit quand meme etre detectee
    $q = New-LineQueue
    $pidFile = Join-Path $PkgDir 'grandchild.pid'
    Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $run = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-grandchild.ps1') -EngineArgs @() -Queue $q
    $fin = Wait-Done $run 45
    $sw.Stop()
    $lines = Drain-Queue $q
    $gpid = 0
    try {
        if (Test-Path -LiteralPath $pidFile) { $gpid = [int]([IO.File]::ReadAllText($pidFile).Trim()) }
    } catch { $gpid = 0 }
    if ($gpid -gt 0) { try { Stop-Process -Id $gpid -Force -ErrorAction SilentlyContinue } catch { } }
    Check 'e) petit-enfant qui garde les tubes (vit 90 s) : fin du moteur detectee en moins de 40 s (jamais bloquee sur la fermeture des tubes), code 0, lignes "avant" / "apres" recues' {
        $fin -and ($sw.Elapsed.TotalSeconds -lt 40) -and ($run.ExitCode -eq 0) -and ($lines -contains 'avant') -and ($lines -contains 'apres')
    } { 'fin=' + $fin + ' t=' + $sw.Elapsed.TotalSeconds + ' code=' + $run.ExitCode + ' lines=' + ($lines -join '|') }
    # e12 : l'enfant n'herite d'aucune variable WIZZ_* (sauf WIZZ_NO_PAUSE)
    $oldE = Set-EnvTemp @{ WIZZ_FAKE_VAR = 'x'; WIZZ_LOCALAPPDATA = 'C:\\faux\\local' }
    $q = New-LineQueue
    try {
        $run = Start-EngineRun -EnginePath (Join-Path $PkgDir 'fake-env.ps1') -EngineArgs @() -Queue $q
        $null = Wait-Done $run 40
    } finally { Restore-Env $oldE }
    $lines = Drain-Queue $q
    Check 'e) environnement de l enfant : WIZZ_FAKE_VAR, WIZZ_LOCALAPPDATA et WIZZ_NO_PROCESS (poses dans le processus parent) ABSENTS, WIZZ_NO_PAUSE=1 present' {
        ($lines -contains 'ENV_FAKE=[]') -and ($lines -contains 'ENV_LOCAL=[]') -and ($lines -contains 'ENV_NOPROC=[]') -and ($lines -contains 'ENV_PAUSE=[1]')
    } { $lines -join '|' }
}

# ---- f) scenarios de l'interface (interface detachee ou fenetre non affichee ; messages interceptes) ----
Run-Section 'f' 20 {
    Reset-GuiState
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'plan-others'
    # f1 / f2 : boucle de ticks complete (fichier d'attente -> journal -> fin)
    Start-TestRun 'fake-ok.ps1' 'install'
    Pump-Ticks
    $st = $script:GuiState
    Check 'f) cycle complet (moteur OK) : lignes lues dans le journal, fin detectee, code 0, message final "Installation terminée"' {
        (-not $st.Running) -and ($st.LastExit -eq 0) -and ($st.Tail -contains 'ligne 1') -and ($st.Tail -contains 'ligne 2') -and ($st.Tail -contains 'erreur sur stderr') -and
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Text -match 'Installation terminée') -and ($script:Msgs[0].Icon -eq 'Information')
    } { 'Running=' + $st.Running + ' exit=' + $st.LastExit + ' tail=' + ($st.Tail -join '|') + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    Reset-GuiState
    Start-TestRun 'fake-fail.ps1' 'uninstall'
    Pump-Ticks
    $st = $script:GuiState
    Check 'f) cycle complet (moteur en echec) : code 1, message final d erreur "echoue (code 1)"' {
        (-not $st.Running) -and ($st.LastExit -eq 1) -and ($st.Tail -contains 'echec simule') -and (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Text -match 'échoué \(code 1\)') -and ($script:Msgs[0].Icon -eq 'Error')
    } { 'exit=' + $st.LastExit + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    # f3 / f4 : etat final de l'interface (libelle vert / rouge)
    Reset-GuiState
    $form = New-MainForm
    try {
        $st = $script:GuiState
        $ui = $st.Ui
        Set-UiBusy $true
        $st.Runner = [pscustomobject]@{ ExitCode = 0; Done = $true }; $st.Kind = 'install'; $st.Timer = $null
        Complete-Run
        $c = $ui.Status.ForeColor
        Check 'f) fin OK : libelle "Termine" en VERT, boutons reactives, progression arretee' {
            ($ui.Status.Text -eq 'Terminé') -and ($c.G -gt $c.R) -and ($c.G -gt $c.B) -and $ui.BtnInstall.Enabled -and $ui.BtnClose.Enabled -and ($ui.Progress.Style -ne [System.Windows.Forms.ProgressBarStyle]::Marquee)
        } { 'Text=' + $ui.Status.Text + ' color=' + $c }
        Set-UiBusy $true
        $st.Runner = [pscustomobject]@{ ExitCode = 1; Done = $true }; $st.Kind = 'install'
        Complete-Run
        $c = $ui.Status.ForeColor
        Check 'f) fin en echec : libelle "Echec (voir le journal)" en ROUGE, boutons reactives' {
            ($ui.Status.Text -eq 'Échec (voir le journal)') -and ($c.R -gt $c.G) -and ($c.R -gt $c.B) -and $ui.BtnInstall.Enabled -and $ui.BtnUninstall.Enabled -and $ui.BtnClose.Enabled
        } { 'Text=' + $ui.Status.Text + ' color=' + $c }
    } finally {
        $form.Dispose()
        Reset-GuiState
    }
    # f5 / f6 : textes de confirmation
    $tI = Get-ConfirmText 'install' $null
    Check 'f) confirmation d installation : "Discord va être fermé puis relancé s il tourne. BetterDiscord sera installé si besoin" (conditionnel), accents sans U+FFFD' { ($tI -match 'Discord va être fermé puis relancé s.il tourne\. BetterDiscord sera installé si besoin') -and (-not $tI.Contains([string][char]0xFFFD)) -and (-not $tI.Contains('Ã')) } { $tI }
    $plan = @{ Found = $true; Injected = 1; Unknown = 2; OtherUse = 1; Wizz = $true; Others = @('Autre.plugin.js', 'Mien.theme.css'); Nothing = $false }
    $tU = Get-ConfirmText 'uninstall' $plan
    $tU0 = Get-ConfirmText 'uninstall' @{ Found = $true; Injected = 1; Unknown = 0; Wizz = $true; Others = @(); Nothing = $false }
    Check 'f) confirmation de desinstallation : liste ce qui sera retire (Wizz + BetterDiscord), nomme les autres plugins/themes et l etat inconnu ; sans autres elements -> pas d avertissement' {
        ($tU -match 'le plugin Wizz') -and ($tU -match 'BetterDiscord') -and ($tU -match 'Autre\.plugin\.js, Mien\.theme\.css') -and ($tU -match 'CONSERVÉS') -and ($tU -match '2 version\(s\) de Discord') -and ($tU -match 'relancé s.il tourne') -and ($tU -match 'utilisé ailleurs') -and ($tU -match 'réglages BetterDiscord') -and (-not $tU.Contains([string][char]0xFFFD)) -and (-not $tU.Contains('Ã')) -and ($tU0 -notmatch 'ATTENTION')
    } { $tU }
    # f7 : clic sur "Installer Wizz" (evenement Click REEL, appele par reflexion) -> confirmation YesNo ; "Non" -> rien ne demarre
    Reset-GuiState
    $form = New-MainForm
    try {
        $script:MsgAnswer = 'No'
        $btn = Get-Ctl $form 'btnInstall'
        $mi = [System.Windows.Forms.Control].GetMethod('OnClick', [Reflection.BindingFlags]'NonPublic,Instance')
        [void]$mi.Invoke($btn, @([EventArgs]::Empty))
        $st = $script:GuiState
        Check 'f) clic sur "Installer Wizz" : boite de confirmation Oui/Non avec le texte attendu ; reponse Non -> aucun moteur lance, rien en cours' {
            (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Buttons -eq 'YesNo') -and ($script:Msgs[0].Text -match 'Discord va être fermé puis relancé s.il tourne\. BetterDiscord sera installé si besoin') -and ($null -eq $st.Runner) -and (-not $st.Running)
        } { 'msgs=' + @($script:Msgs).Count + ' runner=' + $st.Runner }
    } finally {
        $form.Dispose()
        Reset-GuiState
        $script:MsgAnswer = 'Yes'
    }
    # f8 : desinstallation : plan lu par -PlanOnly (faux moteur), avertissement "autres plugins", reponse Non
    Reset-GuiState
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'plan-others'
    $script:MsgAnswer = 'No'
    Start-Action 'uninstall'
    $st = $script:GuiState
    Check 'f) desinstaller -> plan en lecture seule -> confirmation qui NOMME les autres plugins/themes detectes ; reponse Non -> rien ne demarre' {
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Buttons -eq 'YesNo') -and ($script:Msgs[0].Text -match 'Autre\.plugin\.js') -and ($script:Msgs[0].Text -match 'Mien\.theme\.css') -and ($null -eq $st.Runner) -and (-not $st.Running)
    } { 'msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    # f9 : rien a desinstaller
    Reset-GuiState
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'plan-nothing'
    $script:MsgAnswer = 'Yes'
    Start-Action 'uninstall'
    $st = $script:GuiState
    Check 'f) plan "rien a desinstaller" : simple message d information, AUCUNE question Oui/Non, rien ne demarre' {
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Buttons -eq 'OK') -and ($script:Msgs[0].Text -match 'Rien à désinstaller') -and ($null -eq $st.Runner)
    } { 'msgs=' + ($script:Msgs | ForEach-Object { $_.Buttons + ':' + $_.Text }) }
    # f10 : Wizz.plugin.js absent a cote de la fenetre
    Reset-GuiState
    $pf = Join-Path $PkgDir 'Wizz.plugin.js'; $pfHide = $pf + '.hidden'
    Move-Item -LiteralPath $pf -Destination $pfHide
    try { Start-Action 'install' } finally { Move-Item -LiteralPath $pfHide -Destination $pf }
    Check 'f) installer sans Wizz.plugin.js a cote de la fenetre : message d erreur, aucune confirmation, rien ne demarre' {
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Icon -eq 'Error') -and ($script:Msgs[0].Text -match 'Wizz\.plugin\.js') -and ($null -eq $script:GuiState.Runner)
    } { 'msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    # f11 / f12 : installation confirmee : demarrage (fermeture refusee pendant l'execution) puis fin
    Reset-GuiState
    $script:MsgAnswer = 'Yes'
    Start-Action 'install'
    $st = $script:GuiState
    $eRun = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
    $nBefore = @($script:Msgs).Count
    Invoke-FormClosingGuard $eRun
    Check 'f) reponse Oui : moteur (faux) lance sans bloquer, etat Running ; la fermeture de la fenetre est REFUSEE pendant l execution' {
        $st.Running -and ($null -ne $st.Runner) -and ($script:Msgs[0].Buttons -eq 'YesNo') -and $eRun.Cancel -and (@($script:Msgs).Count -eq ($nBefore + 1))
    } { 'Running=' + $st.Running + ' cancel=' + $eRun.Cancel }
    Pump-Ticks
    $st = $script:GuiState
    $eIdle = New-Object System.Windows.Forms.FormClosingEventArgs([System.Windows.Forms.CloseReason]::UserClosing, $false)
    Invoke-FormClosingGuard $eIdle
    Check 'f) fin de l installation : journal "> Lancement" + sortie du faux moteur, code 0, message final, fermeture de nouveau permise' {
        (-not $st.Running) -and ($st.LastExit -eq 0) -and ($st.Tail -contains '> Lancement : install-windows.ps1') -and ($st.Tail -contains 'stub install') -and ($st.Tail -contains 'NO_PAUSE=1') -and
        ($script:Msgs[-1].Text -match 'Installation terminée') -and (-not $eIdle.Cancel)
    } { 'Running=' + $st.Running + ' exit=' + $st.LastExit + ' tail=' + ($st.Tail -join '|') }
    # f13 : desinstallation confirmee, le faux moteur echoue (exit 1)
    Reset-GuiState
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'run-fail'
    $script:MsgAnswer = 'Yes'
    Start-Action 'uninstall'
    Pump-Ticks
    $st = $script:GuiState
    Check 'f) desinstallation confirmee, faux moteur en echec : code 1 propage, message final d erreur' {
        (-not $st.Running) -and ($st.LastExit -eq 1) -and ($st.Tail -contains 'stub uninstall') -and ($script:Msgs[-1].Icon -eq 'Error') -and ($script:Msgs[-1].Text -match 'échoué')
    } { 'exit=' + $st.LastExit + ' tail=' + ($st.Tail -join '|') + ' last=' + $script:Msgs[-1].Text }
    # f14 : moteur absent
    Reset-GuiState
    $ef = Join-Path $PkgDir 'install-windows.ps1'; $efHide = $ef + '.hidden'
    Move-Item -LiteralPath $ef -Destination $efHide
    try { Start-Action 'install' } finally { Move-Item -LiteralPath $efHide -Destination $ef }
    Check 'f) moteur absent a cote de la fenetre : message "introuvable", rien ne demarre' { (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Text -match 'introuvable') -and ($null -eq $script:GuiState.Runner) } { 'msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    # f15 : mutex tenu par un AUTRE processus -> la fenetre refuse de lancer (message, pas de confirmation, pas de moteur)
    Reset-GuiState
    $script:MsgAnswer = 'Yes'
    $hold = Start-MutexHolder
    $busyDuring = $false; $okMsg = $false
    try {
        $busyDuring = [bool](Test-InstallerBusy)
        Start-Action 'install'
        $okMsg = (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Buttons -eq 'OK') -and ($script:Msgs[0].Text -match 'déjà en cours') -and ($null -eq $script:GuiState.Runner) -and (-not $script:GuiState.Running)
    } finally { Stop-MutexHolder $hold }
    $busyAfter = [bool](Test-InstallerBusy)
    Check 'f) mutex Local\Wizz-Installer tenu par un autre processus : Test-InstallerBusy vrai, Start-Action refuse ("deja en cours", ni confirmation ni moteur) ; une fois libere, Test-InstallerBusy faux (la fenetre ne garde jamais le mutex)' {
        ($hold.State -eq 'held') -and $busyDuring -and $okMsg -and (-not $busyAfter)
    } { 'holder=' + $hold.State + ' during=' + $busyDuring + ' okMsg=' + $okMsg + ' after=' + $busyAfter + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    # f16 : un moteur tourne deja -> aucun 2e moteur
    Reset-GuiState
    $script:GuiState.Running = $true
    Start-Action 'install'
    Start-Run 'install' (Join-Path $PkgDir 'install-windows.ps1')
    Check 'f) un moteur tourne deja (Running) : Start-Action et Start-Run ne lancent RIEN (ni message, ni 2e moteur)' { (@($script:Msgs).Count -eq 0) -and ($null -eq $script:GuiState.Runner) } { 'msgs=' + @($script:Msgs).Count }
    Reset-GuiState
    # f17 : plan "rien a faire" mais etat inconnu : jamais "Rien a desinstaller"
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'plan-unknown'
    $script:MsgAnswer = 'Yes'
    Start-Action 'uninstall'
    Check 'f) plan vide mais etat inconnu (Unknown teste AVANT Nothing) : message d avertissement "etat inconnu", jamais "Rien a desinstaller", aucune question Oui/Non, rien ne demarre' {
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Buttons -eq 'OK') -and ($script:Msgs[0].Icon -eq 'Warning') -and ($script:Msgs[0].Text -match 'état inconnu') -and ($script:Msgs[0].Text -notmatch 'Rien à désinstaller') -and ($null -eq $script:GuiState.Runner)
    } { 'msgs=' + ($script:Msgs | ForEach-Object { $_.Icon + ':' + $_.Text }) }
    # f18 : fin partielle (code 2) : libelle orange et message qui liste ce qui reste
    Reset-GuiState
    $form = New-MainForm
    try {
        $st = $script:GuiState
        $ui = $st.Ui
        Set-UiBusy $true
        $st.Runner = [pscustomobject]@{ ExitCode = 2; Done = $true }; $st.Kind = 'uninstall'; $st.Timer = $null
        $st.Tail = New-Object System.Collections.ArrayList
        foreach ($l in @('bruit', 'Desinstallation partielle: il reste a faire a la main :', '  - premier reste', '  - second reste', '', 'Wizz est retire')) { [void]$st.Tail.Add($l) }
        $script:Msgs.Clear()
        Complete-Run
        $c = $ui.Status.ForeColor
        Check 'f) fin partielle (code 2) : libelle "Partiel (voir le journal)" en ORANGE (R > G > B), message Warning qui liste "premier reste" et "second reste", boutons reactives' {
            ($ui.Status.Text -eq 'Partiel (voir le journal)') -and ($c.R -gt $c.G) -and ($c.G -gt $c.B) -and (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Icon -eq 'Warning') -and ($script:Msgs[0].Text -match 'premier reste') -and ($script:Msgs[0].Text -match 'second reste') -and ($script:Msgs[0].Text -match 'PARTIELLE') -and $ui.BtnUninstall.Enabled -and $ui.BtnClose.Enabled
        } { 'Text=' + $ui.Status.Text + ' color=' + $c + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Icon + ':' + $_.Text }) }
    } finally {
        $form.Dispose()
        Reset-GuiState
    }
    # f19 : cycle complet : l enfant recoit -Yes, sort avec le code 2 -> fin partielle
    Reset-GuiState
    Write-F (Join-Path $PkgDir 'stub-mode.txt') 'run-partial'
    $script:MsgAnswer = 'Yes'
    Start-Action 'uninstall'
    Pump-Ticks
    $st = $script:GuiState
    Check 'f) desinstallation confirmee, faux moteur qui sort en code 2 : le moteur recoit -Yes (YES=True), code 2 propage, message final Warning qui liste "item un" et "item deux"' {
        (-not $st.Running) -and ($st.LastExit -eq 2) -and ($st.Tail -contains 'YES=True') -and ($script:Msgs[-1].Icon -eq 'Warning') -and ($script:Msgs[-1].Text -match 'item un') -and ($script:Msgs[-1].Text -match 'item deux')
    } { 'exit=' + $st.LastExit + ' tail=' + ($st.Tail -join '|') + ' last=' + $script:Msgs[-1].Text }
    # f20 : Get-RemainingFromLog
    $rl1 = @(Get-RemainingFromLog @('x', 'il reste a faire a la main :', '  - a', '  - b', 'suite', '  - c'))
    $rl2 = @(Get-RemainingFromLog @('rien', 'a faire'))
    $rl3 = @(Get-RemainingFromLog @('reste a faire a la main :', '  - ancien', 'autre', 'reste a faire a la main :', '  - recent'))
    Check 'f) Get-RemainingFromLog : lit les lignes "  - xxx" apres la derniere ligne "reste a faire a la main" (s arrete a la premiere autre ligne) ; aucune ligne -> liste vide' {
        ($rl1.Count -eq 2) -and ($rl1[0] -eq 'a') -and ($rl1[1] -eq 'b') -and ($rl2.Count -eq 0) -and ($rl3.Count -eq 1) -and ($rl3[0] -eq 'recent')
    } { 'rl1=' + ($rl1 -join ',') + ' rl3=' + ($rl3 -join ',') }
}

# ---- g) chemins difficiles (espaces, accents, parentheses, &), lanceurs .vbs / .bat avec une FAUSSE fenetre, console, erreur de demarrage ----
Run-Section 'g' 7 {
    Reset-GuiState
    $QuirkDir = Join-Path $Base 'Léa Martin\Téléchargements\Wizz (1) & co'
    New-Item -ItemType Directory -Path $QuirkDir -Force | Out-Null
    foreach ($n in @('install-windows.ps1', 'uninstall-windows.ps1', 'fake-ok.ps1', 'Wizz.plugin.js')) { Copy-Item -LiteralPath (Join-Path $PkgDir $n) -Destination (Join-Path $QuirkDir $n) }
    Write-F (Join-Path $QuirkDir 'fake-quirk.ps1') @'
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'quirk-ran.txt'), $PSScriptRoot + '|' + $env:WIZZ_NO_PAUSE)
Write-Host 'QUIRK-OK'
exit 0
'@
    # g1 : Start-EngineRun depuis le dossier difficile (le moteur est lance avec -File "<chemin>")
    $oldGuiDir = $script:GuiDir
    $script:GuiDir = $QuirkDir
    $run = $null; $q = New-LineQueue
    try {
        $run = Start-EngineRun -EnginePath (Join-Path $QuirkDir 'fake-quirk.ps1') -EngineArgs @() -Queue $q
        $null = Wait-Done $run 40
    } finally { $script:GuiDir = $oldGuiDir }
    $lines = Drain-Queue $q
    $marker = ''
    try { $marker = [IO.File]::ReadAllText((Join-Path $QuirkDir 'quirk-ran.txt')) } catch { }
    Check 'g) Start-EngineRun depuis "...\Léa Martin\Téléchargements\Wizz (1) & co" : le faux moteur tourne, code 0, "QUIRK-OK" lu, et son $PSScriptRoot est exactement ce dossier (accents compris)' {
        $run.Done -and ($run.ExitCode -eq 0) -and ($lines -contains 'QUIRK-OK') -and ($marker -eq ($QuirkDir + '|1'))
    } { 'exit=' + $run.ExitCode + ' lines=' + ($lines -join '|') + ' marker=' + $marker + ' attendu=' + $QuirkDir }
    # g2 : parcours complet (confirmation -> moteur -> fin) depuis ce dossier
    Reset-GuiState
    $script:GuiDir = $QuirkDir
    $script:MsgAnswer = 'Yes'
    try {
        Start-Action 'install'
        Pump-Ticks
    } finally { $script:GuiDir = $oldGuiDir }
    $st = $script:GuiState
    Check 'g) Start-Action install depuis le dossier difficile : moteur résolu dans ce dossier, journal "> Lancement : install-windows.ps1" + "stub install", code 0, message "Installation terminée"' {
        (-not $st.Running) -and ($st.LastExit -eq 0) -and ($st.Tail -contains '> Lancement : install-windows.ps1') -and ($st.Tail -contains 'stub install') -and ($script:Msgs[-1].Text -match 'Installation terminée')
    } { 'exit=' + $st.LastExit + ' tail=' + ($st.Tail -join '|') + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    Reset-GuiState
    # FAUSSE fenetre : ecrit un marqueur (dossier, apartment) puis sort ; aucune interface.
    $stubGui = @'
$apt = [string][Threading.Thread]::CurrentThread.ApartmentState
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'gui-ran.txt'), $PSScriptRoot + '|' + $apt)
exit 0
'@
    function Wait-Marker([string]$path, [int]$sec = 45) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ((-not (Test-Path -LiteralPath $path)) -and ($sw.Elapsed.TotalSeconds -lt $sec)) { Start-Sleep -Milliseconds 150 }
        Start-Sleep -Milliseconds 300
        if (Test-Path -LiteralPath $path) { return [IO.File]::ReadAllText($path) }
        return ''
    }
    $mk = Join-Path $QuirkDir 'gui-ran.txt'
    # g3 : .vbs depuis le dossier difficile
    Write-F (Join-Path $QuirkDir 'wizz-installer-gui.ps1') $stubGui
    Copy-Item -LiteralPath $VbsPath -Destination (Join-Path $QuirkDir 'Wizz-Installateur.vbs')
    Remove-Item -LiteralPath $mk -Force -ErrorAction SilentlyContinue
    $psi = New-Object Diagnostics.ProcessStartInfo((Join-Path $env:SystemRoot 'System32\wscript.exe'), ('//nologo "' + (Join-Path $QuirkDir 'Wizz-Installateur.vbs') + '"'))
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $wp = [Diagnostics.Process]::Start($psi)
    $okExit = $wp.WaitForExit(30000)
    $m3 = Wait-Marker $mk
    Check 'g) Wizz-Installateur.vbs lancé depuis le dossier difficile : wscript sort en 0, la fausse fenêtre est lancée par powershell.exe avec -File "<dossier>\wizz-installer-gui.ps1" (dossier exact, accents/parenthèses/& compris) en STA' {
        $okExit -and ($wp.ExitCode -eq 0) -and ($m3 -eq ($QuirkDir + '|STA'))
    } { 'exit=' + $wp.ExitCode + ' marker=[' + $m3 + '] attendu=' + $QuirkDir + '|STA' }
    # g4 : .bat (chemin normal : via le .vbs) depuis le dossier difficile
    Copy-Item -LiteralPath $LauncherPath -Destination (Join-Path $QuirkDir 'Wizz-Installateur.bat')
    Remove-Item -LiteralPath $mk -Force -ErrorAction SilentlyContinue
    function Invoke-Bat([string]$bat) {
        $o = Set-EnvTemp @{ WIZZ_NO_PAUSE = '1' }
        try {
            $pi = New-Object Diagnostics.ProcessStartInfo((Join-Path $env:SystemRoot 'System32\cmd.exe'), ('/c ""' + $bat + '""'))
            $pi.UseShellExecute = $false; $pi.CreateNoWindow = $true; $pi.RedirectStandardOutput = $true; $pi.RedirectStandardError = $true
            $pr = [Diagnostics.Process]::Start($pi)
            $so = $pr.StandardOutput.ReadToEnd(); $se = $pr.StandardError.ReadToEnd()
            $fin = $pr.WaitForExit(60000)
            return [pscustomobject]@{ Done = $fin; Code = $pr.ExitCode; Out = ($so + $se) }
        } finally { Restore-Env $o }
    }
    $r4 = Invoke-Bat (Join-Path $QuirkDir 'Wizz-Installateur.bat')
    $m4 = Wait-Marker $mk
    Check 'g) Wizz-Installateur.bat lancé depuis le dossier difficile (chemin normal, via Wizz-Installateur.vbs) : code 0, aucune erreur, la fausse fenêtre tourne dans ce dossier en STA' {
        $r4.Done -and ($r4.Code -eq 0) -and ($m4 -eq ($QuirkDir + '|STA')) -and ($r4.Out -notmatch 'ERREUR')
    } { 'code=' + $r4.Code + ' marker=[' + $m4 + '] out=' + $r4.Out }
    # g5 : .bat sans .vbs (repli : PowerShell intermediaire + CreateNoWindow) depuis le dossier difficile
    Remove-Item -LiteralPath (Join-Path $QuirkDir 'Wizz-Installateur.vbs') -Force
    Remove-Item -LiteralPath $mk -Force -ErrorAction SilentlyContinue
    $r5 = Invoke-Bat (Join-Path $QuirkDir 'Wizz-Installateur.bat')
    $m5 = Wait-Marker $mk
    Check 'g) Wizz-Installateur.bat SANS .vbs (repli) depuis le dossier difficile : code 0, la fausse fenêtre est lancée dans ce dossier en STA (chemin transmis par variable d environnement, sans souci de guillemets)' {
        $r5.Done -and ($r5.Code -eq 0) -and ($m5 -eq ($QuirkDir + '|STA')) -and ($r5.Out -notmatch 'ERREUR')
    } { 'code=' + $r5.Code + ' marker=[' + $m5 + '] out=' + $r5.Out }
    # g6 : Hide-OwnConsole ne detache rien sous WIZZ_LIB_ONLY
    $oh = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    $hs = $null
    try { $hs = Hide-OwnConsole } finally { Restore-Env $oh }
    Check 'g) Hide-OwnConsole sous WIZZ_LIB_ONLY : renvoie "lib-only", ne lève rien, ne charge même pas la classe P/Invoke (le processus de test n est ni masqué ni détaché)' {
        ($hs -eq 'lib-only') -and (-not ('WizzConsole' -as [type]))
    } { 'statut=' + $hs + ' type=' + [bool]('WizzConsole' -as [type]) }
    # g7 : erreur de demarrage lisible
    Reset-GuiState
    $errRec = $null
    try { throw 'Add-Type a échoué (simulé)' } catch { $errRec = $_ }
    $logFile = Join-Path ([IO.Path]::GetTempPath()) 'wizz-gui-erreur.log'
    Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue
    $logRet = Show-StartupFailure $errRec
    $logTxt = ''
    $logBytes = @()
    try { $logBytes = [IO.File]::ReadAllBytes($logFile); $logTxt = [IO.File]::ReadAllText($logFile) } catch { }
    Check 'g) Show-StartupFailure : écrit %TEMP%\wizz-gui-erreur.log (UTF-8, détail + dossier) et affiche UNE boîte d erreur claire (message, détail, chemin du journal, repli install-windows.bat)' {
        ($logRet -eq $logFile) -and ($logTxt -match 'Add-Type a échoué \(simulé\)') -and ($logTxt -match 'Échec au démarrage') -and ($logBytes.Count -gt 3) -and ($logBytes[0] -eq 0xEF) -and
        (@($script:Msgs).Count -eq 1) -and ($script:Msgs[0].Icon -eq 'Error') -and ($script:Msgs[0].Text -match 'n.a pas pu démarrer') -and ($script:Msgs[0].Text -match 'Détail : Add-Type a échoué') -and
        $script:Msgs[0].Text.Contains($logFile) -and ($script:Msgs[0].Text -match 'install-windows\.bat')
    } { 'ret=' + $logRet + ' log=' + $logTxt + ' msgs=' + ($script:Msgs | ForEach-Object { $_.Text }) }
    Reset-GuiState
}

# =====================================================================================
# w) temoin de non-contamination + stub piege
# =====================================================================================
Run-Section 'w' 2 {
    $after = Get-RealWitness
    Check 'w) vrai Discord inchange (processus principal, dossiers app-*, .asar, BetterDiscord, plugin Wizz)' { $after -eq $WitnessBefore } { "AVANT:`n" + $WitnessBefore + "`nAPRES:`n" + $after }
    Check 'w) stub piege global JAMAIS appele' { -not (Test-Path $TrapMarker) } { 'le stub piege de la section 0 a ete appele' }
}

# ---- bilan ----
$expectedTotal = $script:Declared
$actualTotal = $script:Pass + $script:Fail + $script:Skip - $script:Meta
if ($actualTotal -ne $expectedTotal) {
    $script:Fail++
    Write-Host ('FAIL  nombre d assertions : attendu ' + $expectedTotal + ', obtenu ' + $actualTotal + ' (assertions perdues ou en trop)')
}
Remove-Item -LiteralPath $Base -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ('Resultat : ' + $script:Pass + ' PASS, ' + $script:Fail + ' FAIL, ' + $script:Skip + ' SKIP (attendu : ' + $expectedTotal + ' assertions)')
if ($script:Fail -gt 0) { exit 1 }
exit 0
