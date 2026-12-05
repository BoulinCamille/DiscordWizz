# Tests de install/uninstall-windows.ps1 sur des arborescences FACTICES (jamais le vrai Discord).
# Usage (depuis Windows ou WSL) :
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File test\uninstall-windows.test.ps1
# Ou via Node : node test/uninstall-windows.test.mjs
# Le seul desinstalleur teste est install\uninstall-windows.ps1 (chemin resolu relativement au depot) :
# aucun parametre ne permet d'en viser un autre.
#
# SURE PAR CONSTRUCTION (meme architecture que install-windows.test.ps1) :
#  - des les premieres lignes, et pour TOUTE la session : %LOCALAPPDATA% / %APPDATA% / %TEMP% pointent
#    vers un arbre factice neuf, WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1, WIZZ_BDCLI_PATH = stub piege
#    (marqueur + exit 1) : le desinstaller n'utilise aucun bdcli, le piege ne doit JAMAIS etre appele.
#  - RESEAU : proxy .NET mort 127.0.0.1:9, Invoke-WebRequest qui leve une erreur, WIZZ_NO_NETWORK=1.
#  - LISTE BLANCHE : le script teste refuse WIZZ_LOCALAPPDATA / WIZZ_APPDATA sans fichier marqueur
#    .wizz-fake-root, que seul ce harnais cree dans ses arborescences factices.
#  - seule exception pour les processus : les scenarios a espions (section j) passent WIZZ_NO_PROCESS a 0
#    le temps d'un appel, APRES avoir verifie que Get-Process / Stop-Process / Start-Process / Start-Sleep /
#    Get-Date sont bien remplaces par des fonctions espionnes ; remis a 1 dans un finally.
#  - jonctions : creees uniquement DANS l'arbre factice (cibles factices), retirees par "rmdir" (jamais
#    par une suppression recursive qui les suivrait).
#  - temoin de non-contamination : etat (lecture seule) du vrai Discord avant/apres ; difference = echec.
# Couverture ajoutee au tour 3 : autres injections de BetterDiscord (installateur officiel desktop_core, Canary, PTB,
# Development, data\canary) -> betterdiscord.asar conserve ; reglages data\stable conserves ; code de sortie 2
# (partiel) ; confirmation en console (OUI / -Yes) ; mutex Local\Wizz-Installer tenu par un AUTRE processus ;
# liens / jonctions (data, racine, plugins.json) ; resources\app avec contenu supplementaire.
# Code de sortie : 0 si tout passe ET si le nombre d'assertions est celui attendu, 1 sinon.
param()

$ErrorActionPreference = 'Stop'

# =====================================================================================
# 0) PROTECTIONS - avant tout chargement du script, avant toute lecture du vrai systeme
# =====================================================================================
$ScriptPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\uninstall-windows.ps1'))
$EnginePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\install-windows.ps1'))
foreach ($pp in @($ScriptPath, $EnginePath)) {
    if (-not (Test-Path -LiteralPath $pp -PathType Leaf)) {
        Write-Host ('FAIL  script introuvable : ' + $pp)
        exit 1
    }
}
# Avant TOUT dot-sourcing ou execution : les scripts doivent porter les marqueurs de securite attendus.
$ScriptText = [IO.File]::ReadAllText($ScriptPath)
$EngineText = [IO.File]::ReadAllText($EnginePath)
foreach ($marker in @('WIZZ_NO_PROCESS', 'WIZZ_LIB_ONLY', 'Get-EnvGuardErrorFromEnv', 'PlanOnly', '.wizz-fake-root')) {
    if (-not $ScriptText.Contains($marker)) {
        Write-Host ('FAIL  le desinstalleur ne contient pas le marqueur de securite "' + $marker + '" : abandon, rien n''a ete execute.')
        exit 1
    }
}
foreach ($marker in @('WIZZ_NO_PROCESS', 'WIZZ_LIB_ONLY', 'Get-EnvGuardErrorFromEnv')) {
    if (-not $EngineText.Contains($marker)) {
        Write-Host ('FAIL  le moteur d''installation ne contient pas le marqueur "' + $marker + '" : abandon, rien n''a ete execute.')
        exit 1
    }
}

# Nettoyage des dossiers wizz-test-* ORPHELINS (plus d'un jour), uniquement dans le TEMP, uniquement ce motif.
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
New-Item -ItemType Directory -Path $FakeLocal, $FakeRoam, $FakeTmp, $TrapDir -Force | Out-Null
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

$PsExe = if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { 'powershell.exe' } else { 'powershell' }
$script:Pass = 0; $script:Fail = 0; $script:Skip = 0; $script:Declared = 0; $script:Meta = 0
$PluginText = "/**`n * @name Wizz`n */`nconsole.log('wizz test');`n"
$OrigAsarSize = ('ORIGINAL-ASAR-' * 300).Length

# =====================================================================================
# Temoin de non-contamination (LECTURE SEULE du vrai systeme)
# =====================================================================================
function Get-RealWitness {
    $sb = New-Object System.Text.StringBuilder
    $rl = [Environment]::GetFolderPath('LocalApplicationData')   # vrai dossier (API OS, pas la variable factice)
    $ra = [Environment]::GetFolderPath('ApplicationData')
    $disc = Join-Path $rl 'Discord'
    if (Test-Path -LiteralPath $disc -PathType Container) {
        foreach ($d in @(Get-ChildItem -LiteralPath $disc -Directory -Filter 'app-*' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $r0 = Join-Path $d.FullName 'resources'
            [void]$sb.AppendLine('res|' + $d.Name + '|app=' + (Test-Path -LiteralPath (Join-Path $r0 'app')) + '|index.js=' + (Test-Path -LiteralPath (Join-Path $r0 'app\index.js')) + '|asar=' + (Test-Path -LiteralPath (Join-Path $r0 'app.asar')) + '|bdasar=' + (Test-Path -LiteralPath (Join-Path $r0 'betterdiscord.app.asar')))
        }
    } else { [void]$sb.AppendLine('discord-dir-absent') }
    $bdr = Join-Path $ra 'BetterDiscord'
    [void]$sb.AppendLine('bd-root|' + (Test-Path -LiteralPath $bdr))
    $pj = Join-Path $bdr 'data\stable\plugins.json'
    if (Test-Path -LiteralPath $pj -PathType Leaf) {
        $hh = '?'; try { $hh = (Get-FileHash -LiteralPath $pj -Algorithm SHA256).Hash } catch { }
        [void]$sb.AppendLine('plugins.json|' + $hh)
    } else { [void]$sb.AppendLine('plugins.json|absent') }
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

function Write-F([string]$path, [string]$text, [bool]$bom = $false) {
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($bom)))
}
function Hash-Of([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
    return ''
}
# Signature d'un arbre (chemins, tailles, SHA256) ; ne descend jamais dans une jonction.
function Tree-Sig([string]$root) {
    if (-not (Test-Path -LiteralPath $root)) { return 'ABSENT' }
    $lines = New-Object System.Collections.ArrayList
    $base = (Get-Item -LiteralPath $root -Force).FullName.TrimEnd('\')
    $stack = New-Object System.Collections.Stack
    $stack.Push($base)
    while ($stack.Count -gt 0) {
        $d = [string]$stack.Pop()
        foreach ($it in @(Get-ChildItem -LiteralPath $d -Force)) {
            $rel = $it.FullName.Substring($base.Length + 1).ToLowerInvariant()
            $rp = (($it.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
            if ($it.PSIsContainer) {
                $tag = ''; if ($rp) { $tag = '|LINK' }
                [void]$lines.Add($rel + '|DIR' + $tag)
                if (-not $rp) { $stack.Push($it.FullName) }
            } else {
                [void]$lines.Add($rel + '|' + $it.Length + '|' + (Hash-Of $it.FullName))
            }
        }
    }
    return (($lines.ToArray() | Sort-Object) -join "`n")
}
function Test-IsLink([string]$p) {
    $it = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    if ($null -eq $it) { return $false }
    return (($it.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)
}
function New-Junction([string]$link, [string]$target) {
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    & cmd.exe /c mklink /J $link $target 2>&1 | Out-Null
    return (Test-IsLink $link)
}
function Remove-Junction([string]$link) {
    if (Test-IsLink $link) { & cmd.exe /c rmdir $link 2>&1 | Out-Null }
}

function New-Case([string]$name) {
    $c = [pscustomobject]@{ Root = Join-Path $Base $name }
    $c | Add-Member Local (Join-Path $c.Root 'local')
    $c | Add-Member App (Join-Path $c.Root 'appdata')
    $c | Add-Member Pkg (Join-Path $c.Root 'pkg')
    New-Item -ItemType Directory -Path $c.Local, $c.App, $c.Pkg -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $c.Local '.wizz-fake-root'), 'x')
    [IO.File]::WriteAllText((Join-Path $c.App '.wizz-fake-root'), 'x')
    Copy-Item -LiteralPath $ScriptPath -Destination (Join-Path $c.Pkg 'uninstall-windows.ps1')
    return $c
}
# Dossier app-<ver>\resources. mode : 'clean' (app.asar seul) ou 'injected' (betterdiscord.app.asar + app\index.js).
function New-Disc($c, [string]$ver, [string]$mode) {
    $res = Join-Path $c.Local ('Discord\app-' + $ver + '\resources')
    New-Item -ItemType Directory -Path $res -Force | Out-Null
    $asar = ('ASAR-' + $ver + '-') * 300
    if ($mode -eq 'injected') {
        Write-F (Join-Path $res 'betterdiscord.app.asar') $asar
        Write-F (Join-Path $res 'app\index.js') ("// BetterDiscord`nrequire('C:/fake/BetterDiscord/data/betterdiscord.asar');`n")
        Write-F (Join-Path $res 'app\package.json') '{"name":"discord","main":"index.js"}'
    } else {
        Write-F (Join-Path $res 'app.asar') $asar
    }
    return $res
}
# Arbre %APPDATA%\BetterDiscord. Options : NoWizz, WizzConfig, Plugins (noms), Themes (noms), State (texte de plugins.json ; $null = pas de fichier).
function Add-BdData($c, [hashtable]$o = @{}) {
    $bd = Join-Path $c.App 'BetterDiscord'
    New-Item -ItemType Directory -Path (Join-Path $bd 'data\stable'), (Join-Path $bd 'plugins'), (Join-Path $bd 'themes') -Force | Out-Null
    # Structure REELLE : BetterDiscord cree lui-meme data\canary, data\ptb, data\development (vides) pour tous les canaux.
    foreach ($ch in @('canary', 'ptb', 'development')) { New-Item -ItemType Directory -Path (Join-Path $bd ('data\' + $ch)) -Force | Out-Null }
    Write-F (Join-Path $bd 'data\betterdiscord.asar') 'bd-asar-content'
    foreach ($n in @('settings', 'themes', 'misc', 'webpack', 'addon-store')) { Write-F (Join-Path $bd ('data\stable\' + $n + '.json')) '{}' }
    $state = '{"Wizz":true}'
    if ($o.ContainsKey('State')) { $state = $o.State }
    if ($null -ne $state) { Write-F (Join-Path $bd 'data\stable\plugins.json') $state ([bool]$o.StateBom) }
    if (-not $o.NoWizz) { Write-F (Join-Path $bd 'plugins\Wizz.plugin.js') $PluginText }
    if ($o.WizzConfig) { Write-F (Join-Path $bd 'plugins\Wizz.config.json') '{"volume":50}' }
    foreach ($n in @($o.Plugins)) { if ($n) { Write-F (Join-Path $bd ('plugins\' + $n)) ('contenu de ' + $n) } }
    foreach ($n in @($o.Themes)) { if ($n) { Write-F (Join-Path $bd ('themes\' + $n)) ('contenu de ' + $n) } }
    return $bd
}
function New-UpdateExe($c) { [IO.File]::WriteAllText((Join-Path $c.Local 'Discord\Update.exe'), 'x') }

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
# Processus enfant : WIZZ_NO_PROCESS=1 (herite du harnais) -> aucun processus Discord touche.
# $yes = $true (defaut) : ajoute -Yes (pas de confirmation en console) ; $stdin : texte envoye sur l'entree
# standard de l'enfant (reponse a la confirmation), $null = rien n'est envoye.
function Invoke-Uninstall($c, [hashtable]$extra = @{}, [string[]]$scriptArgs = @(), $stdin = $null, [bool]$yes = $true) {
    $vars = @{ WIZZ_LOCALAPPDATA = $c.Local; WIZZ_APPDATA = $c.App; WIZZ_NO_PAUSE = '1'; WIZZ_ALLOW_ADMIN = '1' }
    foreach ($k in @($extra.Keys)) { $vars[$k] = $extra[$k] }
    $allArgs = @($scriptArgs)
    if ($yes) { $allArgs += '-Yes' }
    $old = Set-EnvTemp $vars
    try {
        if ($null -ne $stdin) {
            $out = $stdin | & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $c.Pkg 'uninstall-windows.ps1') @allArgs 2>&1 | Out-String
        } else {
            $out = & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $c.Pkg 'uninstall-windows.ps1') @allArgs 2>&1 | Out-String
        }
        $code = $LASTEXITCODE
    } finally {
        Restore-Env $old
    }
    return [pscustomobject]@{ Code = $code; Out = $out }
}
function No-Trap { return (-not (Test-Path -LiteralPath $TrapMarker)) }

# Autre canal Discord (DiscordCanary, DiscordPTB, DiscordDevelopment) : dossier app-<ver>\resources, injecte (index.js
# qui mentionne BetterDiscord + betterdiscord.app.asar) ou propre (app.asar). Renvoie le chemin de resources.
function Add-Channel($c, [string]$channel, [string]$ver, [bool]$injected) {
    $res = Join-Path $c.Local ($channel + '\app-' + $ver + '\resources')
    New-Item -ItemType Directory -Path $res -Force | Out-Null
    if ($injected) {
        Write-F (Join-Path $res 'betterdiscord.app.asar') 'canal-asar'
        Write-F (Join-Path $res 'app\index.js') "// BetterDiscord`nrequire('C:/fake/BetterDiscord/data/betterdiscord.asar');`n"
    } else {
        Write-F (Join-Path $res 'app.asar') 'canal-propre'
    }
    return $res
}
# Injection de l'installateur officiel de BetterDiscord : modules\discord_desktop_core-1\discord_desktop_core\index.js
# qui mentionne BetterDiscord (casse differente a dessein). Renvoie le chemin de ce index.js.
function Add-OfficialInjection($c, [string]$channel, [string]$ver) {
    $core = Join-Path $c.Local ($channel + '\app-' + $ver + '\modules\discord_desktop_core-1\discord_desktop_core')
    Write-F (Join-Path $core 'index.js') "require('C:/Users/x/AppData/Roaming/BETTERDISCORD/data/betterdiscord.asar');`n"
    return (Join-Path $core 'index.js')
}

# Mutex "Local\Wizz-Installer" tenu par un AUTRE processus (powershell.exe enfant) jusqu'a Stop-MutexHolder.
# State = 'held' si le processus enfant a obtenu le mutex.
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

# Controle par arbre syntaxique : la garde "if ($env:WIZZ_LIB_ONLY -eq '1') { return }" existe au niveau du script,
# toutes les fonctions sont definies AVANT elle, et aucun point d'entree (Invoke-*Main, ShowDialog, New-MainForm,
# exit) ne la precede. Renvoie '' si tout va bien, sinon la raison.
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
        if ($x.Extent.Text -match '(?im)Invoke-(Uninstall)?Main|ShowDialog|New-MainForm|^\s*exit\b') { return 'point d''entree AVANT la garde : ' + $x.Extent.Text.Substring(0, [Math]::Min(60, $x.Extent.Text.Length)) }
    }
    for ($i = $gi + 1; $i -lt $stmts.Count; $i++) {
        if ($stmts[$i] -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return 'fonction definie APRES la garde : ' + $stmts[$i].Name }
    }
    return ''
}

# =====================================================================================
# p) protections effectivement en place
# =====================================================================================
Run-Section 'p' 5 {
    Check 'p) LOCALAPPDATA/APPDATA/TEMP factices (sous le dossier de test) + marqueurs .wizz-fake-root' {
        $env:LOCALAPPDATA.StartsWith($Base) -and $env:APPDATA.StartsWith($Base) -and $env:TEMP.StartsWith($Base) -and
        (Test-Path (Join-Path $FakeLocal '.wizz-fake-root')) -and (Test-Path (Join-Path $FakeRoam '.wizz-fake-root'))
    } { 'LOCALAPPDATA=' + $env:LOCALAPPDATA + ' APPDATA=' + $env:APPDATA }
    Check 'p) WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1 et WIZZ_BDCLI_PATH = stub piege' {
        ($env:WIZZ_NO_PROCESS -eq '1') -and ($env:WIZZ_NO_NETWORK -eq '1') -and ($env:WIZZ_BDCLI_PATH -eq $TrapStub)
    } { 'NO_PROCESS=' + $env:WIZZ_NO_PROCESS + ' NO_NETWORK=' + $env:WIZZ_NO_NETWORK + ' BDCLI=' + $env:WIZZ_BDCLI_PATH }
    Check 'p) proxy .NET du processus = proxy mort 127.0.0.1:9' {
        ([Net.WebRequest]::DefaultWebProxy.GetProxy([uri]'https://github.com')).Authority -eq '127.0.0.1:9'
    } { [string][Net.WebRequest]::DefaultWebProxy.GetProxy([uri]'https://github.com') }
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

# ---- a) syntaxe, ASCII, CRLF, pas de reseau ----
Run-Section 'a' 10 {
    foreach ($f in @($ScriptPath, $PSCommandPath)) {
        $ff = $f
        Check ('a) syntaxe ' + (Split-Path -Leaf $ff)) {
            $errs = $null; $tok = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($ff, [ref]$tok, [ref]$errs)
            $script:LastParseErrs = ($errs | ForEach-Object { $_.Message }) -join '; '
            $errs.Count -eq 0
        } { $script:LastParseErrs }
    }
    $bytes = [IO.File]::ReadAllBytes($ScriptPath)
    Check 'a) uninstall-windows.ps1 ASCII pur' { $bytes.Length -gt 0 -and @($bytes | Where-Object { $_ -gt 127 }).Count -eq 0 } { 'octets non ASCII' }
    Check 'a) uninstall-windows.ps1 en CRLF' { $t = [IO.File]::ReadAllText($ScriptPath); $t.Contains("`r`n") -and ($t -notmatch "[^`r]`n") } { 'fins de ligne non CRLF' }
    Check 'a) desinstaller-windows.bat : CRLF, ASCII, powershell.exe System32, appelle uninstall-windows.ps1, honore WIZZ_NO_PAUSE, propage le code' {
        $b = Join-Path (Split-Path -Parent $ScriptPath) 'desinstaller-windows.bat'
        $by = [IO.File]::ReadAllBytes($b); $t = [IO.File]::ReadAllText($b)
        ($by.Length -gt 0) -and (@($by | Where-Object { $_ -gt 127 }).Count -eq 0) -and $t.Contains("`r`n") -and ($t -notmatch "[^`r]`n") -and
        $t.Contains('System32\WindowsPowerShell\v1.0\powershell.exe') -and $t.Contains('uninstall-windows.ps1') -and $t.Contains('WIZZ_NO_PAUSE') -and $t.Contains('exit /b %RC%')
    } { '.bat non conforme' }
    Check 'a) aucun acces reseau ni bdcli dans le desinstalleur (ni Invoke-WebRequest, WebClient, BitsTransfer, Expand-Archive, WIZZ_BDCLI_PATH)' {
        $bad = @('Invoke-WebRequest', 'Invoke-RestMethod', 'WebClient', 'HttpClient', 'Start-BitsTransfer', 'Expand-Archive', 'WIZZ_BDCLI_PATH', 'bdcli.exe') | Where-Object { $ScriptText.Contains($_) }
        @($bad).Count -eq 0
    } { 'present' }
    $goodSample = "function F { 1 }`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`nInvoke-Main`nexit 0`n"
    $badSample1 = "function F { 1 }`n`$code = Invoke-Main`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`nexit 0`n"
    $badSample2 = "function F { 1 }`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`nfunction G { 2 }`nexit 0`n"
    $badSample3 = "function F { 1 }`nexit 3`nif (`$env:WIZZ_LIB_ONLY -eq '1') { return }`n"
    Check 'a) detecteur de l ordre WIZZ_LIB_ONLY : accepte un exemple correct, refuse point d entree avant la garde (Invoke-Main, exit), fonction apres la garde, et l absence de garde' {
        ((Test-LibOnlyOrder $goodSample) -eq '') -and ((Test-LibOnlyOrder $badSample1) -ne '') -and ((Test-LibOnlyOrder $badSample2) -ne '') -and ((Test-LibOnlyOrder $badSample3) -ne '') -and ((Test-LibOnlyOrder "function F { 1 }`nexit 0`n") -ne '')
    } { 'detecteur incorrect' }
    Check 'a) uninstall-windows.ps1 : le return de WIZZ_LIB_ONLY precede le point d entree et suit toutes les fonctions (arbre syntaxique)' { (Test-LibOnlyOrder $ScriptText) -eq '' } { Test-LibOnlyOrder $ScriptText }
    Check 'a) install-windows.ps1 : le return de WIZZ_LIB_ONLY precede le point d entree et suit toutes les fonctions (arbre syntaxique)' { (Test-LibOnlyOrder $EngineText) -eq '' } { Test-LibOnlyOrder $EngineText }
    Check 'a) uninstall-windows.ps1 : parametres -PlanOnly et -Yes, mutex Local\Wizz-Installer, confirmation "OUI" par Read-Host ; install-windows.ps1 : meme mutex' {
        $ScriptText.Contains('param([switch]$PlanOnly, [switch]$Yes)') -and $ScriptText.Contains("'Local\Wizz-Installer'") -and $ScriptText.Contains('Read-Host') -and $ScriptText.Contains("'OUI'") -and $EngineText.Contains("'Local\Wizz-Installer'")
    } { 'parametre, mutex ou confirmation absents' }
}

# ---- g) garde-fous ----
Run-Section 'g' 14 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $RL = 'C:\Users\Reel\AppData\Local'; $RA = 'C:\Users\Reel\AppData\Roaming'
    $q = Join-Path $Base 'g'
    $gL = Join-Path $q 'L'; $gA = Join-Path $q 'A'; $gN = Join-Path $q 'N'; $gD = Join-Path $q 'D'
    New-Item -ItemType Directory -Path $gL, $gA, $gN, $gD -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $gL '.wizz-fake-root'), 'x')
    [IO.File]::WriteAllText((Join-Path $gA '.wizz-fake-root'), 'x')
    New-Item -ItemType Directory -Path (Join-Path $gD '.wizz-fake-root') -Force | Out-Null   # marqueur = DOSSIER : invalide
    # Table de cas : la meme est jouee avec le garde-fou du MOTEUR (portee isolee) et avec celui du desinstalleur.
    $cases = @(
        @($gL, ''), @('', $gA), @($gL, $gA), @($gN, $gA), @($gL, $gN), @($gD, $gA),
        @('c:\users\reel\appdata\LOCAL\', $gA), @($gL, 'C:\Users\Reel\AppData\Roaming'), @('', '')
    )
    $fb = Join-Path $q 'bdcli.cmd'
    $engineRes = & {
        $oo = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
        try { . $EnginePath } finally { Restore-Env $oo }
        $out = @()
        foreach ($cs in $cases) {
            $b = $fb; if ((-not $cs[0]) -and (-not $cs[1])) { $b = '' }
            $out += [string](Get-EnvGuardError $cs[0] $cs[1] $b $RL $RA)
        }
        $adm = Test-IsAdmin
        return @{ Res = $out; Admin = $adm }
    }
    $ownRes = @()
    foreach ($cs in $cases) { $ownRes += [string](Get-EnvGuardError $cs[0] $cs[1] $RL $RA) }
    $e1 = $ownRes[0]; $e2 = $ownRes[1]; $e3 = $ownRes[2]; $e4 = $ownRes[3]; $e5 = $ownRes[4]; $e6 = $ownRes[5]; $e7 = $ownRes[6]; $e8 = $ownRes[7]; $e9 = $ownRes[8]
    Check 'g) seulement WIZZ_LOCALAPPDATA -> refus (ENSEMBLE)' { $e1 -match 'ENSEMBLE' } { $e1 }
    Check 'g) seulement WIZZ_APPDATA -> refus (ENSEMBLE)' { $e2 -match 'ENSEMBLE' } { $e2 }
    Check 'g) paire factice avec marqueurs -> accepte' { $e3 -eq '' } { $e3 }
    Check 'g) aucune variable WIZZ_* (usage normal) -> accepte' { $e9 -eq '' } { $e9 }
    Check 'g) WIZZ_LOCALAPPDATA = vrai LOCALAPPDATA (casse / slash final differents) -> refus VRAI' { $e7 -match 'VRAI' } { $e7 }
    Check 'g) WIZZ_APPDATA = vrai APPDATA -> refus VRAI' { $e8 -match 'VRAI' } { $e8 }
    Check 'g) WIZZ_LOCALAPPDATA sans marqueur .wizz-fake-root -> refus (liste blanche)' { $e4 -match 'marqueur' } { $e4 }
    Check 'g) WIZZ_APPDATA sans marqueur .wizz-fake-root -> refus (liste blanche)' { $e5 -match 'marqueur' } { $e5 }
    Check 'g) marqueur qui est un DOSSIER (pas un fichier) -> refus' { $e6 -match 'marqueur' } { $e6 }
    Check 'g) Get-EnvGuardError : memes resultats que celui du moteur d''installation sur les 9 cas ; Test-IsAdmin : meme valeur (booleen)' {
        (($ownRes -join '||') -eq ($engineRes.Res -join '||')) -and ((Test-IsAdmin) -is [bool]) -and ((Test-IsAdmin) -eq $engineRes.Admin)
    } { 'moteur : ' + ($engineRes.Res -join ' || ') + ' / desinstalleur : ' + ($ownRes -join ' || ') }
    # Executions reelles (processus enfants) : refus immediat, code 1, arbre intact, stub piege jamais appele.
    $c = New-Case 'g-guard'
    $null = New-Disc $c '1.0.9' 'injected'; $null = Add-BdData $c
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r1 = Invoke-Uninstall $c @{ WIZZ_APPDATA = $null }
    $r2 = Invoke-Uninstall $c @{ WIZZ_LOCALAPPDATA = $gN }
    Check 'g) enfant : WIZZ_LOCALAPPDATA sans WIZZ_APPDATA -> code 1 et message ENSEMBLE' { ($r1.Code -eq 1) -and ($r1.Out -match 'ENSEMBLE') } { 'code=' + $r1.Code + ' ' + $r1.Out }
    Check 'g) enfant : WIZZ_LOCALAPPDATA sans marqueur -> code 1 et message marqueur' { ($r2.Code -eq 1) -and ($r2.Out -match 'marqueur') } { 'code=' + $r2.Code + ' ' + $r2.Out }
    Check 'g) enfants refuses : arbre factice INCHANGE (rien touche) et stub piege jamais appele' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) -and (No-Trap) } { 'arbre modifie ou piege appele' }
    $c0 = New-Case 'g-nowizzvars'
    $r3 = Invoke-Uninstall $c0 @{ WIZZ_LOCALAPPDATA = $null; WIZZ_APPDATA = $null }
    Check 'g) enfant sans variables WIZZ_* : utilise le %LOCALAPPDATA% factice du harnais ; WIZZ_BDCLI_PATH ignore -> code 0, rien a desinstaller, piege non appele' {
        ($r3.Code -eq 0) -and ($r3.Out -match 'Rien a desinstaller') -and (No-Trap)
    } { 'code=' + $r3.Code + ' ' + $r3.Out }
}

# ---- b) Discord absent ----
Run-Section 'b' 3 {
    $c = New-Case 'b-no-discord'
    $r = Invoke-Uninstall $c
    Check 'b) Discord absent et pas de Wizz -> code 0, "Rien a desinstaller"' { ($r.Code -eq 0) -and ($r.Out -match 'Rien a desinstaller') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'b) Discord absent : mention "introuvable", rien cree' { ($r.Out -match 'introuvable') -and (-not (Test-Path (Join-Path $c.App 'BetterDiscord'))) } { $r.Out }
    $c = New-Case 'b-no-discord-wizz'
    $null = Add-BdData $c
    $r = Invoke-Uninstall $c
    Check 'b) Discord absent mais Wizz + donnees BetterDiscord : Wizz et data\betterdiscord.asar retires, code 0, REGLAGES data\stable conserves' {
        ($r.Code -eq 0) -and (-not (Test-Path (Join-Path $c.App 'BetterDiscord\data\betterdiscord.asar'))) -and (-not (Test-Path (Join-Path $c.App 'BetterDiscord\plugins\Wizz.plugin.js'))) -and (Test-Path (Join-Path $c.App 'BetterDiscord\data\stable\settings.json')) -and (No-Trap)
    } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- c) deja propre ----
Run-Section 'c' 3 {
    $c = New-Case 'c-clean'
    $res = New-Disc $c '1.0.9' 'clean'
    $sig0 = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'c) Discord propre, pas de Wizz -> code 0 et "Rien a desinstaller"' { ($r.Code -eq 0) -and ($r.Out -match 'Rien a desinstaller') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'c) arbre Discord inchange (hash)' { (Tree-Sig $c.Local) -eq $sig0 } { 'arbre modifie' }
    Check 'c) le plan indique "propre -> rien a faire"' { $r.Out -match 'propre -> rien a faire' } { $r.Out }
}

# ---- d) desinstallation complete + idempotence ----
Run-Section 'd' 10 {
    $c = New-Case 'd-full'
    $res = New-Disc $c '1.0.9' 'injected'
    $bdAsar = Join-Path $res 'betterdiscord.app.asar'
    $h0 = Hash-Of $bdAsar; $s0 = (Get-Item $bdAsar).Length
    $bd = Add-BdData $c @{ WizzConfig = $true; State = '{"Wizz":true,"Ancienne":true}' }
    $hSet = @('settings', 'misc', 'webpack', 'addon-store', 'themes') | ForEach-Object { Hash-Of (Join-Path $bd ('data\stable\' + $_ + '.json')) }
    $r = Invoke-Uninstall $c
    $appAsar = Join-Path $res 'app.asar'
    Check 'd) code 0' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'd) app.asar restaure : meme SHA256 et meme taille que l ancien betterdiscord.app.asar' { ((Hash-Of $appAsar) -eq $h0) -and ((Get-Item $appAsar).Length -eq $s0) } { 'hash=' + (Hash-Of $appAsar) }
    Check 'd) betterdiscord.app.asar et resources\app supprimes, aucun residu app.wizz-old-*' {
        (-not (Test-Path $bdAsar)) -and (-not (Test-Path (Join-Path $res 'app'))) -and (@(Get-ChildItem -LiteralPath $res -Force | Where-Object { $_.Name -like 'app*' -and $_.Name -ne 'app.asar' }).Count -eq 0)
    } { (Get-ChildItem -LiteralPath $res -Force | ForEach-Object { $_.Name }) -join ',' }
    Check 'd) Wizz.plugin.js et Wizz.config.json retires' { (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js'))) -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.config.json'))) } { 'reste' }
    Check 'd) data\betterdiscord.asar supprime, plugins\ et themes\ vides retires, REGLAGES data\stable\*.json conserves (SHA256 identiques), racine BetterDiscord conservee' {
        (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and (-not (Test-Path (Join-Path $bd 'plugins'))) -and (-not (Test-Path (Join-Path $bd 'themes'))) -and (Test-Path $bd) -and
        ((@('settings', 'misc', 'webpack', 'addon-store', 'themes') | ForEach-Object { Hash-Of (Join-Path $bd ('data\stable\' + $_ + '.json')) }) -join ',') -eq ($hSet -join ',')
    } { (Get-ChildItem -LiteralPath $bd -Recurse -Force | ForEach-Object { $_.FullName }) -join ' ; ' }
    Check 'd) message "Tes reglages BetterDiscord sont conserves dans <data\stable>"' { $r.Out -match ('Tes reglages BetterDiscord sont conserves dans ' + [regex]::Escape((Join-Path $bd 'data\stable'))) } { $r.Out }
    Check 'd) bilan : "Ce qui a ete retire" / "Ce qui a ete conserve" / Termine' { ($r.Out -match 'Ce qui a ete retire') -and ($r.Out -match 'Ce qui a ete conserve') -and ($r.Out -match '=== Termine') } { $r.Out }
    Check 'd) stub piege jamais appele' { No-Trap } { 'piege appele' }
    $sig1 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r2 = Invoke-Uninstall $c
    Check 'd) 2e execution (idempotence) -> code 0 et "Rien a desinstaller"' { ($r2.Code -eq 0) -and ($r2.Out -match 'Rien a desinstaller') } { 'code=' + $r2.Code + ' ' + $r2.Out }
    Check 'd) 2e execution : aucune modification' { ((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig1 } { 'arbre modifie' }
}

# ---- e) autres plugins / themes / plugins.json utilisateur : TOUT conserve ----
Run-Section 'e' 15 {
    $c = New-Case 'e1-others'
    $res = New-Disc $c '1.0.9' 'injected'
    $h0 = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $bd = Add-BdData $c @{ Plugins = @('Utilisateur.plugin.js', 'Utilisateur.config.json'); Themes = @('Mien.theme.css'); State = '{"Utilisateur":true,"Eteint":false}' }
    $files = @('plugins\Utilisateur.plugin.js', 'plugins\Utilisateur.config.json', 'themes\Mien.theme.css')
    $hUser = @($files | ForEach-Object { Hash-Of (Join-Path $bd $_) }) -join ','
    $hJson = Hash-Of (Join-Path $bd 'data\stable\plugins.json')
    $hData = (Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) + (Hash-Of (Join-Path $bd 'data\stable\settings.json'))
    $r = Invoke-Uninstall $c
    Check 'e) code 0' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'e) injection retiree : app.asar restaure (meme SHA256)' { (Hash-Of (Join-Path $res 'app.asar')) -eq $h0 } { 'hash=' + (Hash-Of (Join-Path $res 'app.asar')) }
    Check 'e) betterdiscord.app.asar et resources\app supprimes' { (-not (Test-Path (Join-Path $res 'betterdiscord.app.asar'))) -and (-not (Test-Path (Join-Path $res 'app'))) } { 'reste' }
    Check 'e) Wizz.plugin.js retire' { -not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')) } { 'present' }
    Check 'e) plugin, reglages du plugin et theme de l utilisateur : SHA256 identiques' { (@($files | ForEach-Object { Hash-Of (Join-Path $bd $_) }) -join ',') -eq $hUser } { 'modifie' }
    Check 'e) plugins.json utilisateur (sans cle Wizz) : SHA256 identique, jamais reecrit' { (Hash-Of (Join-Path $bd 'data\stable\plugins.json')) -eq $hJson } { 'modifie' }
    Check 'e) donnees de BetterDiscord conservees (betterdiscord.asar et settings.json identiques)' { ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) + (Hash-Of (Join-Path $bd 'data\stable\settings.json'))) -eq $hData } { 'modifie ou supprime' }
    Check 'e) message "Tes autres plugins et themes sont conserves dans <chemin>"' { $r.Out -match ('Tes autres plugins et themes sont conserves dans ' + [regex]::Escape($bd)) } { $r.Out }
    Check 'e) les autres plugins / themes sont nommes dans l avertissement' { ($r.Out -match 'Utilisateur\.plugin\.js') -and ($r.Out -match 'Mien\.theme\.css') } { $r.Out }
    $sig1 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r2 = Invoke-Uninstall $c
    Check 'e) 2e execution -> code 0 et "Rien a desinstaller"' { ($r2.Code -eq 0) -and ($r2.Out -match 'Rien a desinstaller') } { 'code=' + $r2.Code + ' ' + $r2.Out }
    Check 'e) 2e execution : aucune modification' { ((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig1 } { 'arbre modifie' }

    # e2 : plugins.json avec BOM et cle "wizz" (autre casse) parmi d'autres cles : seule la cle Wizz disparait.
    $c = New-Case 'e2-state'
    $null = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c @{ Plugins = @('Utilisateur.plugin.js'); State = '{"wizz":false,"Utilisateur":true,"Eteint":false,"n":3,"Obj":{"a":[1,2]}}'; StateBom = $true }
    $hp = Hash-Of (Join-Path $bd 'plugins\Utilisateur.plugin.js')
    $r = Invoke-Uninstall $c
    $sf = Join-Path $bd 'data\stable\plugins.json'
    $j = $null; try { $j = [IO.File]::ReadAllText($sf).TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { }
    Check 'e) plugins.json (BOM, cle "wizz") : cle retiree, autres cles INTACTES (Utilisateur, Eteint, n, Obj.a)' {
        ($r.Code -eq 0) -and $j -and (@($j.PSObject.Properties.Name | Where-Object { $_ -ieq 'wizz' }).Count -eq 0) -and ($j.Utilisateur -eq $true) -and ($j.Eteint -eq $false) -and ($j.n -eq 3) -and (@($j.Obj.a).Count -eq 2) -and ($j.Obj.a[0] -eq 1) -and ($j.Obj.a[1] -eq 2)
    } { 'code=' + $r.Code + ' json=' + [IO.File]::ReadAllText($sf) + ' out=' + $r.Out }
    Check 'e) plugins.json reecrit SANS BOM, aucun fichier temporaire .wizz-tmp laisse' {
        $b = [IO.File]::ReadAllBytes($sf)
        ($b.Length -gt 0) -and (-not ($b[0] -eq 0xEF)) -and (@(Get-ChildItem -LiteralPath (Split-Path -Parent $sf) -Force | Where-Object { $_.Name -like '*wizz-tmp*' }).Count -eq 0)
    } { 'BOM ou tmp present' }
    Check 'e) plugin utilisateur intact (SHA256)' { (Hash-Of (Join-Path $bd 'plugins\Utilisateur.plugin.js')) -eq $hp } { 'modifie' }
    Check 'e) message "Cle Wizz retiree"' { $r.Out -match 'Cle "Wizz" retiree' } { $r.Out }
}

# ---- f) plusieurs app-* ----
Run-Section 'f' 6 {
    $c = New-Case 'f-multi'
    $r8 = New-Disc $c '1.0.8' 'injected'
    $r9 = New-Disc $c '1.0.9' 'clean'
    $r10 = New-Disc $c '1.0.10' 'clean'
    $h8 = Hash-Of (Join-Path $r8 'betterdiscord.app.asar')
    # dossiers dont le nom ne correspond pas a app-X.Y.Z : ignores, jamais touches
    $foo = New-Disc $c 'foo' 'injected'
    $one = New-Disc $c '1' 'injected'
    $sig9 = Tree-Sig (Split-Path -Parent $r9); $sig10 = Tree-Sig (Split-Path -Parent $r10)
    $sigIgn = (Tree-Sig (Split-Path -Parent $foo)) + (Tree-Sig (Split-Path -Parent $one))
    $null = Add-BdData $c
    $r = Invoke-Uninstall $c
    Check 'f) code 0 (un app-* injecte, deux propres)' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'f) app-1.0.8 (injecte, ancien) restaure : app.asar au meme SHA256' { ((Hash-Of (Join-Path $r8 'app.asar')) -eq $h8) -and (-not (Test-Path (Join-Path $r8 'app'))) } { 'hash=' + (Hash-Of (Join-Path $r8 'app.asar')) }
    Check 'f) app-1.0.9 (propre) et app-1.0.10 (recent, non injecte) : arbres inchanges' { ((Tree-Sig (Split-Path -Parent $r9)) -eq $sig9) -and ((Tree-Sig (Split-Path -Parent $r10)) -eq $sig10) } { 'modifie' }
    Check 'f) le plan examine TOUS les app-* (1.0.8, 1.0.9, 1.0.10)' { ($r.Out -match 'app-1\.0\.8') -and ($r.Out -match 'app-1\.0\.9') -and ($r.Out -match 'app-1\.0\.10') } { $r.Out }
    Check 'f) dossiers app-foo et app-1 (nom invalide) ignores et intacts' { ((Tree-Sig (Split-Path -Parent $foo)) + (Tree-Sig (Split-Path -Parent $one))) -eq $sigIgn } { 'modifie' }
    $c = New-Case 'f-two'
    $ra = New-Disc $c '1.0.9' 'injected'; $rb = New-Disc $c '1.0.10' 'injected'
    $ha = Hash-Of (Join-Path $ra 'betterdiscord.app.asar'); $hb = Hash-Of (Join-Path $rb 'betterdiscord.app.asar')
    $null = Add-BdData $c
    $r = Invoke-Uninstall $c
    Check 'f) deux app-* injectes (Discord mis a jour) : les DEUX sont restaures, code 0' {
        ($r.Code -eq 0) -and ((Hash-Of (Join-Path $ra 'app.asar')) -eq $ha) -and ((Hash-Of (Join-Path $rb 'app.asar')) -eq $hb) -and (-not (Test-Path (Join-Path $ra 'app'))) -and (-not (Test-Path (Join-Path $rb 'app')))
    } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- h) etat inconnu / liens : RIEN n'est touche ----
Run-Section 'h' 12 {
    # h1 : app.asar ET betterdiscord.app.asar (et app\)
    $c = New-Case 'h1-both'
    $res = New-Disc $c '1.0.9' 'injected'
    Write-F (Join-Path $res 'app.asar') 'AUTRE ASAR'
    $bd = Add-BdData $c
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) app.asar ET betterdiscord.app.asar : code 2 (partiel : rien d irreparable mais BetterDiscord peut rester actif)' { ($r.Code -eq 2) -and ($r.Out -match 'Desinstallation partielle') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'h) etat inconnu : tout l arbre Discord est INCHANGE (aucun .asar supprime ou renomme, app\ intact)' { (Tree-Sig $c.Local) -eq $sigD } { 'arbre Discord modifie' }
    Check 'h) etat inconnu signale avec reparation manuelle et chemin complet' { ($r.Out -match 'ETAT INCONNU') -and ($r.Out -match 'Reparation manuelle') -and ($r.Out -match [regex]::Escape($res)) } { $r.Out }
    Check 'h) Wizz est quand meme retire, mais les donnees BetterDiscord sont conservees (une version reste non restauree)' { (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js'))) -and (Test-Path (Join-Path $bd 'data\betterdiscord.asar')) } { 'etat inattendu' }
    # h2 : app\ SANS marqueur BetterDiscord
    $c = New-Case 'h2-nomarker'
    $res = New-Disc $c '1.0.9' 'injected'
    Write-F (Join-Path $res 'app\index.js') "console.log(1);`n"
    $null = Add-BdData $c
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) app\ sans marqueur BetterDiscord : intact, aucun app.asar cree, code 2' { ((Tree-Sig $c.Local) -eq $sigD) -and ($r.Code -eq 2) -and (-not (Test-Path (Join-Path $res 'app.asar'))) } { 'code=' + $r.Code + ' ' + $r.Out }
    # h3 : app.asar + app\ sans betterdiscord.app.asar
    $c = New-Case 'h3-app-and-asar'
    $res = New-Disc $c '1.0.9' 'clean'
    Write-F (Join-Path $res 'app\index.js') "// BetterDiscord`n"
    $null = Add-BdData $c
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) app.asar + app\ sans betterdiscord.app.asar : intact, code 2' { ((Tree-Sig $c.Local) -eq $sigD) -and ($r.Code -eq 2) } { 'code=' + $r.Code + ' ' + $r.Out }
    # h4 : betterdiscord.app.asar absent mais app\index.js present
    $c = New-Case 'h4-no-bdasar'
    $res = New-Disc $c '1.0.9' 'injected'
    Remove-Item -LiteralPath (Join-Path $res 'betterdiscord.app.asar') -Force
    $null = Add-BdData $c
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) betterdiscord.app.asar absent mais app\index.js present : intact (aucun app.asar fabrique), code 2' { ((Tree-Sig $c.Local) -eq $sigD) -and ($r.Code -eq 2) } { 'code=' + $r.Code + ' ' + $r.Out }
    # h5 : uniquement un etat inconnu (rien d autre a faire)
    $c = New-Case 'h5-only-unknown'
    $res = New-Disc $c '1.0.9' 'injected'
    Write-F (Join-Path $res 'app.asar') 'AUTRE ASAR'
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) uniquement un etat inconnu : code 2 (jamais 0), "Rien n a pu etre desinstalle", "Desinstallation partielle", reste a faire a la main, JAMAIS "deja dans son etat d origine", rien modifie' {
        ($r.Code -eq 2) -and ($r.Out -match 'Rien n.a pu etre desinstalle') -and ($r.Out -match 'Desinstallation partielle') -and ($r.Out -match 'reste a faire a la main') -and ($r.Out -notmatch 'deja dans son etat') -and ($r.Out -notmatch 'Rien a desinstaller') -and ((Tree-Sig $c.Local) -eq $sigD)
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # h6 : resources\app est une JONCTION vers un dossier factice qui ressemble a une injection
    $c = New-Case 'h6-junction-app'
    $res = New-Disc $c '1.0.9' 'injected'
    Remove-Item -LiteralPath (Join-Path $res 'app') -Recurse -Force
    $decoy = Join-Path $c.Root 'decoy-app'
    Write-F (Join-Path $decoy 'index.js') "// BetterDiscord`n"
    $okJ = New-Junction (Join-Path $res 'app') $decoy
    try {
        if (-not $okJ) { Skip 'h) resources\app = jonction : cible intacte, jonction conservee' 'mklink /J indisponible' }
        else {
            $null = Add-BdData $c
            $sigDecoy = Tree-Sig $decoy; $hb = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
            $r = Invoke-Uninstall $c
            Check 'h) resources\app = jonction : cible factice intacte, jonction toujours la, betterdiscord.app.asar intact, avertissement lien/jonction, code 2' {
                ((Tree-Sig $decoy) -eq $sigDecoy) -and (Test-IsLink (Join-Path $res 'app')) -and ((Hash-Of (Join-Path $res 'betterdiscord.app.asar')) -eq $hb) -and ($r.Out -match 'lien|jonction') -and ($r.Code -eq 2)
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction (Join-Path $res 'app') }

    # h7 : app\ reel contenant une jonction
    $c = New-Case 'h7-junction-inside'
    $res = New-Disc $c '1.0.9' 'injected'
    $decoy2 = Join-Path $c.Root 'decoy-inside'
    Write-F (Join-Path $decoy2 'precieux.txt') 'a conserver'
    $okJ = New-Junction (Join-Path $res 'app\sub') $decoy2
    try {
        if (-not $okJ) { Skip 'h) jonction DANS resources\app : rien supprime' 'mklink /J indisponible' }
        else {
            $null = Add-BdData $c
            $r = Invoke-Uninstall $c
            Check 'h) jonction DANS resources\app : cible intacte (precieux.txt), app\ non supprime, code 2' {
                (Test-Path (Join-Path $decoy2 'precieux.txt')) -and (Test-Path (Join-Path $res 'app\index.js')) -and ($r.Code -eq 2)
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction (Join-Path $res 'app\sub') }

    # h8 : app-1.0.9 lui-meme est une jonction
    $c = New-Case 'h8-junction-appdir'
    $real = Join-Path $c.Root 'decoy-appdir'
    New-Item -ItemType Directory -Path (Join-Path $real 'resources\app') -Force | Out-Null
    Write-F (Join-Path $real 'resources\betterdiscord.app.asar') 'asar'
    Write-F (Join-Path $real 'resources\app\index.js') "// BetterDiscord`n"
    New-Item -ItemType Directory -Path (Join-Path $c.Local 'Discord') -Force | Out-Null
    $okJ = New-Junction (Join-Path $c.Local 'Discord\app-1.0.9') $real
    try {
        if (-not $okJ) { Skip 'h) app-1.0.9 = jonction : cible intacte' 'mklink /J indisponible' }
        else {
            $sigReal = Tree-Sig $real
            $r = Invoke-Uninstall $c
            Check 'h) app-1.0.9 = jonction : cible intacte (injection non touchee), code 2' { ((Tree-Sig $real) -eq $sigReal) -and ($r.Code -eq 2) } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction (Join-Path $c.Local 'Discord\app-1.0.9') }

    # h9 : resources\app avec un fichier SUPPLEMENTAIRE (liste blanche exacte index.js + package.json) -> etat inconnu, rien supprime
    $c = New-Case 'h9-extra-file'
    $res = New-Disc $c '1.0.9' 'injected'
    Write-F (Join-Path $res 'app\extra.txt') 'a conserver'
    $null = Add-BdData $c
    $sigD = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'h) resources\app avec un fichier en plus (extra.txt) : ETAT INCONNU, tout l arbre Discord inchange (rien supprime), code 2, raison "index.js et package.json"' {
        ($r.Code -eq 2) -and ($r.Out -match 'ETAT INCONNU') -and ($r.Out -match 'index\.js et package\.json') -and ((Tree-Sig $c.Local) -eq $sigD)
    } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- i) plugins.json : illisible, non objet, verrouille, unitaire ----
Run-Section 'i' 9 {
    foreach ($badJson in @('{ pas du json', '[1,2]', 'null', '"x"')) {
        $bj = $badJson
        $c = New-Case ('i-bad-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $res = New-Disc $c '1.0.9' 'injected'
        $bd = Add-BdData $c @{ Plugins = @('Autre.plugin.js'); State = $bj }
        $r = Invoke-Uninstall $c
        Check ('i) plugins.json illisible / non objet (' + $bj + ') : fichier intact, avertissement, Wizz retire, code 0') {
            ([IO.File]::ReadAllText((Join-Path $bd 'data\stable\plugins.json')) -eq $bj) -and ($r.Code -eq 0) -and ($r.Out -match 'illisible') -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')))
        } { 'code=' + $r.Code + ' json=' + [IO.File]::ReadAllText((Join-Path $bd 'data\stable\plugins.json')) + ' ' + $r.Out }
    }
    # fichier verrouille : ouvert sans partage pendant l'execution du processus enfant
    $c = New-Case 'i-locked'
    $null = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c @{ Plugins = @('Autre.plugin.js'); State = '{"Wizz":true,"Autre":true}' }
    $sf = Join-Path $bd 'data\stable\plugins.json'
    $orig = [IO.File]::ReadAllText($sf)
    $fs = [IO.File]::Open($sf, 'Open', 'Read', 'None')
    $r = $null
    try { $r = Invoke-Uninstall $c } finally { $fs.Close() }
    Check 'i) plugins.json verrouille : code 0, avertissement, Wizz.plugin.js quand meme retire' { ($r.Code -eq 0) -and ($r.Out -match 'ATTENTION') -and ($r.Out -match 'plugins\.json') -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js'))) } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'i) plugins.json verrouille : contenu intact, aucun .wizz-tmp laisse' { ([IO.File]::ReadAllText($sf) -eq $orig) -and (@(Get-ChildItem -LiteralPath (Split-Path -Parent $sf) -Force | Where-Object { $_.Name -like '*wizz-tmp*' }).Count -eq 0) } { 'modifie' }
    # cle Wizz seule : le fichier devient {}
    $c = New-Case 'i-onlykey'
    $null = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c @{ Plugins = @('Autre.plugin.js'); State = '{"Wizz":true}' }
    $r = Invoke-Uninstall $c
    $sf = Join-Path $bd 'data\stable\plugins.json'
    $j = $null; try { $j = [IO.File]::ReadAllText($sf) | ConvertFrom-Json } catch { }
    Check 'i) plugins.json ne contenant que la cle Wizz : devient un objet vide valide (fichier conserve)' { ($r.Code -eq 0) -and (Test-Path $sf) -and ($null -ne $j) -and (@($j.PSObject.Properties).Count -eq 0) } { 'json=' + [IO.File]::ReadAllText($sf) + ' ' + $r.Out }
    # unitaire : Remove-PluginStateKey
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $d = Join-Path $Base 'i-unit'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    $f1 = Join-Path $d 'p1.json'; [IO.File]::WriteAllText($f1, '{"A":true}')
    $k1 = Remove-PluginStateKey $f1 'Wizz'
    Check 'i) Remove-PluginStateKey : cle absente -> absent, fichier inchange ; fichier absent -> absent' { ($k1 -eq 'absent') -and ([IO.File]::ReadAllText($f1) -eq '{"A":true}') -and ((Remove-PluginStateKey (Join-Path $d 'nope.json') 'Wizz') -eq 'absent') } { 'k1=' + $k1 }
    $f2 = Join-Path $d 'p2.json'
    $eacute = [string][char]0xE9
    [IO.File]::WriteAllText($f2, ('{"Wizz":true,"Nom":"caf' + $eacute + '","Liste":[1,2,3],"Sous":{"x":{"y":false}}}'), (New-Object Text.UTF8Encoding($false)))
    $k2 = Remove-PluginStateKey $f2 'wizz'
    $j2 = $null; try { $j2 = [IO.File]::ReadAllText($f2) | ConvertFrom-Json } catch { }
    Check 'i) Remove-PluginStateKey : cle (autre casse) retiree, valeurs imbriquees / liste / accent preserves' {
        ($k2 -eq 'removed') -and ($j2.Nom -eq ('caf' + $eacute)) -and (@($j2.Liste).Count -eq 3) -and ($j2.Sous.x.y -eq $false) -and (@($j2.PSObject.Properties.Name | Where-Object { $_ -ieq 'wizz' }).Count -eq 0)
    } { 'k2=' + $k2 + ' ' + [IO.File]::ReadAllText($f2) }
}

# ---- l) dossier plugins = jonction ----
Run-Section 'l' 3 {
    $c = New-Case 'l-junction-plugins'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $realPlugins = Join-Path $c.Root 'decoy-plugins'
    Move-Item -LiteralPath (Join-Path $bd 'plugins') -Destination $realPlugins
    $okJ = New-Junction (Join-Path $bd 'plugins') $realPlugins
    try {
        if (-not $okJ) {
            Skip 'l) plugins = jonction : code 1 et avertissement lien' 'mklink /J indisponible'
            Skip 'l) plugins = jonction : fichier de la cible intact, jonction conservee' 'mklink /J indisponible'
            Skip 'l) plugins = jonction : donnees BetterDiscord conservees' 'mklink /J indisponible'
        } else {
            $hw = Hash-Of (Join-Path $realPlugins 'Wizz.plugin.js')
            $r = Invoke-Uninstall $c
            Check 'l) plugins = jonction : jamais suivie -> echec (code 1) avec message "lien" et reparation manuelle' { ($r.Code -eq 1) -and ($r.Out -match 'lien') -and ($r.Out -match 'ECHEC') } { 'code=' + $r.Code + ' ' + $r.Out }
            Check 'l) plugins = jonction : Wizz.plugin.js de la cible intact, jonction conservee' { ((Hash-Of (Join-Path $realPlugins 'Wizz.plugin.js')) -eq $hw) -and (Test-IsLink (Join-Path $bd 'plugins')) } { 'modifie' }
            Check 'l) plugins = jonction : donnees de BetterDiscord conservees (rien d autre supprime), injection quand meme retiree' { (Test-Path (Join-Path $bd 'data\betterdiscord.asar')) -and (Test-Path (Join-Path $res 'app.asar')) } { 'etat inattendu' }
        }
    } finally { Remove-Junction (Join-Path $bd 'plugins') }
}

# ---- m) -PlanOnly (processus enfant) ----
Run-Section 'm' 3 {
    $c = New-Case 'm-plan'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-BdData $c @{ Plugins = @('Autre.plugin.js') }
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-Uninstall $c @{} @('-PlanOnly')
    Check 'm) -PlanOnly : code 0 et lignes PLAN-INJECTED=1, PLAN-WIZZ=1, PLAN-NOTHING=0, PLAN-OTHERS=Autre.plugin.js' {
        ($r.Code -eq 0) -and ($r.Out -match 'PLAN-INJECTED=1') -and ($r.Out -match 'PLAN-WIZZ=1') -and ($r.Out -match 'PLAN-NOTHING=0') -and ($r.Out -match 'PLAN-OTHERS=Autre\.plugin\.js')
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'm) -PlanOnly : AUCUN effet de bord (arbres Discord et BetterDiscord identiques)' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) -and (No-Trap) } { 'arbre modifie' }
    $c = New-Case 'm-plan-clean'
    $null = New-Disc $c '1.0.9' 'clean'
    $r = Invoke-Uninstall $c @{} @('-PlanOnly')
    Check 'm) -PlanOnly sur Discord propre : PLAN-NOTHING=1 et PLAN-INJECTED=0' { ($r.Code -eq 0) -and ($r.Out -match 'PLAN-NOTHING=1') -and ($r.Out -match 'PLAN-INJECTED=0') } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- k) liens / jonctions : data, racine BetterDiscord, plugins.json ----
Run-Section 'k' 4 {
    # k1 : data\stable\plugins.json est un lien symbolique de fichier
    $c = New-Case 'k1-link-state'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c @{ State = $null }
    $real = Join-Path $c.Root 'real-plugins.json'
    Write-F $real '{"Wizz":true,"Autre":true}'
    $lnk = Join-Path $bd 'data\stable\plugins.json'
    & cmd.exe /c mklink $lnk $real 2>&1 | Out-Null
    if (-not (Test-IsLink $lnk)) {
        Skip 'k) plugins.json = lien symbolique : cible intacte, lien conserve, avertissement' 'mklink (fichier) indisponible'
    } else {
        $hReal = Hash-Of $real
        $r = Invoke-Uninstall $c
        Check 'k) plugins.json = lien symbolique : cible INTACTE (SHA256), lien conserve, aucun .wizz-tmp, avertissement lien/jonction, code 0, Wizz.plugin.js retire' {
            ((Hash-Of $real) -eq $hReal) -and (Test-IsLink $lnk) -and (@(Get-ChildItem -LiteralPath (Split-Path -Parent $lnk) -Force | Where-Object { $_.Name -like '*wizz-tmp*' }).Count -eq 0) -and ($r.Out -match 'plugins\.json non modifie') -and ($r.Out -match 'lien|jonction') -and ($r.Code -eq 0) -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')))
        } { 'code=' + $r.Code + ' ' + $r.Out }
        Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
    }
    # k2 : le dossier data est une JONCTION vers un dossier factice (betterdiscord.asar, reglages, plugins.json avec cle Wizz)
    $c = New-Case 'k2-junction-data'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $realData = Join-Path $c.Root 'decoy-data'
    Move-Item -LiteralPath (Join-Path $bd 'data') -Destination $realData
    $okJ = New-Junction (Join-Path $bd 'data') $realData
    try {
        if (-not $okJ) {
            Skip 'k) data = jonction : cible intacte, jonction conservee' 'mklink /J indisponible'
            Skip 'k) data = jonction : avertissement, Wizz.plugin.js retire, code 0' 'mklink /J indisponible'
        } else {
            $sigDecoy = Tree-Sig $realData
            $r = Invoke-Uninstall $c
            Check 'k) data = jonction : cible (betterdiscord.asar, reglages, plugins.json) INTACTE, jonction toujours la, rien ecrit a travers' {
                ((Tree-Sig $realData) -eq $sigDecoy) -and (Test-IsLink (Join-Path $bd 'data'))
            } { 'cible modifiee ou jonction retiree' }
            Check 'k) data = jonction : avertissement lien/jonction (plugins.json non modifie), Wizz.plugin.js retire, code 0' {
                ($r.Code -eq 0) -and ($r.Out -match 'plugins\.json non modifie') -and ($r.Out -match 'lien|jonction') -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')))
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction (Join-Path $bd 'data') }
    # k3 : la RACINE BetterDiscord est une jonction
    $c = New-Case 'k3-junction-root'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $realBd = Join-Path $c.Root 'decoy-bd'
    Move-Item -LiteralPath $bd -Destination $realBd
    $okJ = New-Junction $bd $realBd
    try {
        if (-not $okJ) { Skip 'k) racine BetterDiscord = jonction : cible intacte, echec signale' 'mklink /J indisponible' }
        else {
            $sigDecoy = Tree-Sig $realBd
            $r = Invoke-Uninstall $c
            Check 'k) racine BetterDiscord = jonction : cible INTACTE (rien supprime ni ecrit), echec (code 1) avec message lien et ECHEC' {
                ((Tree-Sig $realBd) -eq $sigDecoy) -and ($r.Code -eq 1) -and ($r.Out -match 'ECHEC') -and ($r.Out -match 'lien|jonction')
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction $bd }
}

# ---- n) autres injections / utilisations de BetterDiscord : betterdiscord.asar CONSERVE ----
Run-Section 'n' 15 {
    # n1 : injection de l'installateur officiel (desktop_core) EN PLUS de la notre
    $c = New-Case 'n1-official'
    $res = New-Disc $c '1.0.9' 'injected'
    $h0 = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $core = Add-OfficialInjection $c 'Discord' '1.0.9'
    $bd = Add-BdData $c
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $hSet = (Hash-Of (Join-Path $bd 'data\stable\settings.json')) + (Hash-Of (Join-Path $bd 'data\stable\misc.json'))
    $modDir = Join-Path $c.Local 'Discord\app-1.0.9\modules'
    $sigMod = Tree-Sig $modDir
    $r = Invoke-Uninstall $c
    Check 'n) installateur officiel (desktop_core, "BETTERDISCORD" en majuscules) : code 2, "Desinstallation partielle", "reste a faire a la main", chemin de discord_desktop_core nomme' {
        ($r.Code -eq 2) -and ($r.Out -match 'Desinstallation partielle') -and ($r.Out -match 'reste a faire a la main') -and ($r.Out -match 'discord_desktop_core')
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'n) installateur officiel : data\betterdiscord.asar CONSERVE (SHA256), reglages data\stable conserves, racine BetterDiscord et modules\ de Discord intacts' {
        ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar) -and (((Hash-Of (Join-Path $bd 'data\stable\settings.json')) + (Hash-Of (Join-Path $bd 'data\stable\misc.json'))) -eq $hSet) -and (Test-Path $bd) -and ((Tree-Sig $modDir) -eq $sigMod)
    } { 'asar ou reglages modifies' }
    Check 'n) installateur officiel : notre propre injection est quand meme restauree (app.asar au meme SHA256, app\ supprime) et Wizz.plugin.js retire' {
        ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) -and (-not (Test-Path (Join-Path $res 'app'))) -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')))
    } { 'etat inattendu' }

    # n2 : DiscordCanary avec injection (resources\app\index.js)
    $c = New-Case 'n2-canary'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-Channel $c 'DiscordCanary' '1.0.0' $true
    $bd = Add-BdData $c
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $sigCan = Tree-Sig (Join-Path $c.Local 'DiscordCanary')
    $r = Invoke-Uninstall $c
    Check 'n) DiscordCanary avec injection : code 2, DiscordCanary nomme dans le reste a faire, arbre Canary intact (jamais touche)' {
        ($r.Code -eq 2) -and ($r.Out -match 'reste a faire a la main') -and ($r.Out -match 'DiscordCanary') -and ((Tree-Sig (Join-Path $c.Local 'DiscordCanary')) -eq $sigCan)
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'n) DiscordCanary avec injection : data\betterdiscord.asar conserve (SHA256), reglages conserves, notre Discord restaure' {
        ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar) -and (Test-Path (Join-Path $bd 'data\stable\settings.json')) -and (Test-Path (Join-Path $res 'app.asar'))
    } { 'asar supprime ou restauration absente' }

    # n3 : data\canary present (autre canal de BetterDiscord)
    $c = New-Case 'n3-data-canary'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    Write-F (Join-Path $bd 'data\canary\settings.json') '{"c":1}'
    Write-F (Join-Path $bd 'data\canary\plugins.json') '{"X":true}'
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $sigCanData = Tree-Sig (Join-Path $bd 'data\canary')
    $r = Invoke-Uninstall $c
    Check 'n) data\canary present : code 2, betterdiscord.asar conserve (SHA256), data\canary intact, dossier nomme dans le reste a faire' {
        ($r.Code -eq 2) -and ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar) -and ((Tree-Sig (Join-Path $bd 'data\canary')) -eq $sigCanData) -and ($r.Out -match 'data\\canary')
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # n4 : DiscordCanary present SANS injection et sans data\canary : n'empeche pas le nettoyage
    $c = New-Case 'n4-canary-clean'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-Channel $c 'DiscordCanary' '1.0.0' $false
    $bd = Add-BdData $c
    $sigCan = Tree-Sig (Join-Path $c.Local 'DiscordCanary')
    $r = Invoke-Uninstall $c
    Check 'n) DiscordCanary propre (aucune injection) : code 0, data\betterdiscord.asar supprime, reglages conserves, arbre Canary intact' {
        ($r.Code -eq 0) -and (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and (Test-Path (Join-Path $bd 'data\stable\settings.json')) -and ((Tree-Sig (Join-Path $c.Local 'DiscordCanary')) -eq $sigCan)
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # n5 : le PLAN (-PlanOnly) affiche les detections, sans effet de bord
    $c = New-Case 'n5-plan'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-OfficialInjection $c 'Discord' '1.0.9'
    $null = Add-Channel $c 'DiscordCanary' '1.0.0' $true
    $bd = Add-BdData $c
    Write-F (Join-Path $bd 'data\canary\x.json') '{}'
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-Uninstall $c @{} @('-PlanOnly')
    Check 'n) -PlanOnly : affiche les 3 detections (desktop_core, DiscordCanary, data\canary), avertissement CONSERVES, PLAN-OTHERUSE=3, code 0' {
        ($r.Code -eq 0) -and ($r.Out -match 'PLAN-OTHERUSE=3') -and ($r.Out -match 'discord_desktop_core') -and ($r.Out -match 'DiscordCanary') -and ($r.Out -match 'data\\canary') -and ($r.Out -match 'CONSERVES') -and ($r.Out -match 'Autres installations')
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'n) -PlanOnly avec detections : AUCUN effet de bord (arbres Discord et BetterDiscord identiques), piege non appele' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) -and (No-Trap) } { 'arbre modifie' }

    # n6 : DiscordPTB (desktop_core) et DiscordDevelopment (resources\app)
    $c = New-Case 'n6-ptb-dev'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-OfficialInjection $c 'DiscordPTB' '2.0.0'
    $null = Add-Channel $c 'DiscordDevelopment' '3.0.0' $true
    $bd = Add-BdData $c
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $r = Invoke-Uninstall $c
    Check 'n) DiscordPTB (desktop_core) et DiscordDevelopment (resources\app) : code 2, les deux nommes, betterdiscord.asar conserve' {
        ($r.Code -eq 2) -and ($r.Out -match 'DiscordPTB') -and ($r.Out -match 'DiscordDevelopment') -and ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar)
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # n7 (a) : structure REELLE, dossiers de canal vides (canary, ptb, development) : aucune detection, desinstallation complete
    $c = New-Case 'n7-empty-channels'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $hSet = (Hash-Of (Join-Path $bd 'data\stable\settings.json')) + (Hash-Of (Join-Path $bd 'data\stable\misc.json'))
    $rp = Invoke-Uninstall $c @{} @('-PlanOnly')
    Check 'n) dossiers de canal vides (canary, ptb, development) : -PlanOnly donne PLAN-OTHERUSE=0, message "aucune detectee"' {
        ($rp.Code -eq 0) -and ($rp.Out -match 'PLAN-OTHERUSE=0') -and ($rp.Out -match 'aucune detectee') -and ($rp.Out -notmatch 'utilisations de BetterDiscord detectees') -and ($rp.Out -notmatch 'autre canal')
    } { 'code=' + $rp.Code + ' ' + $rp.Out }
    $r = Invoke-Uninstall $c
    Check 'n) dossiers de canal vides : desinstallation complete code 0, betterdiscord.asar supprime, data\stable conserve (memes SHA256), pas de "reste a faire"' {
        ($r.Code -eq 0) -and ($r.Out -notmatch 'reste a faire a la main') -and (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and (((Hash-Of (Join-Path $bd 'data\stable\settings.json')) + (Hash-Of (Join-Path $bd 'data\stable\misc.json'))) -eq $hSet) -and (Test-Path (Join-Path $bd 'data\stable\plugins.json')) -and (Test-Path (Join-Path $bd 'data\canary') -PathType Container)
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # n8 (c) : data\ptb ne contient qu'un sous-dossier vide imbrique : ignore
    $c = New-Case 'n8-nested-empty'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    New-Item -ItemType Directory -Path (Join-Path $bd 'data\ptb\x\y\z') -Force | Out-Null
    $r = Invoke-Uninstall $c
    Check 'n) data\ptb avec seulement des sous-dossiers vides imbriques : ignore, code 0, betterdiscord.asar supprime' {
        ($r.Code -eq 0) -and (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and ($r.Out -notmatch 'reste a faire a la main')
    } { 'code=' + $r.Code + ' ' + $r.Out }

    # n9 (d) : un lien/jonction dans data\ compte par prudence (directement, ou imbrique dans un dossier de canal vide)
    $c = New-Case 'n9-junction'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $decoy = Join-Path $c.Root 'decoy-n9'
    Write-F (Join-Path $decoy 'garde.txt') 'x'
    $lnk = Join-Path $bd 'data\development'
    Remove-Item -LiteralPath $lnk -Force
    $okJ = New-Junction $lnk $decoy
    try {
        if (-not $okJ) {
            Skip 'n) jonction data\development : detectee par prudence, code 2, betterdiscord.asar conserve' 'mklink /J indisponible'
        } else {
            $r = Invoke-Uninstall $c
            Check 'n) jonction data\development : detectee par prudence, code 2, betterdiscord.asar conserve (SHA256), cible intacte' {
                ($r.Code -eq 2) -and ($r.Out -match 'data\\development') -and ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar) -and (Test-Path (Join-Path $decoy 'garde.txt'))
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction $lnk }
    $c = New-Case 'n9b-junction-nested'
    $res = New-Disc $c '1.0.9' 'injected'
    $bd = Add-BdData $c
    $hAsar = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $decoy = Join-Path $c.Root 'decoy-n9b'
    Write-F (Join-Path $decoy 'garde.txt') 'x'
    New-Item -ItemType Directory -Path (Join-Path $bd 'data\ptb\sous') -Force | Out-Null
    $lnk = Join-Path $bd 'data\ptb\sous\lien'
    $okJ = New-Junction $lnk $decoy
    try {
        if (-not $okJ) {
            Skip 'n) jonction imbriquee dans data\ptb : detectee par prudence' 'mklink /J indisponible'
        } else {
            $r = Invoke-Uninstall $c
            Check 'n) jonction imbriquee dans data\ptb\sous : detectee par prudence, code 2, betterdiscord.asar conserve, cible intacte' {
                ($r.Code -eq 2) -and ((Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hAsar) -and (Test-Path (Join-Path $decoy 'garde.txt'))
            } { 'code=' + $r.Code + ' ' + $r.Out }
        }
    } finally { Remove-Junction $lnk }
}

# ---- o) jamais "deja dans son etat d'origine" quand il reste quelque chose ----
Run-Section 'o' 2 {
    # o1 : plan vide pour nous (Discord propre, ni Wizz ni BetterDiscord a nous) mais installateur officiel detecte
    $c = New-Case 'o1-official-only'
    $null = New-Disc $c '1.0.9' 'clean'
    $null = Add-OfficialInjection $c 'Discord' '1.0.9'
    $sig0 = Tree-Sig $c.Local
    $r = Invoke-Uninstall $c
    Check 'o) plan vide mais installateur officiel detecte : code 2, "Desinstallation partielle", jamais "Rien a desinstaller" ni "etat d origine", rien modifie' {
        ($r.Code -eq 2) -and ($r.Out -match 'Desinstallation partielle') -and ($r.Out -notmatch 'Rien a desinstaller') -and ($r.Out -notmatch 'deja dans son etat') -and ((Tree-Sig $c.Local) -eq $sig0)
    } { 'code=' + $r.Code + ' ' + $r.Out }
    # o2 : -PlanOnly avec uniquement un etat inconnu : PLAN-UNKNOWN=1 ET PLAN-NOTHING=1 (la fenetre teste Unknown AVANT Nothing)
    $c = New-Case 'o2-unknown-plan'
    $res = New-Disc $c '1.0.9' 'injected'
    Write-F (Join-Path $res 'app.asar') 'AUTRE ASAR'
    $r = Invoke-Uninstall $c @{} @('-PlanOnly')
    Check 'o) -PlanOnly avec uniquement un etat inconnu : PLAN-UNKNOWN=1, PLAN-NOTHING=1, PLAN-OTHERUSE=0 (a la fenetre de ne pas dire "rien a desinstaller")' {
        ($r.Code -eq 0) -and ($r.Out -match 'PLAN-UNKNOWN=1') -and ($r.Out -match 'PLAN-NOTHING=1') -and ($r.Out -match 'PLAN-OTHERUSE=0')
    } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- v) confirmation en console ----
Run-Section 'v' 6 {
    # v1 : sans -Yes, reponse "non", meme avec WIZZ_NO_PAUSE=1 (positionne par le harnais)
    $c = New-Case 'v1-no'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-BdData $c
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-Uninstall $c @{} @() 'non' $false
    Check 'v) console sans -Yes, reponse "non" (WIZZ_NO_PAUSE=1 ne vaut PAS confirmation) : plan affiche, question "tape OUI", "Annule", code 1' {
        ($r.Code -eq 1) -and ($r.Out -match 'Plan \(lecture seule') -and ($r.Out -match 'OUI') -and ($r.Out -match 'Annule') -and ($r.Out -notmatch '=== Termine')
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'v) reponse "non" : RIEN modifie (arbres Discord et BetterDiscord identiques), piege non appele' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) -and (No-Trap) } { 'arbre modifie' }
    # v2 : reponse OUI
    $c = New-Case 'v2-oui'
    $res = New-Disc $c '1.0.9' 'injected'
    $h0 = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $bd = Add-BdData $c
    $r = Invoke-Uninstall $c @{} @() 'OUI' $false
    Check 'v) console sans -Yes, reponse "OUI" : la desinstallation procede (code 0, app.asar restaure au meme SHA256, Wizz.plugin.js retire)' {
        ($r.Code -eq 0) -and ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) -and (-not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')))
    } { 'code=' + $r.Code + ' ' + $r.Out }
    # v3 : entree vide
    $c = New-Case 'v3-empty'
    $res = New-Disc $c '1.0.9' 'injected'
    $null = Add-BdData $c
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-Uninstall $c @{} @() '' $false
    Check 'v) console sans -Yes, entree vide : annule (code 1), rien modifie' { ($r.Code -eq 1) -and ($r.Out -match 'Annule') -and (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) } { 'code=' + $r.Code + ' ' + $r.Out }
    # v4 : avec -Yes
    $c = New-Case 'v4-yes'
    $res = New-Disc $c '1.0.9' 'injected'
    $h0 = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $null = Add-BdData $c
    $r = Invoke-Uninstall $c @{} @() $null $true
    Check 'v) avec -Yes : aucune question, procede (code 0, app.asar restaure)' { ($r.Code -eq 0) -and ($r.Out -notmatch 'tape OUI') -and ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) } { 'code=' + $r.Code + ' ' + $r.Out }
    # v5 : -PlanOnly sans -Yes : jamais de question
    $c = New-Case 'v5-planonly'
    $null = New-Disc $c '1.0.9' 'injected'
    $null = Add-BdData $c
    $r = Invoke-Uninstall $c @{} @('-PlanOnly') 'non' $false
    Check 'v) -PlanOnly sans -Yes : pas de question ni d annulation, code 0, PLAN-INJECTED=1' { ($r.Code -eq 0) -and ($r.Out -notmatch 'tape OUI') -and ($r.Out -notmatch 'Annule') -and ($r.Out -match 'PLAN-INJECTED=1') } { 'code=' + $r.Code + ' ' + $r.Out }
}

# ---- u) fonctions isolees ----
Run-Section 'u' 9 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    # u1 : tous les app-*, ordre numerique decroissant, noms invalides ignores
    $lr = Join-Path $Base 'u1\Local'
    foreach ($v in @('1.0.9', '1.0.10', '1.0.2', 'foo', '1')) { New-Item -ItemType Directory -Path (Join-Path $lr ('Discord\app-' + $v + '\resources')) -Force | Out-Null }
    $names = (@(Get-DiscordAppDirs $lr) | ForEach-Object { $_.Name }) -join ','
    Check 'u) Get-DiscordAppDirs : tous les app-X.Y.Z, du plus recent au plus ancien (comparaison numerique), noms invalides ignores' { $names -eq 'app-1.0.10,app-1.0.9,app-1.0.2' } { $names }
    # u2 : Get-DiscordProcesses (session + chemin)
    $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $lr2 = Join-Path $Base 'u2\Local'
    function Get-Process {
        [CmdletBinding()] param([string]$Name)
        [pscustomobject]@{ Id = 101; SessionId = $sid; Path = (Join-Path $lr2 'Discord\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 102; SessionId = $sid; Path = 'C:\Autre\Discord.exe' }
        [pscustomobject]@{ Id = 103; SessionId = $sid; Path = $null }
        [pscustomobject]@{ Id = 104; SessionId = ($sid + 1); Path = (Join-Path $lr2 'Discord\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 105; SessionId = $sid; Path = (Join-Path $lr2 'Discord2\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 106; SessionId = $sid; Path = (Join-Path $lr2 'DISCORD\app-1\Discord.exe') }
    }
    $ids = (@(Get-DiscordProcesses $lr2) | ForEach-Object { [string]$_.Id } | Sort-Object) -join ','
    Check 'u) Get-DiscordProcesses : session courante + chemin sous LOCALAPPDATA\Discord\ seulement (Discord2, autre chemin, chemin illisible, autre session exclus)' { $ids -eq '101,106' } { 'ids=' + $ids }
    Check 'u) Test-DiscordRunning : WIZZ_NO_PROCESS=1 -> false sans interroger les processus' { (Test-DiscordRunning $lr2) -eq $false } { 'true malgre WIZZ_NO_PROCESS=1' }
    # u3 : liste blanche EXACTE de resources\app (index.js + package.json)
    $wl = Join-Path $Base 'u3'
    Write-F (Join-Path $wl 'ok2\index.js') 'x'; Write-F (Join-Path $wl 'ok2\package.json') '{}'
    Write-F (Join-Path $wl 'ok1\INDEX.JS') 'x'
    Write-F (Join-Path $wl 'extra\index.js') 'x'; Write-F (Join-Path $wl 'extra\autre.txt') 'x'
    Write-F (Join-Path $wl 'sub\index.js') 'x'; Write-F (Join-Path $wl 'sub\dossier\package.json') '{}'
    Check 'u) Test-InjectionAppDir : seuls index.js et package.json (casse libre) sont acceptes ; un fichier en plus ou un sous-dossier -> refuse (plus de seuil de 20 elements)' {
        (Test-InjectionAppDir (Join-Path $wl 'ok2')) -and (Test-InjectionAppDir (Join-Path $wl 'ok1')) -and (-not (Test-InjectionAppDir (Join-Path $wl 'extra'))) -and (-not (Test-InjectionAppDir (Join-Path $wl 'sub')))
    } { 'liste blanche inattendue' }
    # u4 : Remove-InjectedAppDir
    $t = Join-Path $Base 'u4'
    $rs = Join-Path $t 'resources'; New-Item -ItemType Directory -Path (Join-Path $rs 'app') -Force | Out-Null
    Write-F (Join-Path $rs 'app\index.js') 'x'
    $x1 = Remove-InjectedAppDir $rs
    Check 'u) Remove-InjectedAppDir : dossier normal -> removed, ni app ni residu app.wizz-old-* ne reste' { ($x1 -eq 'removed') -and (@(Get-ChildItem -LiteralPath $rs -Force).Count -eq 0) } { [string]$x1 }
    $notRes = Join-Path $t 'autre'; New-Item -ItemType Directory -Path (Join-Path $notRes 'app') -Force | Out-Null
    $x2 = Remove-InjectedAppDir $notRes
    Check 'u) Remove-InjectedAppDir : parent pas nomme "resources" -> refused, rien supprime' { ($x2 -eq 'refused') -and (Test-Path (Join-Path $notRes 'app')) } { [string]$x2 }
    $rs3 = Join-Path $t 'r3\resources'; New-Item -ItemType Directory -Path (Join-Path $rs3 'app') -Force | Out-Null
    $dec = Join-Path $t 'decoy'; Write-F (Join-Path $dec 'garde.txt') 'x'
    $okJ = New-Junction (Join-Path $rs3 'app\lien') $dec
    try {
        if (-not $okJ) { Skip 'u) Remove-InjectedAppDir : lien dans app -> refused' 'mklink /J indisponible' }
        else {
            $x3 = Remove-InjectedAppDir $rs3
            Check 'u) Remove-InjectedAppDir : jonction dans app\ -> refused, rien supprime (cible intacte)' { ($x3 -eq 'refused') -and (Test-Path (Join-Path $dec 'garde.txt')) -and (Test-Path (Join-Path $rs3 'app')) } { [string]$x3 }
        }
    } finally { Remove-Junction (Join-Path $rs3 'app\lien') }
    # u5 : analyse du dossier BetterDiscord : reglages jamais classes comme a supprimer
    $bdp = Join-Path $Base 'u5\BetterDiscord'
    Write-F (Join-Path $bdp 'data\betterdiscord.asar') 'asar'
    Write-F (Join-Path $bdp 'data\stable\settings.json') '{}'
    Write-F (Join-Path $bdp 'data\canary\settings.json') '{}'
    New-Item -ItemType Directory -Path (Join-Path $bdp 'data\ptb\a\b'), (Join-Path $bdp 'data\development') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $bdp 'plugins'), (Join-Path $bdp 'themes') -Force | Out-Null
    $an = Get-BdAnalysis $bdp @()
    Check 'u) Get-BdAnalysis : AsarPresent, StableExists (reglages), sous-dossier data\canary signale comme autre canal, eligible, pas d erreur ; aucune notion de fichier "a supprimer" autre que l asar' {
        ($an.Eligible -eq $true) -and ($an.AsarPresent -eq $true) -and ($an.StableExists -eq $true) -and (@($an.DataOtherDirs).Count -eq 1) -and (@($an.DataOtherDirs)[0] -eq 'data\canary') -and (-not $an.Error) -and ($an.EmptyOwnDirs -eq 2)
    } { 'AsarPresent=' + $an.AsarPresent + ' Stable=' + $an.StableExists + ' Other=' + ($an.DataOtherDirs -join ',') + ' Err=' + $an.Error + ' Empty=' + $an.EmptyOwnDirs }
    # u6 : Get-BdMention (lecture seule, insensible a la casse)
    $mf = Join-Path $Base 'u6'
    Write-F (Join-Path $mf 'a.js') "require('x/BETTERDISCORD/y');"
    Write-F (Join-Path $mf 'b.js') "module.exports = require('./core.asar');"
    Check 'u) Get-BdMention : "BETTERDISCORD" en majuscules -> yes ; fichier sans mention -> no ; fichier absent -> no' {
        ((Get-BdMention (Join-Path $mf 'a.js')) -eq 'yes') -and ((Get-BdMention (Join-Path $mf 'b.js')) -eq 'no') -and ((Get-BdMention (Join-Path $mf 'absent.js')) -eq 'no')
    } { 'Get-BdMention inattendu' }
}

# =====================================================================================
# j) Scenarios a ESPIONS : Invoke-UninstallMain appelle des fonctions espionnes, jamais les vraies.
# =====================================================================================
function Get-EvIndex($ev, [string]$prefix) {
    for ($i = 0; $i -lt $ev.Count; $i++) { if ($ev[$i] -like ($prefix + '*')) { return $i } }
    return -1
}
function Get-EvCount($ev, [string]$prefix) { return @($ev | Where-Object { $_ -like ($prefix + '*') }).Count }

function Invoke-SpiedU($c, [string]$res, [hashtable]$o) {
    $ev = New-Object System.Collections.ArrayList
    $st = @{ Running = [bool]$o.Running; Stuck = [bool]$o.Stuck; Slept = 0; Now = [datetime]'2030-01-01T00:00:00' }
    $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $appDirPath = Join-Path $res 'app'
    $appAsarPath = Join-Path $res 'app.asar'
    $discordExe = Join-Path $c.Local 'Discord\app-1.0.9\Discord.exe'
    $lines = New-Object System.Collections.ArrayList
    $code = $null; $thrown = $null
    $vars = @{ WIZZ_LOCALAPPDATA = $c.Local; WIZZ_APPDATA = $c.App; WIZZ_ALLOW_ADMIN = '1'; WIZZ_LIB_ONLY = '1' }
    if ($o.Admin) { $vars['WIZZ_ALLOW_ADMIN'] = $null }
    $old = Set-EnvTemp $vars
    try {
        . (Join-Path $c.Pkg 'uninstall-windows.ps1')
        [Environment]::SetEnvironmentVariable('WIZZ_LIB_ONLY', $null, 'Process')
        $script:DiscordWasRunning = $false

        function Get-Process {
            [CmdletBinding()] param([string]$Name)
            if ($st.Running) { [pscustomobject]@{ Name = 'Discord'; Id = 4242; SessionId = $sid; Path = $discordExe } }
            if ($o.OtherSession) { [pscustomobject]@{ Name = 'Discord'; Id = 9999; SessionId = ($sid + 1); Path = $discordExe } }
            if ($o.Foreign) { [pscustomobject]@{ Name = 'Discord'; Id = 8888; SessionId = $sid; Path = 'C:\AutreProgramme\Discord.exe' } }
        }
        function Stop-Process {
            [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject, [switch]$Force)
            process {
                if ($null -ne $InputObject) {
                    [void]$ev.Add('stop:' + $InputObject.Id)
                    if (($InputObject.SessionId -eq $sid) -and (-not $st.Stuck)) { $st.Running = $false }
                }
            }
        }
        function Start-Process {
            [CmdletBinding()] param([string]$FilePath, [string[]]$ArgumentList, [switch]$NoNewWindow, [switch]$Wait, [switch]$PassThru)
            [void]$ev.Add('start:' + (Split-Path -Leaf $FilePath) + ' ' + ($ArgumentList -join ' ') + '|dir=' + (Split-Path -Leaf (Split-Path -Parent $FilePath)) + '|appExists=' + (Test-Path -LiteralPath $appDirPath) + '|appAsar=' + (Test-Path -LiteralPath $appAsarPath))
        }
        function Start-Sleep {
            [CmdletBinding()] param([int]$Milliseconds = 0, [int]$Seconds = 0)
            $ms = $Milliseconds + 1000 * $Seconds
            $st.Slept += $ms
            $st.Now = $st.Now.AddMilliseconds($ms)
        }
        function Get-Date {
            [CmdletBinding()] param([string]$Format)
            if ($Format) { return $st.Now.ToString($Format) }
            return $st.Now
        }
        if ($o.Admin) { function Test-IsAdmin { return $true } }
        if ($o.ActionsThrow) { function Invoke-UninstallActions { throw 'actions simulees' } }
        if ($o.AppDirFails) { function Remove-InjectedAppDir { param($Res) return 'failed' } }
        if ($o.RenameFails) {
            function Move-Item {
                [CmdletBinding()] param([string]$LiteralPath, [string]$Destination)
                if ($LiteralPath -like '*betterdiscord.app.asar') { throw 'fichier verrouille (simule)' }
                Microsoft.PowerShell.Management\Move-Item -LiteralPath $LiteralPath -Destination $Destination
            }
        }
        # Garde : AUCUN processus reel ne doit pouvoir etre touche. On verifie que tout est espionne AVANT de lever WIZZ_NO_PROCESS.
        foreach ($n in @('Get-Process', 'Stop-Process', 'Start-Process', 'Start-Sleep', 'Get-Date')) {
            if ((Get-Command $n).CommandType -ne 'Function') { throw ('GARDE : espion absent pour ' + $n + ' - scenario annule') }
        }
        [Environment]::SetEnvironmentVariable('WIZZ_NO_PROCESS', '0', 'Process')
        try {
            $planOnly = [bool]$o.PlanOnly
            foreach ($item in @(Invoke-UninstallMain $planOnly $true 6>&1)) {
                if ($item -is [System.Management.Automation.InformationRecord]) { [void]$lines.Add($item.ToString()) }
                elseif ($item -is [int]) { $code = $item }
            }
        } catch { $thrown = $_.Exception.Message }
    } finally {
        [Environment]::SetEnvironmentVariable('WIZZ_NO_PROCESS', '1', 'Process')   # protection de la section 0 rendue
        Restore-Env $old
        $script:DiscordWasRunning = $false
    }
    return [pscustomobject]@{ Code = $code; Out = ($lines -join "`n"); Thrown = $thrown; Ev = @($ev.ToArray()); Slept = $st.Slept }
}

Run-Section 'j' 25 {
    # j1 : chemin nominal, Discord tourne (+ autre session + autre chemin). Ordre : plan -> fermeture -> restauration -> relance.
    $c = New-Case 'j1-nominal'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $bd = Add-BdData $c
    $r = Invoke-SpiedU $c $res @{ Running = $true; OtherSession = $true; Foreign = $true; Res = $res }
    $iStop = Get-EvIndex $r.Ev 'stop:4242'; $iStart = Get-EvIndex $r.Ev 'start:'
    Check 'j1) succes sans exception (code 0)' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' ev=' + ($r.Ev -join ' ; ') + ' out=' + $r.Out }
    Check 'j1) ordre : fermeture de Discord AVANT la relance' { ($iStop -ge 0) -and ($iStop -lt $iStart) } { $r.Ev -join ' ; ' }
    Check 'j1) le plan (lecture seule) est affiche AVANT la fermeture de Discord' { ($r.Out.IndexOf('Plan (lecture seule') -ge 0) -and ($r.Out.IndexOf('Plan (lecture seule') -lt $r.Out.IndexOf('Fermeture de Discord')) } { $r.Out }
    Check 'j1) relance une seule fois par Update.exe --processStart Discord.exe, APRES restauration (app absent, app.asar present)' {
        ((Get-EvCount $r.Ev 'start:') -eq 1) -and ($r.Ev[$iStart] -like 'start:Update.exe --processStart Discord.exe|*appExists=False|appAsar=True')
    } { $r.Ev -join ' ; ' }
    Check 'j1) seul le Discord de LA session ET du dossier LOCALAPPDATA\Discord est arrete (ni autre session, ni autre chemin)' { ((Get-EvCount $r.Ev 'stop:9999') -eq 0) -and ((Get-EvCount $r.Ev 'stop:8888') -eq 0) -and ((Get-EvCount $r.Ev 'stop:4242') -eq 1) } { $r.Ev -join ' ; ' }
    Check 'j1) Wizz et BetterDiscord retires (betterdiscord.asar supprime, reglages data\stable conserves)' { (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and (Test-Path (Join-Path $bd 'data\stable\settings.json')) -and (Test-Path (Join-Path $res 'app.asar')) } { 'etat final inattendu' }

    # j2 : exception pendant les actions -> relance quand meme (finally), code 1.
    $c = New-Case 'j2-throw'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $null = Add-BdData $c
    $r = Invoke-SpiedU $c $res @{ Running = $true; ActionsThrow = $true; Res = $res }
    Check 'j2) exception dans les actions -> code 1, message d erreur et "interrompue"' { ($r.Code -eq 1) -and ($r.Out -match 'actions simulees') -and ($r.Out -match 'interrompue') } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' out=' + $r.Out }
    Check 'j2) relance dans le finally (une fois), APRES la fermeture' { ((Get-EvCount $r.Ev 'start:') -eq 1) -and ((Get-EvIndex $r.Ev 'start:') -gt (Get-EvIndex $r.Ev 'stop:')) } { $r.Ev -join ' ; ' }

    # j3 : Discord ne tournait pas -> ni arret ni relance.
    $c = New-Case 'j3-notrunning'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $bd = Add-BdData $c
    $r = Invoke-SpiedU $c $res @{ Running = $false; Res = $res }
    Check 'j3) Discord ne tournait pas : code 0, aucun arret, aucune relance, desinstallation faite' { ($r.Code -eq 0) -and ((Get-EvCount $r.Ev 'stop:') -eq 0) -and ((Get-EvCount $r.Ev 'start:') -eq 0) -and (-not (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))) -and (Test-Path (Join-Path $res 'app.asar')) } { 'code=' + $r.Code + ' ' + ($r.Ev -join ' ; ') }

    # j4 : pas d'Update.exe -> repli sur le Discord.exe du app-* le plus recent ; aucun executable -> message.
    $c = New-Case 'j4-fallback'; $res = New-Disc $c '1.0.8' 'injected'; $null = New-Disc $c '1.0.10' 'clean'; $null = Add-BdData $c
    foreach ($v in @('1.0.8', '1.0.10')) { [IO.File]::WriteAllText((Join-Path $c.Local ('Discord\app-' + $v + '\Discord.exe')), 'x') }
    $r = Invoke-SpiedU $c $res @{ Running = $true; Res = $res }
    Check 'j4) sans Update.exe : relance par le Discord.exe du app-* le plus recent (app-1.0.10), une seule fois' { ($r.Code -eq 0) -and ((Get-EvCount $r.Ev 'start:') -eq 1) -and ($r.Ev[(Get-EvIndex $r.Ev 'start:')] -like 'start:Discord.exe *dir=app-1.0.10|*') } { 'code=' + $r.Code + ' ' + ($r.Ev -join ' ; ') }
    $c = New-Case 'j4b-noexe'; $res = New-Disc $c '1.0.9' 'injected'; $null = Add-BdData $c
    $r = Invoke-SpiedU $c $res @{ Running = $true; Res = $res }
    Check 'j4) ni Update.exe ni Discord.exe : aucune relance, message ATTENTION, pas d exception, code 0' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) -and ((Get-EvCount $r.Ev 'start:') -eq 0) -and ($r.Out -match 'ATTENTION : Discord n.a pas pu etre relance') } { ($r.Ev -join ' ; ') + ' | ' + $r.Out }

    # j5 : Discord ne se ferme pas -> delai de 15 s (horloge simulee), erreur claire, RIEN modifie, relance quand meme.
    $c = New-Case 'j5-stuck'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $bd = Add-BdData $c
    $sigD = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-SpiedU $c $res @{ Running = $true; Stuck = $true; Res = $res }
    Check 'j5) Discord bloque : code 1, erreur "15 s" et "Rien n a ete modifie"' { ($r.Code -eq 1) -and ($r.Out -match '15 s') -and ($r.Out -match 'Rien n.a ete modifie') } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' out=' + $r.Out }
    Check 'j5) delai simule cumule = 15 s (15000 a 15300 ms)' { ($r.Slept -ge 15000) -and ($r.Slept -le 15300) } { 'slept=' + $r.Slept }
    Check 'j5) RIEN modifie (arbres Discord et BetterDiscord identiques, Wizz toujours la)' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sigD) -and (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')) } { 'arbre modifie' }
    Check 'j5) Discord relance malgre l echec (finally)' { (Get-EvCount $r.Ev 'start:') -eq 1 } { $r.Ev -join ' ; ' }

    # j6 : suppression de resources\app impossible -> echec, rien d irreparable, relance quand meme.
    $c = New-Case 'j6-appdir-fails'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $bd = Add-BdData $c
    $hb = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $r = Invoke-SpiedU $c $res @{ Running = $true; AppDirFails = $true; Res = $res }
    Check 'j6) suppression de app\ en echec : code 1, "ECHEC", reparation manuelle avec chemins complets' {
        ($r.Code -eq 1) -and ($r.Out -match 'ECHEC') -and ($r.Out -match [regex]::Escape((Join-Path $res 'app'))) -and ($r.Out -match [regex]::Escape((Join-Path $res 'betterdiscord.app.asar')))
    } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'j6) Discord relance malgre l echec, APRES la tentative' { ((Get-EvCount $r.Ev 'start:') -eq 1) -and ((Get-EvIndex $r.Ev 'start:') -gt (Get-EvIndex $r.Ev 'stop:')) } { $r.Ev -join ' ; ' }
    Check 'j6) rien d irreparable : betterdiscord.app.asar intact (hash), app\ intact, app.asar non fabrique, donnees BetterDiscord conservees' {
        ((Hash-Of (Join-Path $res 'betterdiscord.app.asar')) -eq $hb) -and (Test-Path (Join-Path $res 'app\index.js')) -and (-not (Test-Path (Join-Path $res 'app.asar'))) -and (Test-Path (Join-Path $bd 'data\betterdiscord.asar'))
    } { 'etat inattendu' }
    Check 'j6) Wizz.plugin.js quand meme retire (etape independante)' { -not (Test-Path (Join-Path $bd 'plugins\Wizz.plugin.js')) } { 'present' }

    # j7 : -PlanOnly dans le processus : aucun effet de bord, aucun processus touche meme si Discord tourne.
    $c = New-Case 'j7-planonly'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $null = Add-BdData $c
    $sigD = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-SpiedU $c $res @{ Running = $true; PlanOnly = $true; Res = $res }
    Check 'j7) PlanOnly : code 0 et lignes PLAN-INJECTED=1 / PLAN-NOTHING=0' { ($r.Code -eq 0) -and ($r.Out -match 'PLAN-INJECTED=1') -and ($r.Out -match 'PLAN-NOTHING=0') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'j7) PlanOnly : aucun arret, aucune relance, arbres inchanges' { ($r.Ev.Count -eq 0) -and ((((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App))) -eq $sigD) } { ($r.Ev -join ' ; ') }

    # j8 : refus en administrateur (Test-IsAdmin espionne ; WIZZ_ALLOW_ADMIN retire).
    $c = New-Case 'j8-admin'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $null = Add-BdData $c
    $sigD = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $r = Invoke-SpiedU $c $res @{ Running = $true; Admin = $true; Res = $res }
    Check 'j8) administrateur : code 1 et message "administrateur"' { ($r.Code -eq 1) -and ($r.Out -match 'administrateur') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'j8) administrateur : aucun processus touche, rien modifie' { ($r.Ev.Count -eq 0) -and ((((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App))) -eq $sigD) } { ($r.Ev -join ' ; ') }

    # j9 : le renommage de betterdiscord.app.asar echoue APRES la suppression de app\ -> echec avec reparation exacte.
    $c = New-Case 'j9-rename-fails'; $res = New-Disc $c '1.0.9' 'injected'; New-UpdateExe $c; $null = Add-BdData $c
    $hb = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $r = Invoke-SpiedU $c $res @{ Running = $true; RenameFails = $true; Res = $res }
    Check 'j9) renommage en echec : code 1, reparation "renomme" avec le chemin complet de betterdiscord.app.asar' { ($r.Code -eq 1) -and ($r.Out -match 'renomme') -and ($r.Out -match [regex]::Escape((Join-Path $res 'betterdiscord.app.asar'))) } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'j9) aucun .asar supprime : betterdiscord.app.asar intact (hash), app.asar absent ; Discord relance malgre l echec' { ((Hash-Of (Join-Path $res 'betterdiscord.app.asar')) -eq $hb) -and (-not (Test-Path (Join-Path $res 'app.asar'))) -and ((Get-EvCount $r.Ev 'start:') -eq 1) } { ($r.Ev -join ' ; ') }
}

# ---- x) exclusion mutuelle "Local\Wizz-Installer" (tenue par un AUTRE processus) ----
Run-Section 'x' 7 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $c = New-Case 'x1-held'
    $res = New-Disc $c '1.0.9' 'injected'
    $h0 = Hash-Of (Join-Path $res 'betterdiscord.app.asar')
    $bd = Add-BdData $c
    $sig0 = (Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)
    $h = Start-MutexHolder
    $r = $null; $rp = $null
    try {
        $r = Invoke-Uninstall $c
        $rp = Invoke-Uninstall $c @{} @('-PlanOnly')
    } finally { Stop-MutexHolder $h }
    Check 'x) mutex tenu par un autre processus : refus (code 1) avec "Une installation ou desinstallation est deja en cours"' {
        ($h.State -eq 'held') -and ($r.Code -eq 1) -and ($r.Out -match 'Une installation ou desinstallation est deja en cours') -and ($r.Out -notmatch '=== Termine')
    } { 'holder=' + $h.State + ' code=' + $r.Code + ' ' + $r.Out }
    Check 'x) refus par le mutex : RIEN modifie (arbres Discord et BetterDiscord identiques), piege non appele' { (((Tree-Sig $c.Local) + '#' + (Tree-Sig $c.App)) -eq $sig0) -and (No-Trap) } { 'arbre modifie' }
    Check 'x) -PlanOnly (lecture seule) fonctionne meme quand le mutex est tenu : code 0, PLAN-INJECTED=1' { ($rp.Code -eq 0) -and ($rp.Out -match 'PLAN-INJECTED=1') } { 'code=' + $rp.Code + ' ' + $rp.Out }
    $r3 = Invoke-Uninstall $c
    Check 'x) mutex libere : la desinstallation procede (code 0, app.asar restaure au meme SHA256)' { ($r3.Code -eq 0) -and ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) } { 'code=' + $r3.Code + ' ' + $r3.Out }
    # re-acquerable dans le meme processus, puis liberable
    $l1 = Enter-WizzLock; $l2 = Enter-WizzLock
    $okRe = ($null -ne $l1.Mutex) -and ($null -ne $l2.Mutex) -and (-not $l1.Busy) -and (-not $l2.Busy)
    Exit-WizzLock $l2; Exit-WizzLock $l1
    $h2 = Start-MutexHolder
    $freed = ($h2.State -eq 'held')
    Stop-MutexHolder $h2
    Check 'x) Enter-WizzLock : re-acquerable deux fois dans le meme processus ; apres Exit-WizzLock x2, un autre processus obtient le mutex (liberation complete)' { $okRe -and $freed } { 'okRe=' + $okRe + ' freed=' + $h2.State }
    $h3 = Start-MutexHolder
    $l3 = $null
    try { $l3 = Enter-WizzLock } finally { Stop-MutexHolder $h3 }
    Check 'x) Enter-WizzLock avec le mutex tenu par un autre processus : Busy = vrai, aucun mutex retourne' { ($h3.State -eq 'held') -and $l3.Busy -and ($null -eq $l3.Mutex) -and (-not $l3.Error) } { 'holder=' + $h3.State + ' busy=' + $l3.Busy }
    # Invoke-UninstallMain (en processus, espions) libere le mutex, meme quand il n'y a rien a faire
    $c5 = New-Case 'x5-release'
    $res5 = New-Disc $c5 '1.0.9' 'clean'
    $r5 = Invoke-SpiedU $c5 $res5 @{ Running = $false; Res = $res5 }
    $h5 = Start-MutexHolder
    $got5 = ($h5.State -eq 'held')
    Stop-MutexHolder $h5
    Check 'x) Invoke-UninstallMain (en processus) : mutex relache dans le finally (un autre processus l obtient ensuite)' { ($r5.Code -eq 0) -and $got5 } { 'code=' + $r5.Code + ' holder=' + $h5.State + ' ' + $r5.Out }
}

# =====================================================================================
# y) Controle statique (arbre syntaxique) : appels interdits dans uninstall-windows.ps1
# =====================================================================================
function Find-ForbiddenCallsU([string]$Text) {
    $errs = $null; $tok = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tok, [ref]$errs)
    $found = New-Object System.Collections.ArrayList
    $cmds = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($cmd in $cmds) {
        $name = $cmd.GetCommandName()
        if (-not $name) { continue }
        $fn = $null; $p = $cmd.Parent
        while ($p) {
            if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $p.Name; break }
            $p = $p.Parent
        }
        if ($name -match '^taskkill(\.exe)?$') { [void]$found.Add('taskkill') }
        if (($name -match '\\Stop-Process$') -or (($name -eq 'Stop-Process') -and ($fn -ne 'Stop-DiscordAndWait'))) { [void]$found.Add('Stop-Process') }
        if (($name -match '\\Start-Process$') -or (($name -eq 'Start-Process') -and ($fn -ne 'Start-DiscordAgain'))) { [void]$found.Add('Start-Process') }
        if ($name -match '^(Invoke-Expression|iex)$') { [void]$found.Add('Invoke-Expression') }
        if ($name -match '^(Invoke-WebRequest|Invoke-RestMethod|Start-BitsTransfer|curl|wget|Expand-Archive)$') { [void]$found.Add('network') }
        if ($name -eq 'Remove-Item') {
            $rec = $false
            foreach ($el in $cmd.CommandElements) {
                if (($el -is [System.Management.Automation.Language.CommandParameterAst]) -and ($el.ParameterName -match '^Rec')) { $rec = $true }
            }
            # -Recurse : permis seulement dans Remove-InjectedAppDir (sur le dossier renomme app.wizz-old-xxxxxxxx).
            if ($rec -and ($fn -ne 'Remove-InjectedAppDir')) { [void]$found.Add('Remove-Item-Recurse') }
        }
    }
    $members = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true)
    foreach ($m in $members) {
        if ($m.Static -and ($m.Expression -is [System.Management.Automation.Language.TypeExpressionAst]) -and
            ($m.Expression.TypeName.Name -match '^(System\.)?Diagnostics\.Process$') -and
            ($m.Member.Extent.Text -match '^(Start|Kill|GetProcessesByName)$')) {
            [void]$found.Add('Process-static')
        }
    }
    return @($found.ToArray())
}
Run-Section 'y' 8 {
    $sample = @'
function A { taskkill.exe /PID 1 /F }
function B { Microsoft.PowerShell.Management\Stop-Process -Name Discord }
function Stop-DiscordAndWait { Stop-Process -Name X }
function D { Start-Process x }
function Start-DiscordAgain { Start-Process x }
$x = [Diagnostics.Process]::GetProcessesByName('Discord')
[System.Diagnostics.Process]::Start('x')
iex 'x'
function C { Remove-Item -LiteralPath 'x' -Recurse -Force }
function Remove-InjectedAppDir { Remove-Item -LiteralPath 'y' -Recurse -Force }
Invoke-WebRequest -Uri 'x'
'@
    $fs = @(Find-ForbiddenCallsU $sample)
    Check 'y) detecteur : repere taskkill, Stop-Process qualifie, Start-Process hors fonction autorisee, Process statique (x2), iex, Remove-Item -Recurse hors fonction autorisee, reseau' {
        (@($fs | Where-Object { $_ -eq 'taskkill' }).Count -eq 1) -and (@($fs | Where-Object { $_ -eq 'Stop-Process' }).Count -eq 1) -and (@($fs | Where-Object { $_ -eq 'Start-Process' }).Count -eq 1) -and
        (@($fs | Where-Object { $_ -eq 'Process-static' }).Count -eq 2) -and ($fs -contains 'Invoke-Expression') -and (@($fs | Where-Object { $_ -eq 'Remove-Item-Recurse' }).Count -eq 1) -and ($fs -contains 'network')
    } { $fs -join ',' }
    $real = @(Find-ForbiddenCallsU $ScriptText)
    Check 'y) uninstall-windows.ps1 : pas de taskkill' { $real -notcontains 'taskkill' } { $real -join ',' }
    Check 'y) uninstall-windows.ps1 : Stop-Process seulement dans Stop-DiscordAndWait, jamais qualifie par module' { $real -notcontains 'Stop-Process' } { $real -join ',' }
    Check 'y) uninstall-windows.ps1 : Start-Process seulement dans Start-DiscordAgain' { $real -notcontains 'Start-Process' } { $real -join ',' }
    Check 'y) uninstall-windows.ps1 : ni [Diagnostics.Process]::Start/Kill/GetProcessesByName, ni Invoke-Expression (iex), ni acces reseau' { ($real -notcontains 'Process-static') -and ($real -notcontains 'Invoke-Expression') -and ($real -notcontains 'network') } { $real -join ',' }
    Check 'y) uninstall-windows.ps1 : Remove-Item -Recurse seulement dans Remove-InjectedAppDir' { $real -notcontains 'Remove-Item-Recurse' } { $real -join ',' }
    Check 'y) uninstall-windows.ps1 : plus de code mort (Test-BdOwnFile, Test-BdOwnDir, custom.css) : les reglages ne sont jamais classes comme fichiers a supprimer' { $ScriptText -notmatch 'Test-BdOwnFile|Test-BdOwnDir|custom\.css' } { 'code mort present' }
    Check 'y) Start-DiscordAgain : TOUS les Say sont dans un try (un tube ferme ne doit pas empecher la relance)' {
        $errs2 = $null; $tok2 = $null
        $ast2 = [System.Management.Automation.Language.Parser]::ParseInput($ScriptText, [ref]$tok2, [ref]$errs2)
        $fn2 = $ast2.Find({ param($n) ($n -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and ($n.Name -eq 'Start-DiscordAgain') }, $true)
        $says = @($fn2.FindAll({ param($n) ($n -is [System.Management.Automation.Language.CommandAst]) -and ($n.GetCommandName() -eq 'Say') }, $true))
        $allIn = ($says.Count -gt 0)
        foreach ($sy in $says) {
            $in = $false; $pp = $sy.Parent
            while ($pp -and ($pp -ne $fn2)) { if ($pp -is [System.Management.Automation.Language.TryStatementAst]) { $in = $true }; $pp = $pp.Parent }
            if (-not $in) { $allIn = $false }
        }
        $allIn
    } { 'un Say de Start-DiscordAgain est hors try' }
}

# =====================================================================================
# w) temoin de non-contamination + stub piege
# =====================================================================================
Run-Section 'w' 2 {
    $after = Get-RealWitness
    Check 'w) vrai Discord inchange (processus principal, dossiers app-*, resources\app, .asar, BetterDiscord, plugins.json, plugin Wizz)' { $after -eq $WitnessBefore } { "AVANT:`n" + $WitnessBefore + "`nAPRES:`n" + $after }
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
