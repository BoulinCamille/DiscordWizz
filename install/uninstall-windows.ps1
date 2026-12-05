# Wizz - desinstalleur Windows "tout retirer d'un coup" (PowerShell 5.1 compatible, ASCII pur).
#
# Lance par desinstaller-windows.bat (ou par la fenetre wizz-installer-gui.ps1). Retire :
#   - BetterDiscord de Discord : pour CHAQUE dossier app-* "injecte", supprime resources\app puis
#     renomme betterdiscord.app.asar en app.asar (jamais de suppression d'un .asar) ;
#   - le plugin Wizz (plugins\Wizz.plugin.js, et son fichier de reglages Wizz.config.json s'il existe) ;
#   - la cle "Wizz" de data\stable\plugins.json (les autres cles sont preservees) ;
#   - UNIQUEMENT data\betterdiscord.asar (le moteur de BetterDiscord), et les dossiers plugins\ et themes\
#     s'ils sont vides, SEULEMENT s'il ne reste plus aucun autre plugin / theme, si aucun Discord n'est reste
#     non restaure ET si aucune autre installation de BetterDiscord n'est detectee (voir ci-dessous).
# Il ne supprime JAMAIS les reglages de l'utilisateur (data\stable\*.json) : ils sont conserves et le script
# dit ou. Il n'utilise PAS bdcli et n'accede PAS au reseau.
#
# AUTRES INSTALLATIONS (lecture seule, avant tout nettoyage de donnees BetterDiscord) : pour chaque app-* de
# Discord, DiscordCanary, DiscordPTB et DiscordDevelopment, le script cherche "betterdiscord" (sans tenir compte
# de la casse) dans resources\app\index.js et dans modules\discord_desktop_core-*\discord_desktop_core\index.js
# (installateur officiel de BetterDiscord), et liste les sous-dossiers de data\ autres que "stable" (autres
# canaux). Si l'un d'eux est trouve : betterdiscord.asar et le dossier BetterDiscord sont CONSERVES et le
# resultat est "partiel" (code 2).
#
# Parametres :
#   -PlanOnly  affiche le plan (lecture seule, aucun effet de bord, aucun processus touche) puis des lignes
#              "PLAN-xxx=valeur" lisibles par la fenetre, et sort (code 0).
#   -Yes       saute la confirmation en console (la fenetre le passe : elle a deja demande confirmation et
#              ferme l'entree standard de son enfant). Sans -Yes, le script demande de taper OUI.
#              WIZZ_NO_PAUSE n'implique PAS la confirmation.
#
# EXCLUSION MUTUELLE : un mutex nomme "Local\Wizz-Installer" est pris (sauf avec -PlanOnly) ; s'il est deja
# pris par une autre installation / desinstallation : message, code 1, rien n'est modifie.
#
# Variables d'environnement de TEST (sans effet par defaut) :
#   WIZZ_LOCALAPPDATA  remplace %LOCALAPPDATA% (dossier Discord)
#   WIZZ_APPDATA       remplace %APPDATA% (dossier BetterDiscord)
#   WIZZ_NO_PROCESS=1  ne touche a aucun processus Discord (ni arret ni relance)
#   WIZZ_NO_PAUSE=1    (lu par le .bat) pas de pause finale
#   WIZZ_LIB_ONLY=1    charge uniquement les fonctions, sans rien executer
#   WIZZ_ALLOW_ADMIN=1 saute le refus d'execution en administrateur (tests)
# GARDE-FOU (liste blanche) : WIZZ_LOCALAPPDATA et WIZZ_APPDATA doivent etre definies ENSEMBLE ;
# elles ne doivent jamais designer le vrai %LOCALAPPDATA% / %APPDATA% ; et CHACUN de ces deux dossiers
# doit contenir un fichier marqueur ".wizz-fake-root" (cree uniquement par le harnais de test).
# Sinon : arret immediat (code 1), rien n'est touche. Sans aucune variable WIZZ_* : chemins reels.
#
# Code de sortie : 0 = succes (ou rien a faire, meme avec avertissements non critiques),
#   1 = echec, annulation ou refus (Discord est quand meme relance s'il tournait ; la reparation manuelle
#       exacte est affichee),
#   2 = desinstallation PARTIELLE : rien d'irreparable, mais BetterDiscord peut rester actif quelque part ;
#       la liste de ce qui reste a faire a la main est affichee.

param([switch]$PlanOnly, [switch]$Yes)

$ErrorActionPreference = 'Stop'

$script:DiscordWasRunning = $false
$script:MergeError = $null
# Fichiers de Wizz dans plugins\ : le plugin, et le fichier de reglages que BetterDiscord ecrit a cote
# (nom Wizz.config.json : HYPOTHESE non verifiee sur un vrai BetterDiscord ; supprime seulement s'il existe).
$script:WizzOwnFiles = @('Wizz.plugin.js', 'Wizz.config.json')
$script:StateKeyName = 'Wizz'
$script:LockName = 'Local\Wizz-Installer'

function Say([string]$m) { Write-Host $m }

# ---------- Exclusion mutuelle ----------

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

# ---------- Gardes (copie adaptee de install-windows.ps1) ----------

function Get-NormPath([string]$p) {
    try { return [IO.Path]::GetFullPath($p).TrimEnd('\', '/') } catch { return $p.TrimEnd('\', '/') }
}

function Test-FakeRootMarker([string]$Dir) {
    if (-not $Dir) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Dir '.wizz-fake-root') -PathType Leaf)
}

function Get-EnvGuardError([string]$Local, [string]$App, [string]$RealLocal, [string]$RealApp) {
    # Garde-fou du mode test (LISTE BLANCHE). Renvoie un message d'erreur, ou $null si tout va bien.
    # (Meme comportement que celui de l'installateur, sans la notion de bdcli : ici il n'y en a pas.)
    $hasL = [bool]$Local; $hasA = [bool]$App
    if (-not ($hasL -or $hasA)) { return $null }
    if ($hasL -ne $hasA) {
        return 'Mode test incoherent : WIZZ_LOCALAPPDATA et WIZZ_APPDATA doivent etre definis ENSEMBLE. Abandon, rien n''a ete touche.'
    }
    if ($RealLocal -and ((Get-NormPath $Local) -ieq (Get-NormPath $RealLocal))) {
        return 'Mode test refuse : WIZZ_LOCALAPPDATA designe le VRAI %LOCALAPPDATA% (donc le vrai Discord). Abandon, rien n''a ete touche.'
    }
    if ($RealApp -and ((Get-NormPath $App) -ieq (Get-NormPath $RealApp))) {
        return 'Mode test refuse : WIZZ_APPDATA designe le VRAI %APPDATA% (donc le vrai BetterDiscord). Abandon, rien n''a ete touche.'
    }
    if (-not (Test-FakeRootMarker $Local)) {
        return 'Mode test refuse : WIZZ_LOCALAPPDATA ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptes). Abandon, rien n''a ete touche.'
    }
    if (-not (Test-FakeRootMarker $App)) {
        return 'Mode test refuse : WIZZ_APPDATA ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptes). Abandon, rien n''a ete touche.'
    }
    return $null
}

function Get-EnvGuardErrorFromEnv {
    # Les "vrais" dossiers viennent de l'OS (pas des variables d'environnement, falsifiables).
    $rl = ''; $ra = ''
    try { $rl = [Environment]::GetFolderPath('LocalApplicationData') } catch { }
    try { $ra = [Environment]::GetFolderPath('ApplicationData') } catch { }
    return (Get-EnvGuardError $env:WIZZ_LOCALAPPDATA $env:WIZZ_APPDATA $rl $ra)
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
        throw 'Discord ne s''est pas ferme en 15 s. Ferme-le depuis la zone de notification (clic droit sur l''icone > Quitter) puis relance ce programme. Rien n''a ete modifie.'
    }
}

# ---------- Utilitaires ----------

function Test-PathInside([string]$Path, [string]$Dir) {
    return ((Get-NormPath $Path).StartsWith(((Get-NormPath $Dir) + '\'), [StringComparison]::OrdinalIgnoreCase))
}

function New-Diff([string]$Msg, [string]$Repair) {
    return [pscustomobject]@{ Msg = $Msg; Repair = $Repair }
}

function Test-IsReparse([string]$Path) {
    # Vrai si l'element existe et est un point d'analyse (jonction / lien symbolique).
    $it = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $it) { return $false }
    return (($it.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Get-FirstReparse([string]$File, [string]$BdRoot) {
    # Premier element "lien / jonction" parmi le fichier et ses dossiers (racine BetterDiscord, data,
    # data\stable si $BdRoot est fourni ; sinon le dossier parent du fichier). '' si aucun.
    $cands = New-Object System.Collections.ArrayList
    if ($BdRoot) {
        foreach ($p in @($BdRoot, (Join-Path $BdRoot 'data'), (Join-Path $BdRoot 'data\stable'))) { [void]$cands.Add($p) }
    } else {
        [void]$cands.Add((Split-Path -Parent $File))
    }
    [void]$cands.Add($File)
    foreach ($p in @($cands.ToArray())) { if (Test-IsReparse $p) { return [string]$p } }
    return ''
}

function Get-TreeInventory([string]$Root) {
    # Inventaire d'un arbre : cle = chemin relatif en minuscules ; valeur = @{ Rel; Dir; Size; Reparse }.
    # Ne descend JAMAIS dans un point d'analyse (jonction / lien). Leve une exception si illisible.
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
                $inv[$rel.ToLowerInvariant()] = @{ Rel = $rel; Dir = $true; Size = [long]-1; Reparse = $reparse }
                if (-not $reparse) { $stack.Push($it.FullName) }
            } else {
                $inv[$rel.ToLowerInvariant()] = @{ Rel = $rel; Dir = $false; Size = [long]$it.Length; Reparse = $reparse }
            }
        }
    }
    return $inv
}

function Test-InjectionAppDir([string]$AppDir) {
    # LISTE BLANCHE EXACTE du contenu de resources\app ecrit par BetterDiscord : index.js et package.json
    # (fichiers ordinaires), rien d'autre. Tout autre contenu (autre nom, sous-dossier, lien) -> faux.
    try {
        $inv = Get-TreeInventory $AppDir
        foreach ($k in @($inv.Keys)) {
            $e = $inv[$k]
            if ($e.Dir -or $e.Reparse) { return $false }
            if (@('index.js', 'package.json') -notcontains $k) { return $false }
        }
        return $true
    } catch { return $false }
}

function Get-BdMention([string]$File) {
    # LECTURE SEULE : 'yes' si le fichier (2 Mo maximum lus) contient "betterdiscord" (sans tenir compte de la
    # casse), 'no' sinon (ou si ce n'est pas un fichier), 'unreadable' si la lecture echoue.
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return 'no' }
    $fs = $null
    try {
        $fs = New-Object IO.FileStream($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $n = [int][Math]::Min([long]$fs.Length, [long]2097152)
        $buf = New-Object byte[] $n
        $got = 0
        while ($got -lt $n) {
            $k = $fs.Read($buf, $got, ($n - $got))
            if ($k -le 0) { break }
            $got += $k
        }
        if ([Text.Encoding]::UTF8.GetString($buf, 0, $got) -imatch 'betterdiscord') { return 'yes' }
        return 'no'
    } catch { return 'unreadable' } finally { if ($fs) { $fs.Dispose() } }
}

# ---------- Etat de Discord ----------

function Get-DiscordAppDirs([string]$LocalAppData) {
    # TOUS les dossiers app-X.Y.Z de Discord, du plus recent au plus ancien (un Discord mis a jour en a plusieurs).
    $root = Join-Path $LocalAppData 'Discord'
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { return @() }
    $out = New-Object System.Collections.ArrayList
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -Filter 'app-*' -ErrorAction Stop)) {
        if ($d.Name -notmatch '^app-(\d+(\.\d+){1,3})$') { continue }
        $ver = $null
        try { $ver = [version]$Matches[1] } catch { continue }
        $reparse = (($d.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
        [void]$out.Add([pscustomobject]@{ Name = $d.Name; Version = $ver; Path = $d.FullName; Resources = (Join-Path $d.FullName 'resources'); Reparse = $reparse })
    }
    return @($out.ToArray() | Sort-Object -Property Version -Descending)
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
        foreach ($d in @(Get-DiscordAppDirs $LocalAppData)) {
            $exe = Join-Path $d.Path 'Discord.exe'
            if (Test-Path -LiteralPath $exe -PathType Leaf) { Start-Process -FilePath $exe; return }
        }
        throw 'Aucun executable Discord trouve.'
    } catch {
        try { Say 'ATTENTION : Discord n''a pas pu etre relance automatiquement. Lance-le a la main.' } catch { }
    }
}

function Test-IndexMentionsBd([string]$IndexJs) {
    # Vrai si resources\app\index.js mentionne BetterDiscord.
    return ((Get-BdMention $IndexJs) -eq 'yes')
}

function Get-ResourcesState([string]$Res) {
    # Etat d'un dossier resources (LECTURE SEULE) :
    #   injecte : app\index.js (mentionne BetterDiscord) + betterdiscord.app.asar, app.asar absent, et app\ ne
    #             contient QUE index.js et package.json -> a restaurer
    #   propre  : app.asar present, ni betterdiscord.app.asar ni app\ -> rien a faire
    #   vide    : ni app.asar, ni betterdiscord.app.asar, ni app\ -> rien a faire
    #   inconnu : tout le reste (deux .asar, app\ sans marque BetterDiscord ou avec un autre contenu,
    #             lien/jonction...) -> on ne touche a rien, on previent.
    #   absent  : pas de dossier resources
    $s = [pscustomobject]@{ Resources = $Res; State = 'absent'; Reason = ''; Repair = ''; BdAsarSize = [long]-1 }
    if (-not (Test-Path -LiteralPath $Res -PathType Container)) { $s.Reason = 'dossier resources absent'; return $s }
    $appAsar = Join-Path $Res 'app.asar'
    $bdAsar = Join-Path $Res 'betterdiscord.app.asar'
    $appDir = Join-Path $Res 'app'
    $index = Join-Path $appDir 'index.js'
    $hasApp = [bool](Test-Path -LiteralPath $appAsar -PathType Leaf)
    $hasBd = [bool](Test-Path -LiteralPath $bdAsar -PathType Leaf)
    $hasDir = [bool](Test-Path -LiteralPath $appDir)
    $leave = 'Je ne touche a rien dans ' + $Res + '. Si Discord ne demarre plus, reinstalle Discord depuis discord.com (tes reglages BetterDiscord sont conserves) ; sinon laisse tel quel.'

    foreach ($p in @($Res, $appAsar, $bdAsar, $appDir)) {
        if (Test-IsReparse $p) {
            $s.State = 'inconnu'
            $s.Reason = 'un element est un lien ou une jonction : ' + $p
            $s.Repair = $leave
            return $s
        }
    }
    if ($hasApp -and $hasBd) {
        $s.State = 'inconnu'
        $s.Reason = 'app.asar ET betterdiscord.app.asar sont presents ensemble'
        $s.Repair = 'Dans ' + $Res + ' : si le dossier "app" existe, il est a BetterDiscord. Ne supprime jamais un .asar. ' + $leave
        return $s
    }
    if ($hasApp) {
        if (-not $hasDir) {
            $s.State = 'propre'; $s.Reason = 'app.asar present, aucune injection'
            return $s
        }
        $s.State = 'inconnu'
        $s.Reason = 'un dossier "app" est present a cote de app.asar mais betterdiscord.app.asar est absent'
        $s.Repair = $leave
        return $s
    }
    # app.asar absent
    if ($hasBd) {
        if ($hasDir -and (Test-Path -LiteralPath $appDir -PathType Container) -and (Test-Path -LiteralPath $index -PathType Leaf) -and (Test-IndexMentionsBd $index)) {
            if (-not (Test-InjectionAppDir $appDir)) {
                $s.State = 'inconnu'
                $s.Reason = 'le dossier "app" contient autre chose que index.js et package.json (ou un lien) : ce n''est pas l''injection BetterDiscord attendue'
                $s.Repair = $leave
                return $s
            }
            $s.State = 'injecte'; $s.Reason = 'BetterDiscord injecte'
            $s.BdAsarSize = [long](Get-Item -LiteralPath $bdAsar -Force).Length
            return $s
        }
        $s.State = 'inconnu'
        $s.Reason = 'betterdiscord.app.asar est present mais app.asar est absent et resources\app n''a pas la marque BetterDiscord'
        $s.Repair = 'Dans ' + $Res + ' : si Discord ne demarre plus, renomme betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord.'
        return $s
    }
    if ($hasDir) {
        $s.State = 'inconnu'
        $s.Reason = 'un dossier "app" est present mais ni app.asar ni betterdiscord.app.asar'
        $s.Repair = $leave
        return $s
    }
    $s.State = 'vide'; $s.Reason = 'ni app.asar ni injection'
    return $s
}

# ---------- Autres installations de BetterDiscord (lecture seule) ----------

function Get-BdInjectionScan([string]$LocalAppData, [string[]]$SkipResources = @()) {
    # LECTURE SEULE. Pour chaque app-* de Discord, DiscordCanary, DiscordPTB et DiscordDevelopment, cherche
    # "betterdiscord" dans resources\app\index.js et dans modules\discord_desktop_core-*\discord_desktop_core\index.js
    # (injection de l'installateur officiel). $SkipResources : dossiers resources dont on s'occupe deja (ceux que
    # ce desinstalleur va restaurer, ou dont l'etat est deja signale comme inconnu). Renvoie des phrases.
    # Un fichier illisible ou un dossier illisible est signale aussi (par prudence).
    $items = New-Object System.Collections.ArrayList
    $skip = @($SkipResources | Where-Object { $_ } | ForEach-Object { (Get-NormPath ([string]$_)).ToLowerInvariant() })
    foreach ($ch in @('Discord', 'DiscordCanary', 'DiscordPTB', 'DiscordDevelopment')) {
        $root = Join-Path $LocalAppData $ch
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        $dirs = @()
        try { $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Force -Filter 'app-*' -ErrorAction Stop) } catch {
            [void]$items.Add('Dossier illisible, je ne peux pas verifier s''il contient BetterDiscord : ' + $root)
            continue
        }
        foreach ($d in $dirs) {
            # Memes noms de dossiers que Get-DiscordAppDirs : app-X.Y.Z (les autres noms sont ignores).
            if ($d.Name -notmatch '^app-(\d+(\.\d+){1,3})$') { continue }
            $targets = New-Object System.Collections.ArrayList
            $res = Join-Path $d.FullName 'resources'
            if ($skip -notcontains (Get-NormPath $res).ToLowerInvariant()) { [void]$targets.Add((Join-Path $res 'app\index.js')) }
            $mods = Join-Path $d.FullName 'modules'
            if (Test-Path -LiteralPath $mods -PathType Container) {
                try {
                    foreach ($m in @(Get-ChildItem -LiteralPath $mods -Directory -Force -Filter 'discord_desktop_core-*' -ErrorAction Stop)) {
                        [void]$targets.Add((Join-Path $m.FullName 'discord_desktop_core\index.js'))
                    }
                } catch { [void]$items.Add('Dossier illisible, je ne peux pas verifier s''il contient BetterDiscord : ' + $mods) }
            }
            foreach ($t in @($targets.ToArray())) {
                $v = Get-BdMention $t
                if ($v -eq 'yes') { [void]$items.Add('BetterDiscord est aussi present dans ' + $t + ' (autre installation : je n''y touche pas)') }
                elseif ($v -eq 'unreadable') { [void]$items.Add('Fichier illisible, je ne peux pas verifier s''il contient BetterDiscord : ' + $t) }
            }
        }
    }
    return @($items.ToArray())
}

function Get-BdOtherUse([string]$LocalAppData, [string]$BdRoot, $Analysis, [string[]]$SkipResources = @()) {
    # Toutes les raisons de NE PAS toucher a la racine BetterDiscord : injections des autres canaux / de
    # l'installateur officiel, et sous-dossiers de data\ autres que "stable" (autres canaux). Lecture seule.
    $items = New-Object System.Collections.ArrayList
    foreach ($x in @(Get-BdInjectionScan $LocalAppData $SkipResources)) { [void]$items.Add([string]$x) }
    if ($Analysis) {
        foreach ($rel in @($Analysis.DataOtherDirs)) { [void]$items.Add('Dossier de donnees BetterDiscord d''un autre canal : ' + (Join-Path $BdRoot ([string]$rel))) }
    }
    return @($items.ToArray())
}

# ---------- plugins.json ----------

function Read-PluginState([string]$File) {
    # Lit plugins.json (tolere le BOM). Renvoie @{ Status; Obj; Error } ; Status =
    # 'nofile' | 'empty' | 'ok' | 'unreadable'. Ne leve jamais d'exception.
    $res = @{ Status = 'nofile'; Obj = $null; Error = '' }
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $res }
    try {
        $raw = [IO.File]::ReadAllText($File)
        if ($raw.Length -gt 0 -and [int]$raw[0] -eq 0xFEFF) { $raw = $raw.Substring(1) }
        $t = $raw.Trim()
        if ($t.Length -eq 0) {
            $res.Status = 'empty'; $res.Obj = New-Object PSObject
            return $res
        }
        if (-not $t.StartsWith('{')) { $res.Status = 'unreadable'; $res.Error = 'le fichier n''est pas un objet JSON'; return $res }
        $obj = $t | ConvertFrom-Json
        if ($null -eq $obj -or -not ($obj -is [System.Management.Automation.PSCustomObject])) {
            $res.Status = 'unreadable'; $res.Error = 'le fichier n''est pas un objet JSON'; return $res
        }
        $res.Status = 'ok'; $res.Obj = $obj
        return $res
    } catch {
        $res.Status = 'unreadable'; $res.Error = $_.Exception.Message
        return $res
    }
}

function Remove-PluginStateKey([string]$File, [string]$Name, [string]$BdRoot = '') {
    # Retire la cle $Name (toute casse) de plugins.json en preservant toutes les autres.
    # Renvoie : 'removed' | 'absent' (pas de fichier ou pas de cle) | 'unreadable' | 'failed' | 'link'.
    # 'link' : le fichier (ou data\stable, data, la racine BetterDiscord si $BdRoot est fourni) est un lien /
    # une jonction : RIEN n'est ecrit (jamais a travers un lien) ; $script:MergeError = chemin du lien.
    # N'ecrit RIEN si le JSON est illisible ou n'est pas un objet. Ne leve jamais d'exception.
    $script:MergeError = $null
    $st = Read-PluginState $File
    if ($st.Status -eq 'unreadable') { $script:MergeError = $st.Error; return 'unreadable' }
    if (($st.Status -eq 'nofile') -or ($st.Status -eq 'empty')) { return 'absent' }
    $obj = $st.Obj
    $victims = @(@($obj.PSObject.Properties.Name) | Where-Object { $_ -ieq $Name })
    if ($victims.Count -eq 0) { return 'absent' }
    $lk = Get-FirstReparse $File $BdRoot
    if ($lk) { $script:MergeError = $lk; return 'link' }
    $tmp = $File + '.wizz-tmp-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    try {
        $others = @(@($obj.PSObject.Properties.Name) | Where-Object { $_ -ine $Name })
        foreach ($v in $victims) { $obj.PSObject.Properties.Remove($v) }
        $json = $obj | ConvertTo-Json -Depth 20
        [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        $chk = [IO.File]::ReadAllText($tmp) | ConvertFrom-Json
        $names = @($chk.PSObject.Properties | ForEach-Object { $_.Name })
        if (@($names | Where-Object { $_ -ieq $Name }).Count -ne 0) { throw 'verification : la cle est encore la' }
        if ($names.Count -ne $others.Count) { throw 'verification : le nombre de cles restantes ne correspond pas' }
        # Remplacement atomique. Le 3e argument DOIT etre [NullString]::Value : en PS 5.1, $null est
        # converti en '' pour un parametre string, d'ou ArgumentException.
        [IO.File]::Replace($tmp, $File, [NullString]::Value)
        return 'removed'
    } catch {
        $script:MergeError = $_.Exception.Message
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        return 'failed'
    }
}

# ---------- Analyse du dossier BetterDiscord ----------

function Get-BdAnalysis([string]$BdRoot, [string[]]$IgnoreNames = @()) {
    # Analyse LECTURE SEULE de %APPDATA%\BetterDiscord. $IgnoreNames : fichiers de plugins\ a considerer
    # comme deja retires (Wizz). Eligible = aucun autre plugin / theme / element dans plugins\ et themes\.
    #   AsarPresent   : data\betterdiscord.asar existe (fichier ordinaire)
    #   DataOtherDirs : sous-dossiers de data\ autres que "stable" contenant un fichier ou un lien (les dossiers de canal vides crees par BetterDiscord sont ignores)
    #   StableExists  : data\stable existe (les REGLAGES de l'utilisateur : jamais supprimes)
    #   EmptyOwnDirs  : nombre de dossiers plugins\, themes\, data\ vides (hors fichiers Wizz ignores)
    #   Error         : racine / data / data\stable lien ou illisible, data\betterdiscord.asar lien : on n'y touche pas
    $a = [pscustomobject]@{
        Exists = $false; Error = ''; Others = @(); AsarPresent = $false; DataOtherDirs = @()
        StableExists = $false; EmptyOwnDirs = 0; RootEmpty = $false; Eligible = $false
    }
    if (-not (Test-Path -LiteralPath $BdRoot -PathType Container)) { return $a }
    $a.Exists = $true
    if (Test-IsReparse $BdRoot) { $a.Error = 'le dossier est un lien (jonction) : je n''y touche pas'; return $a }
    $inv = $null
    try { $inv = Get-TreeInventory $BdRoot } catch { $a.Error = 'dossier illisible : ' + $_.Exception.Message; return $a }
    foreach ($d in @('data', 'data\stable')) {
        if ($inv.ContainsKey($d) -and ((-not $inv[$d].Dir) -or $inv[$d].Reparse)) {
            $a.Error = 'le dossier ' + $d + ' est un lien ou n''est pas un dossier : je n''y touche pas'
            return $a
        }
    }
    if ($inv.ContainsKey('data\betterdiscord.asar')) {
        $ea = $inv['data\betterdiscord.asar']
        if ($ea.Dir -or $ea.Reparse) { $a.Error = 'data\betterdiscord.asar est un lien ou un dossier : je n''y touche pas'; return $a }
        $a.AsarPresent = $true
    }
    $a.StableExists = [bool]$inv.ContainsKey('data\stable')
    $ign = @($IgnoreNames | ForEach-Object { ([string]$_).ToLowerInvariant() })
    $others = New-Object System.Collections.ArrayList
    $dataDirs = New-Object System.Collections.ArrayList
    foreach ($k in @($inv.Keys)) {
        $e = $inv[$k]
        if ($k -match '^(plugins|themes)\\[^\\]+$') {
            $leaf = (Split-Path -Leaf $e.Rel).ToLowerInvariant()
            if (($k -like 'plugins\*') -and ($ign -contains $leaf)) { continue }
            [void]$others.Add($e.Rel)
            continue
        }
        if (($k -match '^data\\[^\\]+$') -and $e.Dir -and ($k -ne 'data\stable')) {
            # BetterDiscord cree lui-meme data\canary, \ptb, \development (vides) : un dossier de canal ne compte
            # que s'il contient au moins un FICHIER (recursif) ou un lien ; lui-meme lien = utilisation (prudence).
            $used = [bool]$e.Reparse
            if (-not $used) {
                $pre = $k + '\'
                foreach ($k2 in @($inv.Keys)) {
                    if ($k2.StartsWith($pre) -and ((-not $inv[$k2].Dir) -or $inv[$k2].Reparse)) { $used = $true; break }
                }
            }
            if ($used) { [void]$dataDirs.Add($e.Rel) }
        }
    }
    foreach ($d in @('plugins', 'themes')) {
        if ($inv.ContainsKey($d) -and ((-not $inv[$d].Dir) -or $inv[$d].Reparse)) { [void]$others.Add($d + ' (lien ou element inattendu)') }
    }
    $emptyDirs = 0
    foreach ($d in @('plugins', 'themes', 'data')) {
        if (-not $inv.ContainsKey($d)) { continue }
        $e = $inv[$d]
        if ((-not $e.Dir) -or $e.Reparse) { continue }
        $n = 0
        foreach ($k in @($inv.Keys)) {
            if (-not $k.StartsWith($d + '\')) { continue }
            $leaf = (Split-Path -Leaf $inv[$k].Rel).ToLowerInvariant()
            if (($d -eq 'plugins') -and ($k -eq ('plugins\' + $leaf)) -and ($ign -contains $leaf)) { continue }
            $n++
        }
        if ($n -eq 0) { $emptyDirs++ }
    }
    $a.Others = @($others.ToArray() | Sort-Object)
    $a.DataOtherDirs = @($dataDirs.ToArray() | Sort-Object)
    $a.EmptyOwnDirs = $emptyDirs
    $a.RootEmpty = ($inv.Count -eq 0)
    $a.Eligible = ($a.Others.Count -eq 0)
    return $a
}

# ---------- Plan (lecture seule) ----------

function Get-UninstallPlan([string]$LocalAppData, [string]$AppData) {
    # Examine TOUS les app-* de Discord, Wizz, plugins.json, BetterDiscord et les autres installations.
    # N'ecrit rien, ne touche aucun processus.
    $bd = Join-Path $AppData 'BetterDiscord'
    $discordRoot = Join-Path $LocalAppData 'Discord'
    $warn = New-Object System.Collections.ArrayList
    $apps = New-Object System.Collections.ArrayList
    $found = [bool](Test-Path -LiteralPath $discordRoot -PathType Container)
    $dirs = @()
    try { $dirs = @(Get-DiscordAppDirs $LocalAppData) } catch { [void]$warn.Add('Dossier Discord illisible : ' + $_.Exception.Message) }
    foreach ($d in $dirs) {
        $st = $null
        if ($d.Reparse) {
            $st = [pscustomobject]@{ Resources = $d.Resources; State = 'inconnu'; Reason = 'le dossier ' + $d.Name + ' est un lien ou une jonction'; Repair = 'Je ne touche a rien dans ' + $d.Path + '.'; BdAsarSize = [long]-1 }
        } else {
            $st = Get-ResourcesState $d.Resources
        }
        $st | Add-Member -NotePropertyName Name -NotePropertyValue $d.Name
        [void]$apps.Add($st)
    }
    $appsArr = @($apps.ToArray())
    $injected = @($appsArr | Where-Object { $_.State -eq 'injecte' })
    $unknown = @($appsArr | Where-Object { $_.State -eq 'inconnu' })

    $pluginsDir = Join-Path $bd 'plugins'
    $wizzFile = Join-Path $pluginsDir 'Wizz.plugin.js'
    $wizzPresent = [bool](Test-Path -LiteralPath $wizzFile -PathType Leaf)
    $wizzCfgPresent = [bool](Test-Path -LiteralPath (Join-Path $pluginsDir 'Wizz.config.json') -PathType Leaf)
    $stateFile = Join-Path $bd 'data\stable\plugins.json'
    $ps = Read-PluginState $stateFile
    $keyPresent = $false
    if ($ps.Status -eq 'ok') { $keyPresent = (@(@($ps.Obj.PSObject.Properties.Name) | Where-Object { $_ -ieq $script:StateKeyName }).Count -gt 0) }
    if ($ps.Status -eq 'unreadable') { [void]$warn.Add('plugins.json illisible (' + (([string]$ps.Error) -replace '\s+', ' ') + ') : la cle Wizz ne sera pas retiree, le fichier ne sera pas modifie.') }

    $an = Get-BdAnalysis $bd $script:WizzOwnFiles
    if ($an.Error) { [void]$warn.Add('Dossier BetterDiscord : ' + $an.Error) }

    # Autres installations / utilisations de BetterDiscord (lecture seule). Les resources que ce programme va
    # restaurer (injecte) ou a deja signalees (inconnu) ne comptent pas comme "autres".
    $skipRes = @($appsArr | Where-Object { ($_.State -eq 'injecte') -or ($_.State -eq 'inconnu') } | ForEach-Object { $_.Resources })
    $otherUse = @()
    try { $otherUse = @(Get-BdOtherUse $LocalAppData $bd $an $skipRes) } catch {
        $otherUse = @('Analyse des autres installations de BetterDiscord interrompue (' + (([string]$_.Exception.Message) -replace '\s+', ' ') + ') : par prudence, je conserve betterdiscord.asar')
    }

    $bdWork = $false
    if ($an.Exists -and (-not $an.Error) -and $an.Eligible -and ($unknown.Count -eq 0) -and ($otherUse.Count -eq 0)) {
        $bdWork = ($an.AsarPresent -or ($an.EmptyOwnDirs -gt 0) -or $an.RootEmpty)
    }
    $nothing = (($injected.Count -eq 0) -and (-not $wizzPresent) -and (-not $wizzCfgPresent) -and (-not $keyPresent) -and (-not $bdWork))
    $remaining = New-Object System.Collections.ArrayList
    foreach ($u in $unknown) { [void]$remaining.Add([string]($u.Name + ' : ' + $u.Reason + ' -> ' + $u.Repair)) }
    foreach ($o in $otherUse) { [void]$remaining.Add([string]$o) }
    $settings = ''
    if ($an.Exists -and (-not $an.Error) -and $an.StableExists) { $settings = Join-Path $bd 'data\stable' }
    return [pscustomobject]@{
        LocalAppData = $LocalAppData; AppData = $AppData; DiscordRoot = $discordRoot; DiscordFound = $found
        Apps = $appsArr; InjectedCount = $injected.Count; UnknownCount = $unknown.Count
        BdRoot = $bd; WizzFile = $wizzFile; WizzPresent = $wizzPresent; WizzConfigPresent = $wizzCfgPresent
        StateFile = $stateFile; StateStatus = $ps.Status; KeyPresent = $keyPresent
        Others = @($an.Others | ForEach-Object { Split-Path -Leaf ([string]$_) }); BdAnalysis = $an; BdWork = $bdWork
        OtherUse = @($otherUse); Remaining = @($remaining.ToArray()); SettingsPath = $settings
        Warnings = @($warn.ToArray()); NothingToDo = $nothing
    }
}

function Write-UninstallPlan($Plan) {
    Say 'Plan (lecture seule, rien n''est encore modifie) :'
    if (-not $Plan.DiscordFound) {
        Say ('  Discord : introuvable (' + $Plan.DiscordRoot + ') : aucune restauration a faire.')
    } else {
        Say ('  Discord : ' + $Plan.DiscordRoot + ' (' + @($Plan.Apps).Count + ' dossier(s) app-*)')
        foreach ($a in @($Plan.Apps)) {
            if ($a.State -eq 'injecte') { Say ('    ' + $a.Name + ' : BetterDiscord injecte -> sera restaure (app.asar remis en place)') }
            elseif ($a.State -eq 'propre') { Say ('    ' + $a.Name + ' : propre -> rien a faire') }
            elseif ($a.State -eq 'inconnu') {
                Say ('    ' + $a.Name + ' : ETAT INCONNU -> je ne touche a rien')
                Say ('      ATTENTION : ' + $a.Reason)
                Say ('      Reparation manuelle : ' + $a.Repair)
            } else { Say ('    ' + $a.Name + ' : ' + $a.Reason + ' -> rien a faire') }
        }
    }
    if ($Plan.WizzPresent) { Say ('  Wizz : plugin present (' + $Plan.WizzFile + ') -> sera retire') } else { Say '  Wizz : plugin absent' }
    if ($Plan.WizzConfigPresent) { Say '  Wizz : fichier de reglages du plugin (Wizz.config.json) present -> sera retire' }
    if ($Plan.KeyPresent) { Say '  plugins.json : cle "Wizz" presente -> sera retiree (les autres cles restent)' }
    elseif ($Plan.StateStatus -eq 'unreadable') { Say '  plugins.json : illisible -> non modifie' }
    else { Say '  plugins.json : pas de cle "Wizz"' }
    if (@($Plan.Others).Count -gt 0) {
        Say ('  Autres plugins / themes : ' + ((@($Plan.Others)) -join ', '))
        Say ('  ATTENTION : ils seront CONSERVES dans ' + $Plan.BdRoot + ' (BetterDiscord sera retire de Discord, mais tes fichiers restent).')
    } else {
        Say '  Autres plugins / themes : aucun'
    }
    if (@($Plan.OtherUse).Count -gt 0) {
        Say '  Autres installations / utilisations de BetterDiscord detectees (je n''y touche pas) :'
        foreach ($u in @($Plan.OtherUse)) { Say ('    - ' + $u) }
        Say '  ATTENTION : data\betterdiscord.asar et le dossier BetterDiscord seront donc CONSERVES, et le resultat sera "partiel" (code 2).'
    } else {
        Say '  Autres installations de BetterDiscord : aucune detectee (Discord, Canary, PTB, Development)'
    }
    if ($Plan.SettingsPath) { Say ('  Tes reglages BetterDiscord seront conserves dans ' + $Plan.SettingsPath) }
    foreach ($w in @($Plan.Warnings)) { Say ('  ATTENTION : ' + $w) }
}

function Write-PlanMachineLines($Plan) {
    # Lignes lues par la fenetre (wizz-installer-gui.ps1).
    Say ('PLAN-INJECTED=' + $Plan.InjectedCount)
    Say ('PLAN-UNKNOWN=' + $Plan.UnknownCount)
    Say ('PLAN-WIZZ=' + $(if ($Plan.WizzPresent -or $Plan.KeyPresent) { 1 } else { 0 }))
    Say ('PLAN-OTHERS=' + ((@($Plan.Others)) -join '|'))
    Say ('PLAN-OTHERUSE=' + @($Plan.OtherUse).Count)
    Say ('PLAN-NOTHING=' + $(if ($Plan.NothingToDo) { 1 } else { 0 }))
}

# ---------- Actions ----------

function New-UninstallResult {
    return [pscustomobject]@{
        Removed  = (New-Object System.Collections.ArrayList)
        Kept     = (New-Object System.Collections.ArrayList)
        Warnings = (New-Object System.Collections.ArrayList)
        Failures = (New-Object System.Collections.ArrayList)
        Partial  = (New-Object System.Collections.ArrayList)
    }
}

function Add-Failure($R, [string]$Msg, [string]$Repair) {
    [void]$R.Failures.Add((New-Diff $Msg $Repair))
}

function Add-Partial($R, [string]$Item) {
    if (@($R.Partial) -notcontains $Item) { [void]$R.Partial.Add($Item) }
}

function Remove-InjectedAppDir([string]$Res) {
    # Supprime resources\app (dossier d'injection de BetterDiscord) SANS jamais laisser Discord a moitie casse :
    # le dossier est d'abord RENOMME (operation atomique : si elle echoue, rien n'a change), puis le dossier
    # renomme est supprime. Renvoie : 'removed' | 'leftover' (renomme mais pas entierement supprime ;
    # Discord n'en tient plus compte) | 'refused' (garde-fou) | 'failed' (rien n'a change) | 'none'.
    # Le contenu doit etre EXACTEMENT index.js et package.json (liste blanche) : tout autre contenu -> 'refused'.
    $app = Join-Path $Res 'app'
    if (((Split-Path -Leaf $Res) -ne 'resources') -or ((Split-Path -Leaf $app) -ne 'app')) { return 'refused' }
    if (-not (Test-Path -LiteralPath $app)) { return 'none' }
    if (-not (Test-Path -LiteralPath $app -PathType Container)) { return 'refused' }
    if ((Test-IsReparse $Res) -or (Test-IsReparse $app)) { return 'refused' }
    if (-not (Test-InjectionAppDir $app)) { return 'refused' }
    $old = Join-Path $Res ('app.wizz-old-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Move-Item -LiteralPath $app -Destination $old -ErrorAction Stop
    } catch { return 'failed' }
    if (Test-Path -LiteralPath $app) { return 'failed' }
    # Dernier garde-fou avant la suppression recursive : parent = resources, nom = app.wizz-old-xxxxxxxx.
    if (((Split-Path -Leaf (Split-Path -Parent $old)) -ne 'resources') -or ((Split-Path -Leaf $old) -notmatch '^app\.wizz-old-[0-9a-f]{8}$') -or (Test-IsReparse $old)) { return 'leftover' }
    try { Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction Stop } catch { $script:LeftoverAppDir = $old; return 'leftover' }
    if (Test-Path -LiteralPath $old) { $script:LeftoverAppDir = $old; return 'leftover' }
    return 'removed'
}

function Restore-InjectedApp([string]$Res, $R) {
    # Restaure UN dossier resources injecte : supprime app\ puis renomme betterdiscord.app.asar en app.asar
    # (sans ecraser, sans jamais supprimer un .asar), puis verifie. Renvoie $true si tout est en ordre.
    $appAsar = Join-Path $Res 'app.asar'
    $bdAsar = Join-Path $Res 'betterdiscord.app.asar'
    $appDir = Join-Path $Res 'app'
    $st = Get-ResourcesState $Res
    if ($st.State -ne 'injecte') {
        Add-Failure $R ('L''etat de ' + $Res + ' a change depuis le plan (' + $st.State + ') : je n''y touche pas.') 'Relance ce programme.'
        return $false
    }
    $size = [long](Get-Item -LiteralPath $bdAsar -Force).Length
    $script:LeftoverAppDir = $null
    $rm = Remove-InjectedAppDir $Res
    if (($rm -ne 'removed') -and ($rm -ne 'leftover') -and ($rm -ne 'none')) {
        Add-Failure $R ('Impossible de supprimer le dossier ' + $appDir + ' (' + $rm + ') : Discord n''a pas ete modifie dans ce dossier.') ('Ferme Discord completement, supprime a la main le dossier ' + $appDir + ' (jamais un .asar), puis renomme ' + $bdAsar + ' en app.asar (sans rien supprimer), puis relance Discord.')
        return $false
    }
    if ($rm -eq 'leftover') {
        [void]$R.Warnings.Add('Un dossier residuel n''a pas pu etre supprime entierement (Discord ne l''utilise plus) : ' + $script:LeftoverAppDir + ' . Supprime-le a la main.')
    }
    try {
        if (Test-Path -LiteralPath $appAsar) { throw 'app.asar existe deja : je ne l''ecrase pas.' }
        Move-Item -LiteralPath $bdAsar -Destination $appAsar -ErrorAction Stop
    } catch {
        Add-Failure $R ('Impossible de renommer ' + $bdAsar + ' en app.asar : ' + $_.Exception.Message) ('Dans ' + $Res + ' renomme le fichier betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord. Tant que ce n''est pas fait, Discord ne demarre pas.')
        return $false
    }
    $ok = $false
    try {
        $ok = ((Test-Path -LiteralPath $appAsar -PathType Leaf) -and ([long](Get-Item -LiteralPath $appAsar -Force).Length -eq $size) -and (-not (Test-Path -LiteralPath $appDir)) -and (-not (Test-Path -LiteralPath $bdAsar)))
    } catch { $ok = $false }
    if (-not $ok) {
        Add-Failure $R ('Verification en echec dans ' + $Res + ' (app.asar absent ou de taille differente, ou app\ encore la).') ('Controle a la main dans ' + $Res + ' : app.asar present (' + $size + ' octets), dossier app absent. Sinon reinstalle Discord depuis discord.com (tes reglages BetterDiscord sont conserves).')
        return $false
    }
    [void]$R.Removed.Add('BetterDiscord retire de ' + $Res + ' (app.asar restaure, ' + $size + ' octets, dossier app supprime)')
    return $true
}

function Remove-WizzFiles([string]$BdRoot, $R) {
    # Supprime plugins\Wizz.plugin.js (et Wizz.config.json, ses reglages, s'il existe). Ces fichiers seulement.
    # Jamais a travers un lien : racine BetterDiscord, dossier plugins et fichiers sont verifies.
    $pd = Join-Path $BdRoot 'plugins'
    if (-not (Test-Path -LiteralPath $pd -PathType Container)) { return }
    $present = @($script:WizzOwnFiles | Where-Object { Test-Path -LiteralPath (Join-Path $pd $_) -PathType Leaf })
    if ($present.Count -eq 0) { return }
    if (Test-IsReparse $BdRoot) {
        Add-Failure $R ('Le dossier BetterDiscord est un lien (jonction) : je n''y touche pas : ' + $BdRoot) ('Supprime a la main : ' + (Join-Path $pd 'Wizz.plugin.js'))
        return
    }
    if (Test-IsReparse $pd) {
        Add-Failure $R ('Le dossier plugins est un lien (jonction) : je n''y touche pas : ' + $pd) ('Supprime a la main : ' + (Join-Path $pd 'Wizz.plugin.js'))
        return
    }
    foreach ($n in $present) {
        $f = Join-Path $pd $n
        if (Test-IsReparse $f) {
            Add-Failure $R ('Le fichier est un lien : je n''y touche pas : ' + $f) ('Supprime-le a la main : ' + $f)
            continue
        }
        try {
            if (-not (Test-PathInside $f $BdRoot)) { throw 'chemin hors de BetterDiscord' }
            Remove-Item -LiteralPath $f -Force -ErrorAction Stop
            [void]$R.Removed.Add('Fichier supprime : ' + $f)
        } catch {
            Add-Failure $R ('Impossible de supprimer ' + $f + ' : ' + $_.Exception.Message) ('Ferme Discord completement puis supprime ce fichier a la main : ' + $f)
        }
    }
}

function Invoke-BdCleanup([string]$BdRoot, [string]$AppData, [string]$LocalAppData, [int]$Unresolved, $R) {
    # Nettoyage des donnees de BetterDiscord : JAMAIS destructif pour l'utilisateur. Ne supprime QUE
    # data\betterdiscord.asar (le moteur), puis les dossiers plugins\, themes\ et data\ SEULEMENT s'ils sont
    # vides (sans -Recurse), puis la racine BetterDiscord SEULEMENT si elle est entierement vide. Les reglages
    # (data\stable\*.json) sont conserves. Rien du tout si :
    #  - un autre plugin / theme existe ;
    #  - un Discord reste non restaure (BetterDiscord peut encore y etre actif) ;
    #  - une autre installation de BetterDiscord est detectee (autre canal, installateur officiel, data\<autre>) ;
    #  - un lien / une jonction est rencontre sur la racine, data ou data\stable.
    if ((-not $BdRoot) -or ((Split-Path -Leaf $BdRoot) -ne 'BetterDiscord') -or ((Get-NormPath (Split-Path -Parent $BdRoot)) -ine (Get-NormPath $AppData))) {
        [void]$R.Warnings.Add('Dossier BetterDiscord inattendu, rien touche : ' + $BdRoot)
        return
    }
    $an = Get-BdAnalysis $BdRoot @()
    if (-not $an.Exists) { return }
    if ($an.Error) { [void]$R.Warnings.Add('Dossier BetterDiscord conserve (' + $an.Error + ') : ' + $BdRoot); return }
    if (-not $an.Eligible) {
        [void]$R.Kept.Add('Tes autres plugins et themes sont conserves dans ' + $BdRoot + ' (' + ((@($an.Others)) -join ', ') + '). Tout le dossier BetterDiscord est laisse en place.')
        return
    }
    if ($Unresolved -gt 0) {
        [void]$R.Kept.Add('Dossier BetterDiscord conserve : une version de Discord n''a pas pu etre restauree (BetterDiscord peut encore y etre actif) : ' + $BdRoot)
        return
    }
    $use = @(Get-BdOtherUse $LocalAppData $BdRoot $an @())
    if ($use.Count -gt 0) {
        [void]$R.Kept.Add('data\betterdiscord.asar et le dossier BetterDiscord sont CONSERVES : BetterDiscord est encore utilise ailleurs (' + $BdRoot + ').')
        foreach ($u in $use) { Add-Partial $R $u }
        return
    }
    $asar = Join-Path $BdRoot 'data\betterdiscord.asar'
    if ($an.AsarPresent) {
        try {
            if (-not (Test-PathInside $asar $BdRoot)) { throw 'chemin hors de BetterDiscord' }
            if ((Test-IsReparse $asar) -or (Test-IsReparse (Join-Path $BdRoot 'data'))) { throw 'lien ou jonction : je n''y touche pas' }
            Remove-Item -LiteralPath $asar -Force -ErrorAction Stop
            [void]$R.Removed.Add('Fichier de BetterDiscord supprime : ' + $asar)
        } catch { [void]$R.Warnings.Add('Impossible de supprimer ' + $asar + ' : ' + $_.Exception.Message) }
    }
    foreach ($rel in @('plugins', 'themes', 'data')) {
        $p = Join-Path $BdRoot $rel
        try {
            if (-not (Test-PathInside $p $BdRoot)) { throw 'chemin hors de BetterDiscord' }
            if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
            if (Test-IsReparse $p) { [void]$R.Kept.Add('Dossier conserve (lien) : ' + $p); continue }
            if (@(Get-ChildItem -LiteralPath $p -Force -ErrorAction Stop).Count -eq 0) {
                Remove-Item -LiteralPath $p -Force -ErrorAction Stop
                [void]$R.Removed.Add('Dossier vide supprime : ' + $p)
            } else {
                [void]$R.Kept.Add('Dossier conserve (non vide) : ' + $p)
            }
        } catch { [void]$R.Warnings.Add('Impossible de supprimer ' + $p + ' : ' + $_.Exception.Message) }
    }
    $stable = Join-Path $BdRoot 'data\stable'
    if (Test-Path -LiteralPath $stable -PathType Container) {
        [void]$R.Kept.Add('Tes reglages BetterDiscord sont conserves dans ' + $stable)
    }
    if (Test-Path -LiteralPath $BdRoot -PathType Container) {
        try {
            if (@(Get-ChildItem -LiteralPath $BdRoot -Force -ErrorAction Stop).Count -eq 0) {
                Remove-Item -LiteralPath $BdRoot -Force -ErrorAction Stop
                [void]$R.Removed.Add('Dossier BetterDiscord vide supprime : ' + $BdRoot)
            } else {
                [void]$R.Kept.Add('Dossier BetterDiscord conserve (il contient encore des elements) : ' + $BdRoot)
            }
        } catch { [void]$R.Warnings.Add('Impossible de supprimer ' + $BdRoot + ' : ' + $_.Exception.Message) }
    }
}

function Invoke-UninstallActions($Plan, [string]$AppData) {
    # Execute le plan. NE LEVE JAMAIS d'exception : tout est consigne dans le resultat.
    $r = New-UninstallResult
    $bd = Join-Path $AppData 'BetterDiscord'
    $unresolved = 0
    # a) Discord : chaque app-*
    foreach ($a in @($Plan.Apps)) {
        try {
            if ($a.State -eq 'injecte') {
                if (-not (Restore-InjectedApp $a.Resources $r)) { $unresolved++ }
            } elseif ($a.State -eq 'propre') {
                [void]$r.Kept.Add('Discord ' + $a.Name + ' : deja propre, rien a faire.')
            } elseif ($a.State -eq 'inconnu') {
                $unresolved++
                [void]$r.Kept.Add('Discord ' + $a.Name + ' : etat inconnu, RIEN touche (' + $a.Resources + ').')
                [void]$r.Warnings.Add($a.Name + ' : ' + $a.Reason + '. Reparation manuelle : ' + $a.Repair)
                Add-Partial $r ([string]($a.Name + ' : ' + $a.Reason + ' -> ' + $a.Repair))
            }
        } catch {
            $unresolved++
            Add-Failure $r ('Etape Discord ' + $a.Name + ' interrompue : ' + $_.Exception.Message) ('Controle a la main le dossier ' + $a.Resources + ' : app.asar doit etre present et le dossier app absent. Sinon renomme betterdiscord.app.asar en app.asar (sans rien supprimer).')
        }
    }
    # b) plugin Wizz
    try { Remove-WizzFiles $bd $r } catch { Add-Failure $r ('Etape plugin Wizz interrompue : ' + $_.Exception.Message) ('Supprime a la main : ' + (Join-Path $bd 'plugins\Wizz.plugin.js')) }
    # c) cle "Wizz" de plugins.json (jamais a travers un lien)
    try {
        $sf = Join-Path $bd 'data\stable\plugins.json'
        $k = Remove-PluginStateKey $sf $script:StateKeyName $bd
        if ($k -eq 'removed') { [void]$r.Removed.Add('Cle "Wizz" retiree de ' + $sf + ' (les autres cles sont intactes)') }
        elseif ($k -eq 'unreadable') { [void]$r.Warnings.Add('plugins.json illisible, laisse intact : ' + $sf + ' (' + (([string]$script:MergeError) -replace '\s+', ' ') + '). Retire a la main la ligne "Wizz" si elle existe.') }
        elseif ($k -eq 'link') { [void]$r.Warnings.Add('plugins.json non modifie : ' + [string]$script:MergeError + ' est un lien ou une jonction (je n''ecris jamais a travers un lien). Retire a la main la ligne "Wizz" si elle existe.') }
        elseif ($k -eq 'failed') { [void]$r.Warnings.Add('Impossible de retirer la cle "Wizz" de ' + $sf + ' (fichier laisse intact) : ' + (([string]$script:MergeError) -replace '\s+', ' ') + '. C''est sans gravite : une cle orpheline est ignoree.') }
    } catch { [void]$r.Warnings.Add('Etape plugins.json interrompue : ' + $_.Exception.Message) }
    # d) donnees de BetterDiscord
    try { Invoke-BdCleanup $bd $AppData ([string]$Plan.LocalAppData) $unresolved $r } catch { [void]$r.Warnings.Add('Etape BetterDiscord interrompue : ' + $_.Exception.Message) }
    # e) les autres utilisations detectees au moment du plan restent a la charge de l'utilisateur
    foreach ($u in @($Plan.OtherUse)) { Add-Partial $r ([string]$u) }
    return $r
}

function Write-UninstallReport($R) {
    Say ''
    Say '=== Bilan ==='
    Say 'Ce qui a ete retire :'
    if (@($R.Removed).Count -eq 0) { Say '  (rien)' }
    foreach ($x in @($R.Removed)) { Say ('  - ' + $x) }
    Say 'Ce qui a ete conserve :'
    if (@($R.Kept).Count -eq 0) { Say '  (rien de particulier)' }
    foreach ($x in @($R.Kept)) { Say ('  - ' + $x) }
    foreach ($w in @($R.Warnings)) { Say ('ATTENTION : ' + $w) }
    if (@($R.Failures).Count -gt 0) {
        Say 'ECHEC : reparation manuelle a faire :'
        foreach ($d in @($R.Failures)) {
            Say ('  - ' + $d.Msg)
            Say ('    -> ' + $d.Repair)
        }
    }
}

function Write-PartialSummary($Items, [string]$Lead = '') {
    # Message du resultat "partiel" (code 2). La fenetre relit les lignes "  - xxx" qui suivent la premiere ligne.
    if (-not $Lead) { $Lead = 'Desinstallation partielle: ce qui pouvait etre retire l''a ete, mais il reste a faire a la main :' }
    Say $Lead
    foreach ($x in @($Items)) { Say ('  - ' + $x) }
}

# ---------- Programme principal ----------

function Invoke-UninstallCore([bool]$PlanOnlyMode, [bool]$AssumeYes, [string]$localAppData, [string]$appData) {
    Say ''
    Say '=== Desinstallation de Wizz et de BetterDiscord ==='
    Say ''
    $plan = Get-UninstallPlan $localAppData $appData
    Write-UninstallPlan $plan
    if ($PlanOnlyMode) {
        Write-PlanMachineLines $plan
        return 0
    }
    if ($plan.NothingToDo) {
        Say ''
        if (@($plan.Remaining).Count -gt 0) {
            # Jamais "deja dans son etat d'origine" quand un etat inconnu ou une autre installation reste.
            Say 'Rien n''a pu etre desinstalle automatiquement. Aucun fichier n''a ete modifie.'
            Write-PartialSummary @($plan.Remaining) 'Desinstallation partielle: il reste a faire a la main :'
            if (@($plan.Others).Count -gt 0) { Say ('Tes autres plugins et themes sont conserves dans ' + $plan.BdRoot) }
            return 2
        }
        Say 'Rien a desinstaller : Discord est deja dans son etat d''origine et Wizz est absent.'
        if (@($plan.Others).Count -gt 0) { Say ('Tes autres plugins et themes sont conserves dans ' + $plan.BdRoot) }
        return 0
    }

    # Confirmation en console (la fenetre passe -Yes : elle a deja demande confirmation).
    if (-not $AssumeYes) {
        Say ''
        Say 'Discord va etre ferme puis relance s''il tourne. Rien n''est modifie tant que tu ne confirmes pas.'
        Say 'Pour desinstaller, tape OUI puis Entree. Tout autre texte annule.'
        $ans = ''
        try { $ans = [string](Read-Host 'Confirmer') } catch { $ans = '' }
        if ($ans.Trim() -ine 'OUI') {
            Say 'Annule : rien n''a ete modifie.'
            return 1
        }
    }

    $code = 1
    $acting = $false
    try {
        if (Test-DiscordRunning $localAppData) {
            $script:DiscordWasRunning = $true
            Say ''
            Say 'Fermeture de Discord...'
            Stop-DiscordAndWait $localAppData
        }
        $acting = $true
        Say 'Desinstallation en cours, ne ferme pas cette fenetre...'
        $rr = @(Invoke-UninstallActions $plan $appData)
        $r = $rr[$rr.Count - 1]
        Write-UninstallReport $r
        if (@($r.Failures).Count -gt 0) {
            Say ''
            Say 'ERREUR : la desinstallation n''est pas complete (voir "ECHEC" ci-dessus).'
            if (@($r.Partial).Count -gt 0) { Write-PartialSummary @($r.Partial) }
            Say 'Si Discord ne s''est pas relance, lance-le a la main.'
            $code = 1
        } elseif (@($r.Partial).Count -gt 0) {
            Say ''
            Write-PartialSummary @($r.Partial)
            Say 'Wizz est retire ; BetterDiscord peut rester actif la ou c''est indique ci-dessus.'
            $code = 2
        } else {
            Say ''
            Say '=== Termine ==='
            Say 'Relance Discord si besoin : Wizz et BetterDiscord n''y sont plus.'
            $code = 0
        }
    } catch {
        Say ''
        Say ('ERREUR : ' + $_.Exception.Message)
        if ($acting) {
            Say 'La desinstallation a ete interrompue en cours de route : relance ce programme (il est idempotent et reprend ou il en etait).'
        } else {
            Say 'Rien n''a ete modifie.'
        }
        $code = 1
    } finally {
        if ($script:DiscordWasRunning) { Start-DiscordAgain $localAppData }
    }
    return $code
}

function Invoke-UninstallMain([bool]$PlanOnlyMode = $false, [bool]$AssumeYes = $false) {
    $script:DiscordWasRunning = $false
    # Garde-fou du mode test, AVANT toute lecture de dossier ou tout processus.
    $guard = Get-EnvGuardErrorFromEnv
    if ($guard) { throw $guard }
    if (($env:WIZZ_ALLOW_ADMIN -ne '1') -and (Test-IsAdmin)) {
        Say 'ERREUR : ce programme est lance en administrateur.'
        Say 'BetterDiscord se trouve dans ton profil Windows normal. Ferme cette fenetre'
        Say 'et relance par un simple double-clic (sans "Executer en tant qu''administrateur").'
        return 1
    }
    $localAppData = if ($env:WIZZ_LOCALAPPDATA) { $env:WIZZ_LOCALAPPDATA } else { $env:LOCALAPPDATA }
    $appData = if ($env:WIZZ_APPDATA) { $env:WIZZ_APPDATA } else { $env:APPDATA }
    if ((-not $localAppData) -or (-not $appData)) {
        Say 'ERREUR : les dossiers %LOCALAPPDATA% / %APPDATA% sont introuvables.'
        return 1
    }
    # Exclusion mutuelle (le plan en lecture seule n'en a pas besoin).
    $lock = $null
    if (-not $PlanOnlyMode) {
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
        $lock = $lk
    }
    try {
        return (Invoke-UninstallCore $PlanOnlyMode $AssumeYes $localAppData $appData)
    } finally {
        Exit-WizzLock $lock
    }
}

if ($env:WIZZ_LIB_ONLY -eq '1') { return }

$code = 1
try {
    $code = Invoke-UninstallMain ([bool]$PlanOnly) ([bool]$Yes)
} catch {
    Say ''
    Say ('ERREUR : ' + $_.Exception.Message)
    $code = 1
}
exit $code
