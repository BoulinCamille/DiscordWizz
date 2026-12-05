# Wizz - installateur Windows "tout-en-un" (PowerShell 5.1 compatible, ASCII pur).
#
# Lance par install-windows.bat. Installe BetterDiscord s'il manque (CLI officielle
# bdcli v1.0.0, telechargee depuis GitHub et verifiee par SHA256), puis copie
# Wizz.plugin.js (place a cote de ce script) dans %APPDATA%\BetterDiscord\plugins.
#
# Variables d'environnement de TEST (sans effet par defaut) :
#   WIZZ_LOCALAPPDATA  remplace %LOCALAPPDATA% (dossier Discord)
#   WIZZ_APPDATA       remplace %APPDATA% (dossier BetterDiscord)
#   WIZZ_BDCLI_PATH    utilise cet executable/.cmd au lieu de telecharger bdcli
#                      (saute le telechargement et la verification de hash)
#   WIZZ_NO_PROCESS=1  ne touche a aucun processus Discord (ni arret ni relance)
#   WIZZ_SKIP_NETCHECK=1  saute le test reseau
#   WIZZ_NO_PAUSE=1    (lu par le .bat) pas de pause finale
#   WIZZ_NO_NETWORK=1  Test-Network et Get-Bdcli levent une erreur des le debut (aucun reseau)
#   WIZZ_LIB_ONLY=1    charge uniquement les fonctions, sans rien executer
#   WIZZ_ALLOW_ADMIN=1 saute le refus d'execution en administrateur (tests)
# GARDE-FOU (liste blanche) : si l'une des variables WIZZ_LOCALAPPDATA / WIZZ_APPDATA est definie,
# les DEUX doivent l'etre, ainsi que WIZZ_BDCLI_PATH ; elles ne doivent jamais designer le vrai
# %LOCALAPPDATA% / %APPDATA% ; et CHACUN de ces deux dossiers doit contenir un fichier marqueur
# ".wizz-fake-root" (cree uniquement par le harnais de test). WIZZ_BDCLI_PATH seul est refuse.
# Sinon : arret immediat (code 1), rien n'est touche. Sans aucune variable WIZZ_* : chemins reels.
#
# REMISE EN ETAT : si la phase d'installation (fermeture de Discord, bdcli, verification sur
# disque) echoue, le script remet Discord et BetterDiscord dans l'etat memorise AVANT la
# tentative (voir Get-InstallSnapshot / Invoke-InstallRollback), puis relance Discord.
#
# EXCLUSION MUTUELLE : un mutex nomme "Local\Wizz-Installer" est pris pendant toute l'installation ; s'il est
# deja pris par une autre installation / desinstallation : message "Une installation ou desinstallation est
# deja en cours", code 1, rien n'est modifie.
#
# Code de sortie : 0 = succes, 1 = echec (Discord remis en l'etat et relance s'il tournait).

$ErrorActionPreference = 'Stop'

$BdcliVersion = 'v1.0.0'
$BdcliBase = 'https://github.com/BetterDiscord/cli/releases/download/' + $BdcliVersion + '/'
$BdcliAssets = @{
    'amd64' = @{ File = 'bdcli_1.0.0_windows_amd64.zip'; Sha256 = '4cc9ebf30c99311caf72ba2fad90d6c4a5ce2b77be4b83f7de8589d5de023b80' }
    'arm64' = @{ File = 'bdcli_1.0.0_windows_arm64.zip'; Sha256 = '60838d7f7e4d6a70c76dedeee1e84bd551f3e32691cad8a690d6c08661131769' }
}

$script:DiscordWasRunning = $false
$script:TempDir = $null

function Say([string]$m) { Write-Host $m }

$script:LockName = 'Local\Wizz-Installer'

function Enter-WizzLock {
    # Prend le mutex nomme sans attendre. Renvoie @{ Mutex; Busy; Error }. Un mutex abandonne par un processus
    # tue est repris (AbandonedMutexException). Re-acquerable dans le meme processus (mutex recursif).
    $r = @{ Mutex = $null; Busy = $false; Error = '' }
    $m = $null
    try {
        $m = New-Object System.Threading.Mutex($false, $script:LockName)
        $got = $false
        try { $got = $m.WaitOne(0) } catch {
            $ex = $_.Exception
            if (($ex -is [System.Threading.AbandonedMutexException]) -or ($ex.InnerException -is [System.Threading.AbandonedMutexException])) { $got = $true } else { throw }
        }
        if ($got) { $r.Mutex = $m } else { $r.Busy = $true; $m.Dispose() }
    } catch {
        $r.Error = $_.Exception.Message
        if ($m) { try { $m.Dispose() } catch { } }
    }
    return $r
}

function Exit-WizzLock($Lock) {
    if (($null -eq $Lock) -or ($null -eq $Lock.Mutex)) { return }
    try { $Lock.Mutex.ReleaseMutex() } catch { }
    try { $Lock.Mutex.Dispose() } catch { }
}

function Get-NormPath([string]$p) {
    try { return [IO.Path]::GetFullPath($p).TrimEnd('\', '/') } catch { return $p.TrimEnd('\', '/') }
}

function Test-FakeRootMarker([string]$Dir) {
    if (-not $Dir) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Dir '.wizz-fake-root') -PathType Leaf)
}

function Get-EnvGuardError([string]$Local, [string]$App, [string]$Bdcli, [string]$RealLocal, [string]$RealApp) {
    # Garde-fou du mode test (LISTE BLANCHE). Renvoie un message d'erreur, ou $null si tout va bien.
    $hasL = [bool]$Local; $hasA = [bool]$App; $hasB = [bool]$Bdcli
    if (-not ($hasL -or $hasA -or $hasB)) { return $null }
    if ($hasB -and -not ($hasL -or $hasA)) {
        return 'Mode test incoherent : WIZZ_BDCLI_PATH defini seul (sans WIZZ_LOCALAPPDATA ni WIZZ_APPDATA). Abandon, rien n''a ete touche.'
    }
    if ($hasL -ne $hasA) {
        return 'Mode test incoherent : WIZZ_LOCALAPPDATA et WIZZ_APPDATA doivent etre definis ENSEMBLE. Abandon, rien n''a ete touche.'
    }
    if ($hasL -and -not $hasB) {
        return 'Mode test incoherent : WIZZ_LOCALAPPDATA / WIZZ_APPDATA sans WIZZ_BDCLI_PATH (le vrai bdcli pourrait etre telecharge et lance). Abandon, rien n''a ete touche.'
    }
    if ($hasL) {
        if ($RealLocal -and ((Get-NormPath $Local) -ieq (Get-NormPath $RealLocal))) {
            return 'Mode test refuse : WIZZ_LOCALAPPDATA designe le VRAI %LOCALAPPDATA% (donc le vrai Discord). Abandon, rien n''a ete touche.'
        }
        if ($RealApp -and ((Get-NormPath $App) -ieq (Get-NormPath $RealApp))) {
            return 'Mode test refuse : WIZZ_APPDATA designe le VRAI %APPDATA% (donc le vrai BetterDiscord). Abandon, rien n''a ete touche.'
        }
        # Liste blanche : seuls les dossiers factices portant le marqueur du harnais sont acceptes
        # (une comparaison de chemins se contourne : noms courts 8.3, jonctions, prefixe \\?\).
        if (-not (Test-FakeRootMarker $Local)) {
            return 'Mode test refuse : WIZZ_LOCALAPPDATA ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptes). Abandon, rien n''a ete touche.'
        }
        if (-not (Test-FakeRootMarker $App)) {
            return 'Mode test refuse : WIZZ_APPDATA ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptes). Abandon, rien n''a ete touche.'
        }
    }
    return $null
}

function Get-EnvGuardErrorFromEnv {
    # Les "vrais" dossiers viennent de l'OS (pas des variables d'environnement, falsifiables).
    $rl = ''; $ra = ''
    try { $rl = [Environment]::GetFolderPath('LocalApplicationData') } catch { }
    try { $ra = [Environment]::GetFolderPath('ApplicationData') } catch { }
    return (Get-EnvGuardError $env:WIZZ_LOCALAPPDATA $env:WIZZ_APPDATA $env:WIZZ_BDCLI_PATH $rl $ra)
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-DiscordProcesses([string]$LocalAppData) {
    # Uniquement les Discord de la session Windows courante ET dont l'executable est sous
    # <LocalAppData>\Discord\ (pas un autre utilisateur, pas un autre programme nomme Discord).
    # Un processus dont le chemin est illisible est ecarte (on ne touche pas a ce qu'on ne peut pas identifier).
    $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $root = (Get-NormPath (Join-Path $LocalAppData 'Discord')) + '\'
    return @(Get-Process -Name 'Discord' -ErrorAction SilentlyContinue | Where-Object {
        ($_.SessionId -eq $sid) -and $_.Path -and ([string]$_.Path).StartsWith($root, [StringComparison]::OrdinalIgnoreCase)
    })
}

function Remove-PartialInjection([string]$Resources, [bool]$ExistedBefore) {
    # Supprime resources\app UNIQUEMENT s'il n'existait pas avant bdcli. Renvoie :
    # 'kept' (existait avant), 'none' (rien a supprimer), 'removed', 'failed'.
    $app = Join-Path $Resources 'app'
    if ($ExistedBefore) { return 'kept' }
    if (-not (Test-Path -LiteralPath $app)) { return 'none' }
    if (((Split-Path -Leaf $Resources) -ne 'resources') -or ((Split-Path -Leaf $app) -ne 'app')) { return 'failed' }
    try { Remove-Item -LiteralPath $app -Recurse -Force -ErrorAction Stop; return 'removed' } catch { return 'failed' }
}

# ---------- Instantane et remise en etat (rollback) ----------

function Get-BdHashPattern {
    # Chemins relatifs (sous %APPDATA%\BetterDiscord) dont le SHA256 est memorise.
    return '^(plugins|themes)\\|^data\\betterdiscord\.asar$|^data\\stable\\plugins\.json$'
}

function Get-Sha256Safe([string]$Path) {
    # SHA256 majuscule, lecture partagee (un fichier ouvert par Discord ne bloque pas la lecture).
    $fs = [IO.File]::Open($Path, 'Open', 'Read', ([IO.FileShare]'ReadWrite,Delete'))
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { return ([BitConverter]::ToString($sha.ComputeHash($fs))).Replace('-', '') } finally { $sha.Dispose() }
    } finally {
        $fs.Dispose()
    }
}

function Get-FileSnap([string]$Path) {
    $s = @{ Exists = $false; Size = [long]-1; Sha256 = '' }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $s.Exists = $true
        $s.Size = [long](Get-Item -LiteralPath $Path -Force).Length
        $s.Sha256 = Get-Sha256Safe $Path
    }
    return $s
}

function Get-TreeInventory([string]$Root, [string]$HashPattern = '') {
    # Inventaire d'un arbre : cle = chemin relatif en minuscules ; valeur = @{ Rel; Dir; Size; Sha256; Reparse }.
    # Ne descend JAMAIS dans un point d'analyse (jonction / lien). SHA256 calcule seulement si le chemin
    # relatif correspond a $HashPattern. Leve une exception si l'arbre n'est pas lisible.
    $inv = @{}
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $inv }
    $base = Get-NormPath $Root
    $stack = New-Object System.Collections.Stack
    $stack.Push($base)
    while ($stack.Count -gt 0) {
        $dir = [string]$stack.Pop()
        foreach ($it in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop)) {
            $rel = $it.FullName.Substring($base.Length + 1)
            $reparse = (($it.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
            if ($it.PSIsContainer) {
                $inv[$rel.ToLowerInvariant()] = @{ Rel = $rel; Dir = $true; Size = [long]-1; Sha256 = ''; Reparse = $reparse }
                if (-not $reparse) { $stack.Push($it.FullName) }
            } else {
                $h = ''
                if ($HashPattern -and ($rel -match $HashPattern)) { $h = Get-Sha256Safe $it.FullName }
                $inv[$rel.ToLowerInvariant()] = @{ Rel = $rel; Dir = $false; Size = [long]$it.Length; Sha256 = $h; Reparse = $reparse }
            }
        }
    }
    return $inv
}

function Get-InstallSnapshot([string]$Res, [string]$AppData, [string]$LocalAppData) {
    # Memorise l'etat AVANT toute fermeture de Discord et tout appel a bdcli. Lecture seule.
    # Leve une exception si l'etat n'a pas pu etre releve (l'installation ne doit alors pas commencer).
    $bd = Join-Path $AppData 'BetterDiscord'
    $appDir = Join-Path $Res 'app'
    return @{
        Resources      = $Res
        AppData        = $AppData
        BdRoot         = $bd
        DiscordRunning = [bool](Test-DiscordRunning $LocalAppData)
        AppAsar        = (Get-FileSnap (Join-Path $Res 'app.asar'))
        BdAsar         = (Get-FileSnap (Join-Path $Res 'betterdiscord.app.asar'))
        AppDirExists   = [bool](Test-Path -LiteralPath $appDir)
        AppInv         = (Get-TreeInventory $appDir)
        BdRootExists   = [bool](Test-Path -LiteralPath $bd -PathType Container)
        BdInv          = (Get-TreeInventory $bd (Get-BdHashPattern))
    }
}

function Test-PathInside([string]$Path, [string]$Dir) {
    return ((Get-NormPath $Path).StartsWith(((Get-NormPath $Dir) + '\'), [StringComparison]::OrdinalIgnoreCase))
}

function Test-BdOwnFile([string]$Rel) {
    # Fichiers que bdcli cree dans %APPDATA%\BetterDiscord (seuls fichiers que la remise en etat peut supprimer).
    return (($Rel -imatch '^data\\betterdiscord\.asar$') -or ($Rel -imatch '^data\\stable\\[^\\]+\.json$'))
}

function Test-BdOwnDir([string]$Rel) {
    return (@('data', 'data\stable', 'plugins', 'themes') -contains $Rel.ToLowerInvariant())
}

function New-Diff([string]$Msg, [string]$Repair) {
    return [pscustomobject]@{ Msg = $Msg; Repair = $Repair }
}

function Get-InventoryDiff($I0, $I1) {
    $miss = New-Object System.Collections.ArrayList
    $chg = New-Object System.Collections.ArrayList
    $add = New-Object System.Collections.ArrayList
    foreach ($k in @($I0.Keys)) {
        $x = $I0[$k]
        if (-not $I1.ContainsKey($k)) { [void]$miss.Add($x.Rel); continue }
        $y = $I1[$k]
        if ($x.Dir -ne $y.Dir) { [void]$chg.Add($x.Rel); continue }
        if (-not $x.Dir) {
            if ($x.Size -ne $y.Size) { [void]$chg.Add($x.Rel) }
            elseif ($x.Sha256 -and ($x.Sha256 -ne $y.Sha256)) { [void]$chg.Add($x.Rel) }
        }
    }
    foreach ($k in @($I1.Keys)) {
        if (-not $I0.ContainsKey($k)) { [void]$add.Add($I1[$k].Rel) }
    }
    return [pscustomobject]@{ Missing = @($miss.ToArray()); Changed = @($chg.ToArray()); Added = @($add.ToArray()) }
}

function Compare-InstallSnapshot($Snap) {
    # Compare l'etat ACTUEL au snapshot. Renvoie un tableau d'ecarts { Msg; Repair } (vide = identique).
    $d = New-Object System.Collections.ArrayList
    $res = [string]$Snap.Resources
    $appAsar = Join-Path $res 'app.asar'
    $bdAsar = Join-Path $res 'betterdiscord.app.asar'
    $appDir = Join-Path $res 'app'
    $bd = [string]$Snap.BdRoot
    $reinstall = 'Reinstalle Discord depuis discord.com (ton dossier BetterDiscord est conserve), puis relance install-windows.bat.'

    $a0 = $Snap.AppAsar; $a1 = Get-FileSnap $appAsar
    if ($a0.Exists -ne $a1.Exists) {
        if ($a0.Exists) {
            $fix = $reinstall
            if (Test-Path -LiteralPath $bdAsar -PathType Leaf) { $fix = 'Dans ' + $res + ' renomme le fichier betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord.' }
            [void]$d.Add((New-Diff ('app.asar a disparu : ' + $appAsar) $fix))
        } else {
            [void]$d.Add((New-Diff ('app.asar est apparu alors qu''il n''existait pas avant : ' + $appAsar) 'Laisse ce fichier (ce script ne supprime jamais un .asar de Discord). Si Discord ne demarre plus, reinstalle Discord depuis discord.com.'))
        }
    } elseif ($a0.Exists) {
        if (($a0.Size -ne $a1.Size) -or ($a0.Sha256 -and ($a0.Sha256 -ne $a1.Sha256))) {
            [void]$d.Add((New-Diff ('app.asar a ete modifie (taille ou SHA256 different) : ' + $appAsar) $reinstall))
        }
    }

    $b0 = $Snap.BdAsar; $b1 = Get-FileSnap $bdAsar
    if ($b0.Exists -ne $b1.Exists) {
        if ($b1.Exists) {
            $fix = 'Laisse ce fichier : ce script ne supprime jamais un .asar de Discord.'
            if (-not $a1.Exists) { $fix = 'Dans ' + $res + ' renomme ce fichier en app.asar (sans rien supprimer), puis relance Discord.' }
            [void]$d.Add((New-Diff ('betterdiscord.app.asar est present alors qu''il n''existait pas avant : ' + $bdAsar) $fix))
        } else {
            [void]$d.Add((New-Diff ('betterdiscord.app.asar a disparu : ' + $bdAsar) $reinstall))
        }
    } elseif ($b0.Exists -and ($b0.Size -ne $b1.Size)) {
        [void]$d.Add((New-Diff ('betterdiscord.app.asar a ete modifie (taille differente) : ' + $bdAsar) $reinstall))
    }

    $e1 = [bool](Test-Path -LiteralPath $appDir)
    if ([bool]$Snap.AppDirExists -ne $e1) {
        if ($e1) {
            [void]$d.Add((New-Diff ('Le dossier resources\app (cree par la tentative) est encore la : ' + $appDir) ('Supprime ce dossier a la main (jamais app.asar) : ' + $appDir + ' puis relance Discord.')))
        } else {
            [void]$d.Add((New-Diff ('Le dossier resources\app a disparu : ' + $appDir) 'Relance install-windows.bat : BetterDiscord le recree.'))
        }
    } elseif ($e1) {
        $df = Get-InventoryDiff $Snap.AppInv (Get-TreeInventory $appDir)
        if (($df.Missing.Count + $df.Changed.Count + $df.Added.Count) -gt 0) {
            [void]$d.Add((New-Diff ('Le contenu du dossier ' + $appDir + ' a change pendant la tentative (existait deja avant).') ('Si Discord ne demarre plus correctement, supprime ce dossier a la main (' + $appDir + ', jamais app.asar), puis relance Discord et install-windows.bat.')))
        }
    }

    $bdNow = [bool](Test-Path -LiteralPath $bd -PathType Container)
    if (-not [bool]$Snap.BdRootExists) {
        if ($bdNow) {
            [void]$d.Add((New-Diff ('Le dossier BetterDiscord (absent avant la tentative) est encore la : ' + $bd) ('Si tu n''y as rien mis toi-meme, supprime ce dossier : ' + $bd)))
        }
    } elseif (-not $bdNow) {
        [void]$d.Add((New-Diff ('Le dossier BetterDiscord a disparu : ' + $bd) 'Ce script ne supprime jamais un dossier BetterDiscord preexistant : restaure-le depuis une sauvegarde.'))
    } else {
        $df = Get-InventoryDiff $Snap.BdInv (Get-TreeInventory $bd (Get-BdHashPattern))
        foreach ($x in @($df.Missing | Select-Object -First 5)) {
            [void]$d.Add((New-Diff ('Element de BetterDiscord disparu : ' + $x) 'Ce script ne peut pas le restaurer : remets-le depuis ta sauvegarde.'))
        }
        foreach ($x in @($df.Changed | Select-Object -First 5)) {
            [void]$d.Add((New-Diff ('Element de BetterDiscord modifie par la tentative : ' + $x) 'Ce script ne peut pas restaurer l''ancien contenu : remets-le depuis ta sauvegarde.'))
        }
        foreach ($x in @($df.Added | Select-Object -First 5)) {
            [void]$d.Add((New-Diff ('Element cree par la tentative et laisse en place : ' + $x) ('Supprime-le a la main s''il ne t''appartient pas : ' + (Join-Path $bd $x))))
        }
    }
    return @($d.ToArray())
}

function Restore-BetterDiscordTree($Snap, $Actions, $Warnings) {
    # Ne supprime QUE des elements absents du snapshot ET reconnus comme crees par bdcli
    # (data\betterdiscord.asar, data\stable\*.json, dossiers data\ data\stable\ plugins\ themes\ VIDES).
    # Ne touche jamais un element preexistant. Racine absente avant : tout ou rien.
    $bd = [string]$Snap.BdRoot
    if ((-not $bd) -or ((Split-Path -Leaf $bd) -ne 'BetterDiscord') -or ((Get-NormPath (Split-Path -Parent $bd)) -ine (Get-NormPath ([string]$Snap.AppData)))) {
        [void]$Warnings.Add('Dossier BetterDiscord inattendu, rien touche : ' + $bd)
        return
    }
    if (-not (Test-Path -LiteralPath $bd -PathType Container)) { return }
    $now = Get-TreeInventory $bd
    $ownFiles = New-Object System.Collections.ArrayList
    $ownDirs = New-Object System.Collections.ArrayList
    $foreign = New-Object System.Collections.ArrayList
    foreach ($k in @($now.Keys)) {
        if ($Snap.BdInv.ContainsKey($k)) { continue }
        $e = $now[$k]
        if ($e.Reparse) { [void]$foreign.Add($e.Rel + ' (lien)'); continue }
        if ($e.Dir) {
            if (Test-BdOwnDir $e.Rel) { [void]$ownDirs.Add($e) } else { [void]$foreign.Add($e.Rel) }
        } else {
            if (Test-BdOwnFile $e.Rel) { [void]$ownFiles.Add($e) } else { [void]$foreign.Add($e.Rel) }
        }
    }
    $rootNew = -not [bool]$Snap.BdRootExists
    if ($rootNew -and ($foreign.Count -gt 0)) {
        [void]$Warnings.Add('Le dossier ' + $bd + ' n''existait pas avant, mais il contient des elements que cette tentative n''a pas crees (' + ((@($foreign.ToArray()) | Select-Object -First 5) -join ', ') + ') : je le laisse en place, sans rien supprimer dedans.')
        return
    }
    foreach ($f in @($ownFiles.ToArray())) {
        $p = Join-Path $bd $f.Rel
        try {
            if (-not (Test-PathInside $p $bd)) { throw 'chemin hors de BetterDiscord' }
            Remove-Item -LiteralPath $p -Force -ErrorAction Stop
            [void]$Actions.Add('Fichier cree par la tentative supprime : ' + $p)
        } catch { [void]$Warnings.Add('Impossible de supprimer ' + $p + ' : ' + $_.Exception.Message) }
    }
    foreach ($dd in @($ownDirs.ToArray() | Sort-Object -Property @{ Expression = { $_.Rel.Length }; Descending = $true })) {
        $p = Join-Path $bd $dd.Rel
        try {
            if (-not (Test-PathInside $p $bd)) { throw 'chemin hors de BetterDiscord' }
            if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
            if (@(Get-ChildItem -LiteralPath $p -Force -ErrorAction Stop).Count -eq 0) {
                Remove-Item -LiteralPath $p -Force -ErrorAction Stop
                [void]$Actions.Add('Dossier vide cree par la tentative supprime : ' + $p)
            } else {
                [void]$Warnings.Add('Dossier cree par la tentative mais non vide, laisse en place : ' + $p)
            }
        } catch { [void]$Warnings.Add('Impossible de supprimer ' + $p + ' : ' + $_.Exception.Message) }
    }
    foreach ($x in @($foreign.ToArray() | Select-Object -First 5)) {
        [void]$Warnings.Add('Element apparu pendant la tentative mais non reconnu, laisse en place : ' + (Join-Path $bd $x))
    }
    if ($rootNew -and (Test-Path -LiteralPath $bd -PathType Container)) {
        try {
            if (@(Get-ChildItem -LiteralPath $bd -Force -ErrorAction Stop).Count -eq 0) {
                Remove-Item -LiteralPath $bd -Force -ErrorAction Stop
                [void]$Actions.Add('Dossier BetterDiscord (absent avant la tentative) supprime : ' + $bd)
            } else {
                [void]$Warnings.Add('Le dossier ' + $bd + ' n''est pas vide : laisse en place.')
            }
        } catch { [void]$Warnings.Add('Impossible de supprimer ' + $bd + ' : ' + $_.Exception.Message) }
    }
}

function Invoke-InstallRollback($Snap) {
    # Remet Discord / BetterDiscord dans l'etat du snapshot. NE LEVE JAMAIS d'exception.
    # Ne supprime que : resources\app s'il n'existait pas avant, et les elements de l'arbre BetterDiscord
    # decrits dans Restore-BetterDiscordTree. Ne supprime JAMAIS app.asar ni betterdiscord.app.asar
    # (au plus : renomme betterdiscord.app.asar en app.asar, sans ecraser, apres controle taille+SHA256).
    $r = [pscustomobject]@{
        Actions  = (New-Object System.Collections.ArrayList)
        Warnings = (New-Object System.Collections.ArrayList)
        Diffs    = @()
        Ok       = $false
    }
    # a) resources\app
    try {
        $res = [string]$Snap.Resources
        if (-not $res) { throw 'dossier resources inconnu' }
        $appPath = Join-Path $res 'app'
        $st = Remove-PartialInjection $res ([bool]$Snap.AppDirExists)
        if ($st -eq 'removed') { [void]$r.Actions.Add('Dossier cree par la tentative supprime : ' + $appPath) }
        elseif ($st -eq 'kept') { [void]$r.Actions.Add('Ce dossier existait deja avant la tentative, je n''y ai pas touche : ' + $appPath) }
        elseif ($st -eq 'failed') { [void]$r.Warnings.Add('Impossible de supprimer ' + $appPath + '. Si Discord ne demarre plus, supprime ce dossier a la main.') }
    } catch { [void]$r.Warnings.Add('Etape resources\app interrompue : ' + $_.Exception.Message) }
    # b) app.asar renomme par bdcli : on le remet (rename, jamais de suppression)
    try {
        $res = [string]$Snap.Resources
        $appAsar = Join-Path $res 'app.asar'
        $bdAsar = Join-Path $res 'betterdiscord.app.asar'
        $nowApp = [bool](Test-Path -LiteralPath $appAsar -PathType Leaf)
        $nowBd = [bool](Test-Path -LiteralPath $bdAsar -PathType Leaf)
        if ($Snap.AppAsar.Exists -and (-not $nowApp)) {
            $done = $false
            if ($nowBd -and (-not $Snap.BdAsar.Exists)) {
                $c = Get-FileSnap $bdAsar
                if (($c.Size -eq $Snap.AppAsar.Size) -and ($c.Sha256 -eq $Snap.AppAsar.Sha256)) {
                    Move-Item -LiteralPath $bdAsar -Destination $appAsar -ErrorAction Stop
                    [void]$r.Actions.Add('app.asar remis en place (betterdiscord.app.asar, identique au SHA256 memorise, renomme en app.asar).')
                    $done = $true
                }
            }
            if (-not $done) {
                [void]$r.Warnings.Add('Etat inconnu : app.asar est absent et rien ne permet de le remettre sans risque (betterdiscord.app.asar absent, deja present avant, ou different de l''ancien app.asar). Aucune action sur les .asar.')
            }
        }
    } catch { [void]$r.Warnings.Add('Etape app.asar interrompue : ' + $_.Exception.Message) }
    # c) arbre BetterDiscord
    try { Restore-BetterDiscordTree $Snap $r.Actions $r.Warnings } catch { [void]$r.Warnings.Add('Etape BetterDiscord interrompue : ' + $_.Exception.Message) }
    # d) verification contre le snapshot
    try {
        $r.Diffs = @(Compare-InstallSnapshot $Snap)
    } catch {
        $r.Diffs = @(New-Diff ('Verification impossible : ' + $_.Exception.Message) 'Controle a la main : app.asar present, dossier resources\app absent (s''il n''existait pas), dossier BetterDiscord comme avant.')
    }
    $r.Ok = (@($r.Diffs).Count -eq 0)
    return $r
}

function Write-RollbackReport($Rb) {
    foreach ($a in @($Rb.Actions)) { Say ('  - ' + $a) }
    foreach ($w in @($Rb.Warnings)) { Say ('  ATTENTION : ' + $w) }
    if ($Rb.Ok) {
        Say 'Verification de l''etat restaure : OK (Discord est dans l''etat d''avant la tentative).'
    } else {
        Say 'Verification de l''etat restaure : ECART avec l''etat d''avant la tentative. Reparation manuelle :'
        foreach ($d in @($Rb.Diffs)) {
            Say ('  - ' + $d.Msg)
            Say ('    -> ' + $d.Repair)
        }
    }
}

# ---------- Fonctions ----------

function Get-DiscordResources([string]$LocalAppData) {
    # Version numerique la plus haute de app-X.Y.Z ayant app.asar ou betterdiscord.app.asar.
    $root = Join-Path $LocalAppData 'Discord'
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return $null }
    $cands = @()
    foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -Filter 'app-*')) {
        if ($d.Name -notmatch '^app-(\d+(\.\d+){1,3})$') { continue }
        $ver = $null
        try { $ver = [version]$Matches[1] } catch { continue }
        $res = Join-Path $d.FullName 'resources'
        if ((Test-Path -LiteralPath (Join-Path $res 'app.asar') -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path $res 'betterdiscord.app.asar') -PathType Leaf)) {
            $cands += [pscustomobject]@{ Version = $ver; Resources = $res }
        }
    }
    if ($cands.Count -eq 0) { return $null }
    return ($cands | Sort-Object -Property Version -Descending | Select-Object -First 1).Resources
}

function Get-BdFiles([string]$Resources, [string]$AppData) {
    return @(
        (Join-Path $Resources 'app\index.js'),
        (Join-Path $Resources 'betterdiscord.app.asar'),
        (Join-Path $AppData 'BetterDiscord\data\betterdiscord.asar')
    )
}

function Test-BdInstalled([string]$Resources, [string]$AppData) {
    $files = Get-BdFiles $Resources $AppData
    foreach ($f in $files) {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $false }
    }
    if ((Get-Item -LiteralPath $files[2]).Length -le 0) { return $false }
    return $true
}

function Test-DirWritable([string]$Dir) {
    $probe = Join-Path $Dir ('.wizz-write-test-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        return $false
    }
}

function Test-Network {
    if ($env:WIZZ_NO_NETWORK -eq '1') { throw 'Reseau interdit (WIZZ_NO_NETWORK=1, mode test).' }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com' -Method Head -TimeoutSec 8 | Out-Null
        return $true
    } catch {
        # Une reponse HTTP (meme une erreur) prouve que le reseau fonctionne.
        if ($_.Exception.Response) { return $true }
        return $false
    }
}

function Test-FileSha256([string]$Path, [string]$Expected) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    return ($actual -ieq $Expected)
}

function Get-BdcliArch {
    $a = $env:PROCESSOR_ARCHITEW6432
    if (-not $a) { $a = $env:PROCESSOR_ARCHITECTURE }
    switch -Regex ($a) {
        '^ARM64$' { return 'arm64' }
        '^AMD64$' { return 'amd64' }
        default { return $null }
    }
}

function Get-Bdcli([string]$WorkDir) {
    # Telecharge, verifie le SHA256 AVANT extraction, extrait, renvoie le chemin de bdcli.exe.
    if ($env:WIZZ_NO_NETWORK -eq '1') { throw 'Telechargement interdit (WIZZ_NO_NETWORK=1, mode test).' }
    $arch = Get-BdcliArch
    if (-not $arch) { throw ('Architecture Windows non supportee par bdcli (' + $env:PROCESSOR_ARCHITECTURE + '). Installe BetterDiscord a la main : https://betterdiscord.app') }
    $asset = $BdcliAssets[$arch]
    $zip = Join-Path $WorkDir $asset.File
    $url = $BdcliBase + $asset.File
    Say ('Telechargement de bdcli ' + $BdcliVersion + ' (' + $arch + ') depuis GitHub...')
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $oldPref = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip -TimeoutSec 120
    } finally {
        $ProgressPreference = $oldPref
    }
    if (-not (Test-FileSha256 $zip $asset.Sha256)) {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        throw 'Verification SHA256 de bdcli ECHOUEE : le fichier telecharge est corrompu ou modifie. Abandon, rien n''a ete installe.'
    }
    Say 'Verification SHA256 : OK.'
    $ex = Join-Path $WorkDir 'bdcli-extract'
    Expand-Archive -LiteralPath $zip -DestinationPath $ex -Force
    $exe = Get-ChildItem -LiteralPath $ex -Recurse -Filter 'bdcli.exe' -File | Select-Object -First 1
    if (-not $exe) { throw 'bdcli.exe est introuvable dans l''archive telechargee.' }
    return $exe.FullName
}

function Test-DiscordRunning([string]$LocalAppData) {
    if ($env:WIZZ_NO_PROCESS -eq '1') { return $false }
    return (@(Get-DiscordProcesses $LocalAppData).Count -gt 0)
}

function Stop-DiscordAndWait([string]$LocalAppData) {
    if ($env:WIZZ_NO_PROCESS -eq '1') { return }
    Get-DiscordProcesses $LocalAppData | Stop-Process -Force -ErrorAction SilentlyContinue
    $deadline = (Get-Date).AddSeconds(15)
    while ((@(Get-DiscordProcesses $LocalAppData).Count -gt 0) -and ((Get-Date) -lt $deadline)) {
        Start-Sleep -Milliseconds 300
    }
    if (@(Get-DiscordProcesses $LocalAppData).Count -gt 0) {
        throw 'Discord ne s''est pas ferme en 15 s. Ferme-le depuis la zone de notification (clic droit sur l''icone > Quitter) puis relance ce script.'
    }
}

function Start-DiscordAgain([string]$LocalAppData) {
    if ($env:WIZZ_NO_PROCESS -eq '1') { return }
    # Le Say est DANS le try : si la fenetre est tuee, le tube de sortie est ferme et Write-Host leve une
    # exception ; Discord doit etre relance malgre tout.
    try {
        Say 'Relance de Discord...'
        $upd = Join-Path $LocalAppData 'Discord\Update.exe'
        if (Test-Path -LiteralPath $upd -PathType Leaf) {
            Start-Process -FilePath $upd -ArgumentList '--processStart', 'Discord.exe'
            return
        }
        $res = Get-DiscordResources $LocalAppData
        if ($res) {
            $exe = Join-Path (Split-Path -Parent $res) 'Discord.exe'
            if (Test-Path -LiteralPath $exe -PathType Leaf) { Start-Process -FilePath $exe; return }
        }
        throw 'Aucun executable Discord trouve.'
    } catch {
        try { Say 'ATTENTION : Discord n''a pas pu etre relance automatiquement. Lance-le a la main.' } catch { }
    }
}

function Invoke-Bdcli([string]$Exe, [string]$WorkDir, [string]$LogFile, [int]$TimeoutMs = 180000) {
    # Capture stdout+stderr dans un journal ET les affiche. Renvoie le code de sortie.
    # Delai maximum (3 min par defaut) : au-dela, l'arbre de processus est tue et on leve une erreur.
    $o = Join-Path $WorkDir 'bdcli.out.txt'
    $e = Join-Path $WorkDir 'bdcli.err.txt'
    $in = Join-Path $WorkDir 'bdcli.in.txt'
    [IO.File]::WriteAllText($in, '')
    $p = Start-Process -FilePath $Exe -ArgumentList @('install', '--channel', 'stable') -NoNewWindow -PassThru `
        -RedirectStandardInput $in -RedirectStandardOutput $o -RedirectStandardError $e
    $null = $p.Handle   # PS 5.1 : sans ca, ExitCode peut etre vide apres WaitForExit
    if (-not $p.WaitForExit($TimeoutMs)) {
        try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch { }
        try { $p.Kill() } catch { }
        throw ('bdcli ne s''est pas termine dans le delai de ' + [int]($TimeoutMs / 1000) + ' s : il a ete arrete. Ferme Discord (zone de notification > Quitter) puis relance ce script.')
    }
    $text = ''
    foreach ($f in @($o, $e)) {
        if (Test-Path -LiteralPath $f) {
            $c = [IO.File]::ReadAllText($f)
            if ($c.Length -gt 0) { $text += $c; if (-not $c.EndsWith("`n")) { $text += "`r`n" } }
        }
    }
    [IO.File]::WriteAllText($LogFile, $text)
    if ($text.Length -gt 0) { Write-Host $text }
    return $p.ExitCode
}

function Copy-WizzPlugin([string]$Src, [string]$PluginsDir) {
    if (-not (Test-Path -LiteralPath $PluginsDir -PathType Container)) {
        New-Item -ItemType Directory -Path $PluginsDir -Force | Out-Null
    }
    $dst = Join-Path $PluginsDir 'Wizz.plugin.js'
    Copy-Item -LiteralPath $Src -Destination $dst -Force
    $s = Get-Item -LiteralPath $Src
    $d = Get-Item -LiteralPath $dst
    if ($s.Length -ne $d.Length) { throw 'La copie du plugin est incomplete (tailles differentes).' }
    $hs = (Get-FileHash -LiteralPath $Src -Algorithm SHA256).Hash
    $hd = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($hs -ne $hd) { throw 'La copie du plugin est corrompue (SHA256 different).' }
    return $dst
}

function Merge-PluginState([string]$File, [string]$Name) {
    # Pre-active le plugin dans data\stable\plugins.json (BetterDiscord lit ce fichier
    # au demarrage : state[nom du plugin] = true). Fusion NON destructive.
    # Renvoie : 'added' | 'already' | 'unreadable'. N'ecrit rien si le JSON est illisible,
    # et ne leve jamais d'exception (un echec ici ne doit pas faire echouer l'installation).
    $obj = $null
    $script:MergeError = $null
    $tmp = $File + '.wizz-tmp'
    try {
        if (Test-Path -LiteralPath $File -PathType Leaf) {
            $raw = [IO.File]::ReadAllText($File)
            if ($raw.Length -gt 0 -and [int]$raw[0] -eq 0xFEFF) { $raw = $raw.Substring(1) }
            $t = $raw.Trim()
            if ($t.Length -eq 0) {
                $obj = New-Object PSObject
            } else {
                if (-not $t.StartsWith('{')) { return 'unreadable' }
                $obj = $t | ConvertFrom-Json
                if ($null -eq $obj -or -not ($obj -is [System.Management.Automation.PSCustomObject])) { return 'unreadable' }
            }
        } else {
            $obj = New-Object PSObject
        }
    } catch {
        $script:MergeError = $_.Exception.Message
        return 'unreadable'
    }
    # -contains : insensible a la casse ("wizz" == "Wizz"), comme les cles d'un objet PowerShell.
    if (@($obj.PSObject.Properties.Name) -contains $Name) { return 'already' }
    try {
        try { $obj | Add-Member -NotePropertyName $Name -NotePropertyValue $true -ErrorAction Stop } catch { return 'already' }
        $json = $obj | ConvertTo-Json -Depth 10
        $dir = Split-Path -Parent $File
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        $chk = [IO.File]::ReadAllText($tmp) | ConvertFrom-Json
        if (-not ($chk.PSObject.Properties[$Name].Value -eq $true)) { throw 'verif' }
        if (Test-Path -LiteralPath $File -PathType Leaf) {
            # Remplacement atomique. Le 3e argument DOIT etre [NullString]::Value : en PS 5.1,
            # $null est converti en '' pour un parametre string, d'ou ArgumentException
            # ("Le chemin d'acces n'a pas une forme conforme").
            [IO.File]::Replace($tmp, $File, [NullString]::Value)
        } else {
            Move-Item -LiteralPath $tmp -Destination $File -Force
        }
        return 'added'
    } catch {
        $script:MergeError = $_.Exception.Message
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        return 'unreadable'
    }
}

# ---------- Programme principal ----------

function Invoke-Main {
    $script:DiscordWasRunning = $false
    # Garde-fou du mode test, AVANT toute lecture de dossier ou tout processus.
    $guard = Get-EnvGuardErrorFromEnv
    if ($guard) { throw $guard }
    if (($env:WIZZ_ALLOW_ADMIN -ne '1') -and (Test-IsAdmin)) {
        Say 'ERREUR : ce script est lance en administrateur.'
        Say 'BetterDiscord serait installe dans le mauvais profil Windows. Ferme cette fenetre'
        Say 'et relance install-windows.bat par un simple double-clic (sans "Executer en tant qu''administrateur").'
        return 1
    }
    # Exclusion mutuelle : une seule installation / desinstallation a la fois.
    $lk = Enter-WizzLock
    if ($lk.Error) {
        Say ('ERREUR : impossible de verifier qu''aucune installation ou desinstallation n''est deja en cours (' + (([string]$lk.Error) -replace '\s+', ' ') + '). Rien n''a ete modifie.')
        return 1
    }
    if ($lk.Busy) {
        Say 'ERREUR : Une installation ou desinstallation est deja en cours (une autre fenetre ou un autre script Wizz).'
        Say 'Attends qu''elle se termine (ou ferme-la), puis relance. Rien n''a ete modifie.'
        return 1
    }
    try {
        return (Invoke-MainCore)
    } finally {
        Exit-WizzLock $lk
    }
}

function Invoke-MainCore {
    $localAppData = if ($env:WIZZ_LOCALAPPDATA) { $env:WIZZ_LOCALAPPDATA } else { $env:LOCALAPPDATA }
    $appData = if ($env:WIZZ_APPDATA) { $env:WIZZ_APPDATA } else { $env:APPDATA }
    $src = Join-Path $PSScriptRoot 'Wizz.plugin.js'

    Say ''
    Say '=== Installation de Wizz ==='
    Say ''

    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
        Say 'ERREUR : Wizz.plugin.js est introuvable a cote du script.'
        Say 'Dezippe TOUT le contenu de l''archive dans un dossier, puis relance.'
        return 1
    }

    # 1) Discord
    $res = Get-DiscordResources $localAppData
    if (-not $res) {
        Say 'ERREUR : Discord est introuvable.'
        Say 'Installe Discord depuis discord.com, lance-le une fois, puis relance ce script.'
        Say '(La version du Microsoft Store n''est pas supportee.)'
        return 1
    }
    Say ('Discord trouve : ' + $res)

    # 2) BetterDiscord deja installe ?
    $bdOk = Test-BdInstalled $res $appData
    $logFile = $null
    $bdcliCode = $null

    if ($bdOk) {
        Say 'BetterDiscord est deja installe pour cette version de Discord : rien a telecharger.'
    } else {
        Say 'BetterDiscord n''est pas installe (ou pas pour cette version de Discord).'

        # 3) Test d'ecriture, AVANT de fermer Discord
        if (-not (Test-DirWritable $res)) {
            Say 'ERREUR : impossible d''ecrire dans le dossier de Discord :'
            Say ('  ' + $res)
            Say 'Causes possibles : droits insuffisants, antivirus qui bloque, Discord installe'
            Say 'pour tous les utilisateurs ou via le Microsoft Store (non supporte).'
            Say 'Discord n''a pas ete ferme ni modifie.'
            return 1
        }

        # 4) Reseau
        if ($env:WIZZ_SKIP_NETCHECK -ne '1') {
            if (-not (Test-Network)) {
                Say 'ERREUR : pas d''acces a Internet (github.com injoignable).'
                Say 'Connecte-toi puis relance. Discord n''a pas ete ferme ni modifie.'
                return 1
            }
        }

        # 5) bdcli
        $script:TempDir = Join-Path ([IO.Path]::GetTempPath()) ('wizz-install-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:TempDir -Force | Out-Null
        if ($env:WIZZ_BDCLI_PATH) {
            $bdcli = $env:WIZZ_BDCLI_PATH
            if (-not (Test-Path -LiteralPath $bdcli -PathType Leaf)) { throw ('WIZZ_BDCLI_PATH introuvable : ' + $bdcli) }
        } else {
            $bdcli = Get-Bdcli $script:TempDir
        }
        $logFile = Join-Path ([IO.Path]::GetTempPath()) ('wizz-bdcli-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log')
    }

    $pluginDst = $null
    $preActivated = $false
    $snap = $null
    try {
        if (-not $bdOk) {
            # 6) SNAPSHOT de l'etat actuel (lecture seule), AVANT toute fermeture de Discord et tout appel a bdcli.
            $snapErr = ''
            try { $snap = Get-InstallSnapshot $res $appData $localAppData } catch { $snap = $null; $snapErr = $_.Exception.Message }
            if (-not $snap) {
                Say ''
                Say ('ERREUR : impossible de memoriser l''etat actuel de Discord (' + $snapErr + ').')
                Say 'Par prudence l''installation n''a pas commence : Discord n''a pas ete ferme ni modifie.'
                return 1
            }
            $discordRunningBefore = [bool]$snap.DiscordRunning

            # PHASE D'INSTALLATION : fermeture de Discord, bdcli, verification sur disque.
            # Tout echec ici declenche la remise en etat (rollback), puis Discord est relance dans le finally.
            $phaseFailed = $false
            $phaseErr = $null
            $bdcliErr = $null
            try {
                if ($discordRunningBefore) {
                    $script:DiscordWasRunning = $true
                    Say 'Fermeture de Discord...'
                    Stop-DiscordAndWait $localAppData
                }
                if ($discordRunningBefore) {
                    Say 'Ne ferme pas cette fenetre, Discord sera relance a la fin de l''installation.'
                } else {
                    Say 'Ne ferme pas cette fenetre pendant l''installation.'
                }
                Say 'Installation de BetterDiscord (bdcli install --channel stable, 3 minutes maximum)...'
                try { $bdcliCode = Invoke-Bdcli $bdcli $script:TempDir $logFile } catch { $bdcliErr = $_.Exception.Message }

                # 7) Verification sur disque
                $res2 = Get-DiscordResources $localAppData
                if (-not $res2) { $res2 = $res }
                if ($bdcliErr -or -not (Test-BdInstalled $res2 $appData)) { $phaseFailed = $true }
            } catch {
                $phaseErr = $_.Exception.Message
                $phaseFailed = $true
            }

            if ($phaseFailed) {
                Say ''
                if ($phaseErr) {
                    Say ('ERREUR : ' + $phaseErr)
                } elseif ($bdcliErr) {
                    Say ('ERREUR : ' + $bdcliErr)
                } else {
                    Say 'ERREUR : BetterDiscord n''a pas pu etre installe (fichiers absents apres bdcli).'
                    Say ('Code de sortie de bdcli : ' + $bdcliCode)
                }
                if ($logFile -and (Test-Path -LiteralPath $logFile)) { Say ('Journal : ' + $logFile) }
                $txt = ''
                if ($logFile -and (Test-Path -LiteralPath $logFile)) { $txt = [IO.File]::ReadAllText($logFile) }
                if ($txt -match 'did not exit') { Say 'Conseil : Discord ne s''est pas ferme a temps. Ferme-le depuis la zone de notification (clic droit > Quitter), puis relance.' }
                if ($txt -match '(?i)timeout|no such host|dial tcp|connect|network|download') { Say 'Conseil : probleme reseau probable. Reessaie en etant connecte.' }
                # REMISE EN ETAT, AVANT la relance de Discord (le finally ci-dessous).
                Say ''
                Say 'Installation echouee: remise de Discord dans son etat initial...'
                $rb = $null
                try { $rb = Invoke-InstallRollback $snap } catch {
                    $rb = [pscustomobject]@{ Actions = @(); Warnings = @('Remise en etat interrompue : ' + $_.Exception.Message); Diffs = @((New-Diff 'Remise en etat interrompue.' 'Controle a la main : app.asar present, dossier resources\app absent (s''il n''existait pas), dossier BetterDiscord comme avant.')); Ok = $false }
                }
                Write-RollbackReport $rb
                Say 'Si Discord ne s''est pas relance, lance-le a la main.'
                return 1
            }
            if ($bdcliCode -ne 0) {
                Say ''
                Say ('AVERTISSEMENT : bdcli a renvoye le code ' + $bdcliCode + ' mais BetterDiscord est bien en place (verifie sur disque).')
                Say ('Journal : ' + $logFile)
            } else {
                Say 'BetterDiscord installe (verifie sur disque).'
            }
            $res = $res2
        }

        # Ici l'installation est reussie (ou deja en place) : plus aucun rollback possible.
        # 8) Plugin
        $pluginsDir = Join-Path $appData 'BetterDiscord\plugins'
        $pluginDst = Copy-WizzPlugin $src $pluginsDir
        Say ('Plugin copie et verifie (taille + SHA256) : ' + $pluginDst)

        # Pre-activation : seulement si Discord est ferme (sinon BetterDiscord, deja charge,
        # reecrirait plugins.json depuis sa memoire et ignorerait notre ajout).
        if (-not (Test-DiscordRunning $localAppData)) {
            $stateFile = Join-Path $appData 'BetterDiscord\data\stable\plugins.json'
            $r = 'unreadable'
            $script:MergeError = $null
            try { $r = Merge-PluginState $stateFile 'Wizz' } catch { $r = 'unreadable'; $script:MergeError = $_.Exception.Message }
            if ($r -eq 'added') { $preActivated = $true; Say 'Wizz ajoute a plugins.json (active au prochain demarrage de Discord).' }
            elseif ($r -eq 'already') { Say 'Wizz figure deja dans plugins.json : etat inchange.' }
            else {
                Say 'plugins.json illisible : pre-activation ignoree (fichier non modifie).'
                if ($script:MergeError) { Say ('  Cause : ' + (([string]$script:MergeError) -replace '\s+', ' ')) }
            }
        }
    } finally {
        if ($script:DiscordWasRunning) { Start-DiscordAgain $localAppData }
    }

    Say ''
    Say '=== Termine ==='
    if ($preActivated) {
        Say 'Wizz devrait etre actif des que Discord a demarre. Verifie dans Discord :'
        Say '  Parametres > Plugins > Wizz (active-le s''il est coupe).'
    } else {
        Say 'Dans Discord: Parametres > Plugins > active Wizz'
    }
    Say 'Si le plugin n''apparait pas, recharge Discord avec Ctrl+R.'
    if ($logFile -and $bdcliCode -eq 0 -and (Test-Path -LiteralPath $logFile)) { Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue }
    return 0
}

if ($env:WIZZ_LIB_ONLY -eq '1') { return }

$code = 1
try {
    $code = Invoke-Main
} catch {
    Say ''
    Say ('ERREUR : ' + $_.Exception.Message)
    $code = 1
} finally {
    if ($script:TempDir -and (Test-Path -LiteralPath $script:TempDir)) {
        Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
exit $code
