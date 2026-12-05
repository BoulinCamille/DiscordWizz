# Tests de install/install-windows.ps1 sur des arborescences FACTICES (jamais le vrai Discord).
# Usage (depuis Windows ou WSL) :
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File test\install-windows.test.ps1
# Ou via Node : node test/install-windows.test.mjs
# Le seul installateur teste est install\install-windows.ps1 (chemin resolu relativement au depot) :
# aucun parametre ne permet d'en viser un autre.
#
# SURE PAR CONSTRUCTION :
#  - des les premieres lignes, et pour TOUTE la session : %LOCALAPPDATA% / %APPDATA% / %TEMP% pointent
#    vers un arbre factice neuf, WIZZ_NO_PROCESS=1, WIZZ_NO_NETWORK=1, WIZZ_BDCLI_PATH = stub piege
#    (marqueur + exit 1). Rien de cela n'est retire avant la fin.
#  - RESEAU : sous Windows PowerShell 5.1, HTTPS_PROXY & co n'ont AUCUN effet sur Invoke-WebRequest.
#    La protection reelle est : [Net.WebRequest]::DefaultWebProxy = proxy mort 127.0.0.1:9 (processus
#    courant), une fonction Invoke-WebRequest qui leve une erreur a la portee du script de test (les
#    espions de section la masquent localement), et la variable WIZZ_NO_NETWORK=1 lue par
#    Test-Network et Get-Bdcli (heritee par tous les processus enfants).
#  - LISTE BLANCHE : le script teste refuse WIZZ_LOCALAPPDATA / WIZZ_APPDATA sans fichier marqueur
#    .wizz-fake-root, que seul ce harnais cree dans ses arborescences factices.
#  - seule exception pour les processus : les scenarios a espions (section x) passent WIZZ_NO_PROCESS a 0
#    le temps d'un appel, APRES avoir verifie que Get-Process / Stop-Process / Start-Process / Start-Sleep /
#    Get-Date / Invoke-Bdcli sont bien remplaces par des fonctions espionnes ; remis a 1 dans un finally.
#  - temoin de non-contamination : etat (lecture seule) du vrai Discord avant/apres ; difference = echec.
# Code de sortie : 0 si tout passe ET si le nombre d'assertions est celui attendu, 1 sinon.
param()

$ErrorActionPreference = 'Stop'

# =====================================================================================
# 0) PROTECTIONS - avant tout chargement du script, avant toute lecture du vrai systeme
# =====================================================================================
# Le seul installateur teste : install\install-windows.ps1 relatif au depot (pas de parametre).
$ScriptPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\install\install-windows.ps1'))
if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
    Write-Host ('FAIL  installateur introuvable : ' + $ScriptPath)
    exit 1
}
# Avant TOUT dot-sourcing ou execution : le script doit porter les marqueurs de securite attendus.
$ScriptText = [IO.File]::ReadAllText($ScriptPath)
foreach ($marker in @('WIZZ_NO_PROCESS', 'WIZZ_LIB_ONLY', 'Get-EnvGuardErrorFromEnv')) {
    if (-not $ScriptText.Contains($marker)) {
        Write-Host ('FAIL  le script a tester ne contient pas le marqueur de securite "' + $marker + '" : abandon, rien n''a ete execute.')
        exit 1
    }
}

# Nettoyage des dossiers wizz-test-* ORPHELINS (plus d'un jour), uniquement dans le TEMP, uniquement ce motif.
# (Fait AVANT de rediriger TEMP vers l'arbre factice.)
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
# Reseau coupe pour de vrai dans CE processus (HTTPS_PROXY est ignore par PS 5.1) :
[Net.WebRequest]::DefaultWebProxy = New-Object Net.WebProxy('http://127.0.0.1:9')
function Invoke-WebRequest { throw 'reseau interdit en test' }

$PsExe = if (Get-Command powershell.exe -ErrorAction SilentlyContinue) { 'powershell.exe' } else { 'powershell' }
$script:Pass = 0; $script:Fail = 0; $script:Skip = 0; $script:Declared = 0; $script:Meta = 0
$PluginText = "/**`n * @name Wizz`n */`nconsole.log('wizz test ' + 'x' * 3);`n"

# =====================================================================================
# Temoin de non-contamination (LECTURE SEULE du vrai systeme)
# Compare : le processus principal Discord (le plus ancien, car Electron recree ses processus annexes),
# l'ensemble des dossiers app-* avec/sans resources\app (+ app\index.js, betterdiscord.app.asar),
# plugins.json et la presence du vrai plugins\Wizz.plugin.js.
# =====================================================================================
function Get-RealWitness {
    $sb = New-Object System.Text.StringBuilder
    $rl = [Environment]::GetFolderPath('LocalApplicationData')   # vrai dossier (API OS, pas la variable factice)
    $ra = [Environment]::GetFolderPath('ApplicationData')
    $disc = Join-Path $rl 'Discord'
    if (Test-Path -LiteralPath $disc -PathType Container) {
        foreach ($d in @(Get-ChildItem -LiteralPath $disc -Directory -Filter 'app-*' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $r0 = Join-Path $d.FullName 'resources'
            [void]$sb.AppendLine('res|' + $d.Name + '|app=' + (Test-Path -LiteralPath (Join-Path $r0 'app')) + '|index.js=' + (Test-Path -LiteralPath (Join-Path $r0 'app\index.js')) + '|bdasar=' + (Test-Path -LiteralPath (Join-Path $r0 'betterdiscord.app.asar')))
        }
    } else { [void]$sb.AppendLine('discord-dir-absent') }
    $pj = Join-Path $ra 'BetterDiscord\data\stable\plugins.json'
    if (Test-Path -LiteralPath $pj -PathType Leaf) {
        $hh = '?'; try { $hh = (Get-FileHash -LiteralPath $pj -Algorithm SHA256).Hash } catch { }
        [void]$sb.AppendLine('plugins.json|' + $hh)
    } else { [void]$sb.AppendLine('plugins.json|absent') }
    [void]$sb.AppendLine('wizz-plugin|' + (Test-Path -LiteralPath (Join-Path $ra 'BetterDiscord\plugins\Wizz.plugin.js')))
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
# Une assertion = un scriptblock : toute exception devient un FAIL (jamais une assertion perdue).
function Check([string]$name, [scriptblock]$cond, [scriptblock]$detail = { '' }) {
    $ok = $false
    try { $ok = [bool](& $cond) } catch { Report $name $false ('exception : ' + $_.Exception.Message); return }
    $d = ''
    if (-not $ok) { try { $d = [string](& $detail) } catch { $d = 'detail illisible : ' + $_.Exception.Message } }
    Report $name $ok $d
}
# Une section declare le nombre d'assertions attendu ; un ecart (ou une exception) = FAIL meta.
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

function New-Case([string]$name, [bool]$withPlugin = $true) {
    $c = [pscustomobject]@{ Root = Join-Path $Base $name }
    $c | Add-Member Local (Join-Path $c.Root 'local')
    $c | Add-Member App (Join-Path $c.Root 'appdata')
    $c | Add-Member Pkg (Join-Path $c.Root 'pkg')
    $c | Add-Member Marker (Join-Path $c.Root 'bdcli-called.txt')
    New-Item -ItemType Directory -Path $c.Local, $c.App, $c.Pkg -Force | Out-Null
    # Marqueurs de la liste blanche : sans eux, le script refuse ces dossiers.
    [IO.File]::WriteAllText((Join-Path $c.Local '.wizz-fake-root'), 'x')
    [IO.File]::WriteAllText((Join-Path $c.App '.wizz-fake-root'), 'x')
    Copy-Item -LiteralPath $ScriptPath -Destination (Join-Path $c.Pkg 'install-windows.ps1')
    if ($withPlugin) { [IO.File]::WriteAllText((Join-Path $c.Pkg 'Wizz.plugin.js'), $PluginText) }
    return $c
}
function New-Discord($c, [string]$ver, [bool]$injected) {
    $res = Join-Path $c.Local ('Discord\app-' + $ver + '\resources')
    New-Item -ItemType Directory -Path $res -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), 'asar')
    if ($injected) { Add-BdFiles $c $res }
    return $res
}
function Add-BdFiles($c, [string]$res) {
    New-Item -ItemType Directory -Path (Join-Path $res 'app') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $res 'app\index.js'), 'x')
    [IO.File]::WriteAllText((Join-Path $res 'betterdiscord.app.asar'), 'x')
    New-Item -ItemType Directory -Path (Join-Path $c.App 'BetterDiscord\data') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $c.App 'BetterDiscord\data\betterdiscord.asar'), 'asarcontent')
}
function Hash-Of([string]$p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
    return ''
}
# Stub bdcli (.cmd) : ecrit un marqueur, cree eventuellement les fichiers (tous, ou seulement app\index.js
# si $partial), sort avec $exit. Le stub vit dans le dossier du test, jamais ailleurs.
function New-Stub($c, [string]$res, [bool]$createFiles, [int]$exit, [bool]$partial = $false) {
    $stub = Join-Path $c.Root 'bdcli-stub.cmd'
    $l = @('@echo off', ('echo called args=%* > "' + $c.Marker + '"'), 'echo stub bdcli output line')
    if ($createFiles) {
        $bd = Join-Path $c.App 'BetterDiscord'
        $l += @(('mkdir "' + $res + '\app" 2>nul'), ('echo x > "' + $res + '\app\index.js"'))
        if (-not $partial) {
            $l += @(
                ('echo x > "' + $res + '\betterdiscord.app.asar"'),
                ('mkdir "' + $bd + '\data" 2>nul'),
                ('echo asarcontent > "' + $bd + '\data\betterdiscord.asar"')
            )
        }
    }
    $l += ('exit /b ' + $exit)
    [IO.File]::WriteAllText($stub, ($l -join "`r`n") + "`r`n")
    return $stub
}
# Stub bdcli a options (scenarios de remise en etat) : Rename (app.asar -> betterdiscord.app.asar),
# AppIndex (resources\app\index.js), DataDirs (BetterDiscord\data\stable\settings.json),
# DataAsar (data\betterdiscord.asar), EmptyDirs (plugins\ et themes\ vides), Exit.
function New-StubEx($c, [string]$res, [hashtable]$o) {
    $stub = Join-Path $c.Root ('bdcli-stub-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.cmd')
    $bd = Join-Path $c.App 'BetterDiscord'
    $l = @('@echo off', ('echo called args=%* > "' + $c.Marker + '"'), 'echo stub bdcli output line')
    if ($o.Rename) { $l += ('ren "' + $res + '\app.asar" betterdiscord.app.asar') }
    if ($o.AppIndex) { $l += @(('mkdir "' + $res + '\app" 2>nul'), ('echo x > "' + $res + '\app\index.js"')) }
    if ($o.DataDirs) { $l += @(('mkdir "' + $bd + '\data\stable" 2>nul'), ('echo {} > "' + $bd + '\data\stable\settings.json"')) }
    if ($o.DataAsar) { $l += @(('mkdir "' + $bd + '\data" 2>nul'), ('echo asarcontent > "' + $bd + '\data\betterdiscord.asar"')) }
    if ($o.EmptyDirs) { $l += @(('mkdir "' + $bd + '\plugins" 2>nul'), ('mkdir "' + $bd + '\themes" 2>nul')) }
    $l += ('exit /b ' + [int]$o.Exit)
    [IO.File]::WriteAllText($stub, ($l -join "`r`n") + "`r`n")
    return $stub
}
# Positionne des variables d'environnement (processus courant), les restaure ensuite (valeur d'origine,
# ou suppression si elles n'existaient pas). Les protections de la section 0 sont donc rendues telles quelles.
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
# Controle par arbre syntaxique : la garde WIZZ_LIB_ONLY avec return est au niveau du script, apres toutes les
# fonctions et avant tout point d'entree (Invoke-Main, exit). Renvoie '' si OK, sinon la raison.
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
function Invoke-Install($c, [string]$stub, [hashtable]$extra = @{}) {
    $vars = @{ WIZZ_LOCALAPPDATA = $c.Local; WIZZ_APPDATA = $c.App; WIZZ_SKIP_NETCHECK = '1'; WIZZ_NO_PAUSE = '1'; WIZZ_ALLOW_ADMIN = '1' }
    # SECURITE : sans stub explicite, on impose un stub piege propre au cas (jamais le vrai bdcli).
    if (-not $stub) { $stub = New-Stub $c $null $false 1 }
    $vars['WIZZ_BDCLI_PATH'] = $stub
    foreach ($k in @($extra.Keys)) { $vars[$k] = $extra[$k] }
    $old = Set-EnvTemp $vars
    try {
        $out = & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $c.Pkg 'install-windows.ps1') 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        Restore-Env $old
    }
    return [pscustomobject]@{ Code = $code; Out = $out }
}
function Plugin-Path($c) { Join-Path $c.App 'BetterDiscord\plugins\Wizz.plugin.js' }
function Same-Hash($c) {
    $p = Plugin-Path $c
    if (-not (Test-Path -LiteralPath $p)) { return $false }
    return ((Get-FileHash $p).Hash -eq (Get-FileHash (Join-Path $c.Pkg 'Wizz.plugin.js')).Hash)
}
# Chargement des fonctions du script : dans chaque section (portee locale, sans fuite) :
#   $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }; try { . $ScriptPath } finally { Restore-Env $o }

# =====================================================================================
# p) protections effectivement en place (en $ErrorActionPreference = 'Stop' ; echec = arret immediat)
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

# ---- a) analyse syntaxique ----
Run-Section 'a' 5 {
    foreach ($f in @($ScriptPath, $PSCommandPath)) {
        $ff = $f
        Check ('a) syntaxe ' + (Split-Path -Leaf $ff)) {
            $errs = $null; $tok = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($ff, [ref]$tok, [ref]$errs)
            $script:LastParseErrs = ($errs | ForEach-Object { $_.Message }) -join '; '
            $errs.Count -eq 0
        } { $script:LastParseErrs }
    }
    $bytes = $null
    $bytes = [IO.File]::ReadAllBytes($ScriptPath)
    Check 'a) ps1 ASCII pur' { $bytes.Length -gt 0 -and @($bytes | Where-Object { $_ -gt 127 }).Count -eq 0 } { 'octets non ASCII' }
    Check 'a) ps1 en CRLF' { $t = [IO.File]::ReadAllText($ScriptPath); $t.Contains("`r`n") -and ($t -notmatch "[^`r]`n") } { 'fins de ligne non CRLF' }
    Check 'a) .bat appelle powershell.exe par son chemin complet (System32)' {
        $b = Join-Path (Split-Path -Parent $ScriptPath) 'install-windows.bat'
        (Get-Content -Raw -LiteralPath $b) -match [regex]::Escape('System32\WindowsPowerShell\v1.0\powershell.exe')
    } { '.bat introuvable ou appel non qualifie' }
}

# ---- b) Discord absent ----
Run-Section 'b' 3 {
    $c = New-Case 'b-no-discord'
    $r = Invoke-Install $c $null
    Check 'b) Discord absent -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code }
    Check 'b) Discord absent -> rien cree' { -not (Test-Path (Join-Path $c.App 'BetterDiscord')) } { 'BetterDiscord cree' }
    Check 'b) Discord absent -> message clair' { $r.Out -match 'Installe Discord depuis discord.com' } { $r.Out }
}

# ---- c) deja installe : bdcli non appele ----
Run-Section 'c' 4 {
    $c = New-Case 'c-installed'
    $res = New-Discord $c '1.0.9' $true
    $stub = New-Stub $c $res $true 0
    $r = Invoke-Install $c $stub
    Check 'c) deja installe -> code 0' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'c) bdcli NON appele' { -not (Test-Path $c.Marker) } { 'marqueur present' }
    Check 'c) plugin copie + hash identique' { Same-Hash $c } { 'copie absente ou differente' }
    Check 'c) message activation (Parametres > Plugins)' { $r.Out -match 'Parametres > Plugins' } { $r.Out }
}

# ---- d) dossier BD present mais app-X plus recent non injecte ----
Run-Section 'd' 3 {
    $c = New-Case 'd-stale'
    $old = New-Discord $c '1.0.9' $true
    $new = New-Discord $c '1.0.10' $false
    $stub = New-Stub $c $new $true 0
    $r = Invoke-Install $c $stub
    Check 'd) app plus recent non injecte -> bdcli appele, args = install --channel stable' {
        (Test-Path $c.Marker) -and ([IO.File]::ReadAllText($c.Marker) -match 'install --channel stable')
    } { 'marqueur absent ou args differents' }
    Check 'd) succes + plugin copie' { $r.Code -eq 0 -and (Same-Hash $c) } { 'code=' + $r.Code }
    Check 'd) message "Ne ferme pas cette fenetre" affiche avant bdcli' { $r.Out -match 'Ne ferme pas cette fenetre' } { $r.Out }
}

# ---- e) plusieurs app-* : comparaison numerique ----
Run-Section 'e' 1 {
    $c = New-Case 'e-multi'
    $null = New-Discord $c '1.0.9' $false
    $r10 = New-Discord $c '1.0.10' $false
    $null = New-Item -ItemType Directory -Path (Join-Path $c.Local 'Discord\app-1.0.11\resources') -Force  # sans asar : ignore
    $stub = New-Stub $c $r10 $false 1
    $r = Invoke-Install $c $stub
    Check 'e) app-1.0.10 choisi (numerique, > 1.0.9, app-1.0.11 vide ignore)' { $r.Out -match [regex]::Escape('app-1.0.10\resources') } { $r.Out }
}

# ---- f) ecriture refusee ----
Run-Section 'f' 3 {
    $c = New-Case 'f-denied'
    $res = New-Discord $c '1.0.9' $false
    $stub = New-Stub $c $res $true 0
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls.exe $res /deny ($user + ':(WD,AD)') | Out-Null
    $probeOk = $true
    try { [IO.File]::WriteAllText((Join-Path $res '.probe'), 'x'); Remove-Item (Join-Path $res '.probe') -Force } catch { $probeOk = $false }
    try {
        if ($probeOk) {
            Skip 'f) ecriture refusee -> code 1' 'ACL deny sans effet sur ce dossier'
            Skip 'f) bdcli NON appele' 'ACL deny sans effet sur ce dossier'
            Skip 'f) message droits' 'ACL deny sans effet sur ce dossier'
        } else {
            $r = Invoke-Install $c $stub
            Check 'f) ecriture refusee -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code }
            Check 'f) bdcli NON appele' { -not (Test-Path $c.Marker) } { 'marqueur present' }
            Check 'f) message droits' { $r.Out -match 'impossible d.ecrire' } { $r.Out }
        }
    } finally {
        & icacls.exe $res /remove:d $user | Out-Null
    }
}

# ---- g) stubs bdcli ----
Run-Section 'g' 9 {
    $c = New-Case 'g1-ok'
    $res = New-Discord $c '1.0.9' $false
    $r = Invoke-Install $c (New-Stub $c $res $true 0)
    Check 'g1) stub cree les fichiers -> code 0' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'g1) plugin copie + hash' { Same-Hash $c } { 'copie' }
    Check 'g1) sortie du stub affichee' { $r.Out -match 'stub bdcli output line' } { $r.Out }

    $c = New-Case 'g2-fail'
    $res = New-Discord $c '1.0.9' $false
    $r = Invoke-Install $c (New-Stub $c $res $false 1)
    Check 'g2) stub exit 1 sans fichiers -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code }
    Check 'g2) plugin NON copie' { -not (Test-Path (Plugin-Path $c)) } { 'plugin copie malgre l echec' }
    Check 'g2) journal mentionne' { $r.Out -match 'Journal : ' } { $r.Out }

    $c = New-Case 'g3-warn'
    $res = New-Discord $c '1.0.9' $false
    $r = Invoke-Install $c (New-Stub $c $res $true 1)
    Check 'g3) stub exit 1 mais fichiers OK -> code 0' { $r.Code -eq 0 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'g3) avertissement affiche (et aucune remise en etat)' { ($r.Out -match 'AVERTISSEMENT') -and ($r.Out -notmatch 'remise de Discord') } { $r.Out }
    Check 'g3) plugin copie' { Same-Hash $c } { 'copie' }
}

# ---- h) verification de hash + Get-Bdcli (fonctions isolees, AUCUN reseau) ----
Run-Section 'h' 9 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $h = Join-Path $Base 'h'; New-Item -ItemType Directory -Path $h -Force | Out-Null
    $bad = Join-Path $h 'bad.zip'; [IO.File]::WriteAllText($bad, 'contenu corrompu')
    $amd = $BdcliAssets['amd64'].Sha256
    Check 'h) fichier corrompu -> hash refuse' { -not (Test-FileSha256 $bad $amd) } { 'accepte a tort' }
    $good = Join-Path $h 'good.bin'; [IO.File]::WriteAllText($good, 'abc')
    $abc = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    Check 'h) hash correct accepte (majuscules aussi)' { (Test-FileSha256 $good $abc) -and (Test-FileSha256 $good $abc.ToUpper()) } { 'refuse a tort' }
    Check 'h) fichier absent -> refuse' { -not (Test-FileSha256 (Join-Path $h 'nope') $abc) } { 'accepte' }

    # WIZZ_NO_NETWORK=1 (valeur du harnais) : Get-Bdcli leve AVANT tout telechargement.
    $webLog = @{ Uri = $null; Calls = 0 }
    function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $Method) $webLog.Calls++ }
    $thrown0 = $null
    try { $null = Get-Bdcli $h } catch { $thrown0 = $_.Exception.Message }
    Check 'h) WIZZ_NO_NETWORK=1 -> Get-Bdcli leve une erreur, aucun telechargement tente' { ($thrown0 -match 'WIZZ_NO_NETWORK') -and ($webLog.Calls -eq 0) } { 'thrown=' + $thrown0 + ' calls=' + $webLog.Calls }

    # Les scenarios suivants utilisent un Invoke-WebRequest ESPION local : on leve WIZZ_NO_NETWORK le temps de la section.
    $oldNet = Set-EnvTemp @{ WIZZ_NO_NETWORK = $null }
    $oldArch = Set-EnvTemp @{ PROCESSOR_ARCHITECTURE = 'AMD64'; PROCESSOR_ARCHITEW6432 = '' }
    try {
        # Telechargement simule corrompu : doit abandonner et supprimer le zip.
        function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $Method) $webLog.Uri = $Uri; $webLog.Calls++; [IO.File]::WriteAllText($OutFile, 'corrompu') }
        $thrown = $null
        try { $null = Get-Bdcli $h } catch { $thrown = $_.Exception.Message }
        Check 'h) Get-Bdcli telechargement corrompu -> abandon (SHA256)' { $thrown -match 'SHA256' } { 'thrown=' + $thrown }
        Check 'h) zip corrompu supprime, rien extrait' { (-not (Test-Path (Join-Path $h 'bdcli_1.0.0_windows_amd64.zip'))) -and (-not (Test-Path (Join-Path $h 'bdcli-extract'))) } { 'zip ou extraction presents' }

        # Chemin nominal : zip local contenant un faux bdcli.exe, table des hash reecrite, telechargement simule.
        $stage = Join-Path $h 'stage\bdcli-win'
        New-Item -ItemType Directory -Path $stage -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $stage 'bdcli.exe'), 'FAKE-BDCLI')
        $zipSrc = Join-Path $h 'fake-src.zip'
        Compress-Archive -Path $stage -DestinationPath $zipSrc -Force
        $BdcliAssets['amd64'] = @{ File = 'fake-bdcli.zip'; Sha256 = (Get-FileHash -LiteralPath $zipSrc -Algorithm SHA256).Hash }
        function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $Method) $webLog.Uri = $Uri; $webLog.Calls++; Copy-Item -LiteralPath $zipSrc -Destination $OutFile -Force }
        $h2 = Join-Path $Base 'h2'; New-Item -ItemType Directory -Path $h2 -Force | Out-Null
        $webLog.Calls = 0
        $exe = $null; $thrown2 = $null
        try { $exe = Get-Bdcli $h2 } catch { $thrown2 = $_.Exception.Message }
        Check 'h) Get-Bdcli nominal : hash OK -> extraction -> bdcli.exe trouve' { ($null -eq $thrown2) -and $exe -and ([string]$exe -match 'bdcli\.exe$') -and (Test-Path -LiteralPath $exe -PathType Leaf) } { 'exe=' + $exe + ' thrown=' + $thrown2 }
        Check 'h) Get-Bdcli nominal : contenu extrait = faux bdcli' { [IO.File]::ReadAllText($exe) -eq 'FAKE-BDCLI' } { 'contenu different' }
        Check 'h) Get-Bdcli nominal : telechargement simule appele une fois avec l URL GitHub attendue' { ($webLog.Calls -eq 1) -and ($webLog.Uri -eq ($BdcliBase + 'fake-bdcli.zip')) } { 'calls=' + $webLog.Calls + ' uri=' + $webLog.Uri }
    } finally {
        Restore-Env $oldArch
        Restore-Env $oldNet
    }
}

# ---- n) Test-Network avec sondes simulees ----
Run-Section 'n' 4 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    if (-not ('WizzFakeHttpEx' -as [type])) {
        Add-Type -TypeDefinition 'public class WizzFakeHttpEx : System.Exception { public object Response; public WizzFakeHttpEx(string m, object r) : base(m) { Response = r; } }'
    }
    $probe = @{ Mode = 'ok'; Calls = 0 }
    function Invoke-WebRequest { param($Uri, [switch]$UseBasicParsing, $Method, $TimeoutSec)
        $probe.Calls++
        if ($probe.Mode -eq 'fail') { throw 'sonde simulee : pas de reseau' }
        if ($probe.Mode -eq 'http') { throw (New-Object WizzFakeHttpEx 'HTTP 403 simule', ([pscustomobject]@{ StatusCode = 403 })) }
        return $null
    }
    # WIZZ_NO_NETWORK=1 (valeur du harnais) : Test-Network leve, la sonde n'est jamais appelee.
    $thrownN = $null
    try { $null = Test-Network } catch { $thrownN = $_.Exception.Message }
    Check 'n) WIZZ_NO_NETWORK=1 -> Test-Network leve une erreur, sonde non appelee' { ($thrownN -match 'WIZZ_NO_NETWORK') -and ($probe.Calls -eq 0) } { 'thrown=' + $thrownN + ' calls=' + $probe.Calls }
    $oldNet = Set-EnvTemp @{ WIZZ_NO_NETWORK = $null }
    try {
        $probe.Mode = 'ok';   $rOk = Test-Network
        $probe.Mode = 'fail'; $rFail = Test-Network
        $probe.Mode = 'http'; $rHttp = Test-Network
    } finally {
        Restore-Env $oldNet
    }
    Check 'n) Test-Network : sonde OK -> true' { $rOk -eq $true } { [string]$rOk }
    Check 'n) Test-Network : echec sans reponse HTTP -> false' { $rFail -eq $false } { [string]$rFail }
    Check 'n) Test-Network : erreur HTTP (reponse recue) -> true' { $rHttp -eq $true } { [string]$rHttp }
}

# ---- q) garde-fou du mode test : liste blanche (B1.2 / I4) ----
Run-Section 'q' 18 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $RL = 'C:\Users\Reel\AppData\Local'; $RA = 'C:\Users\Reel\AppData\Roaming'
    $q = Join-Path $Base 'q'
    $gL = Join-Path $q 'L'; $gA = Join-Path $q 'A'; $gN = Join-Path $q 'N'; $gD = Join-Path $q 'D'
    New-Item -ItemType Directory -Path $gL, $gA, $gN, $gD -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $gL '.wizz-fake-root'), 'x')
    [IO.File]::WriteAllText((Join-Path $gA '.wizz-fake-root'), 'x')
    New-Item -ItemType Directory -Path (Join-Path $gD '.wizz-fake-root') -Force | Out-Null   # marqueur = DOSSIER : invalide
    $fb = Join-Path $q 'bdcli.cmd'
    $e1 = Get-EnvGuardError $gL '' $fb $RL $RA
    $e2 = Get-EnvGuardError '' $gA $fb $RL $RA
    $e3 = Get-EnvGuardError $gL $gA '' $RL $RA
    $e4 = Get-EnvGuardError $gL $gA $fb $RL $RA
    $e5 = Get-EnvGuardError '' '' '' $RL $RA
    $e6 = Get-EnvGuardError 'c:\users\reel\appdata\LOCAL\' $gA $fb $RL $RA
    $e7 = Get-EnvGuardError $gL 'C:\Users\Reel\AppData\Roaming' $fb $RL $RA
    $e8 = Get-EnvGuardError '' '' $fb $RL $RA
    $e9 = Get-EnvGuardError $gN $gA $fb $RL $RA
    $e10 = Get-EnvGuardError $gL $gN $fb $RL $RA
    $e11 = Get-EnvGuardError $gD $gA $fb $RL $RA
    Check 'q) seulement WIZZ_LOCALAPPDATA -> refus' { $e1 -match 'ENSEMBLE' } { [string]$e1 }
    Check 'q) seulement WIZZ_APPDATA -> refus' { $e2 -match 'ENSEMBLE' } { [string]$e2 }
    Check 'q) LOCALAPPDATA+APPDATA sans WIZZ_BDCLI_PATH -> refus' { $e3 -match 'WIZZ_BDCLI_PATH' } { [string]$e3 }
    Check 'q) trio factice complet avec marqueurs -> accepte' { $null -eq $e4 } { [string]$e4 }
    Check 'q) aucune variable WIZZ_* (usage normal, chemins reels) -> accepte' { $null -eq $e5 } { [string]$e5 }
    Check 'q) WIZZ_LOCALAPPDATA = vrai LOCALAPPDATA (casse/slash final differents) -> refus' { $e6 -match 'VRAI' } { [string]$e6 }
    Check 'q) WIZZ_APPDATA = vrai APPDATA -> refus' { $e7 -match 'VRAI' } { [string]$e7 }
    Check 'q) WIZZ_BDCLI_PATH defini SEUL -> refus' { $e8 -match 'seul' } { [string]$e8 }
    Check 'q) WIZZ_LOCALAPPDATA sans marqueur .wizz-fake-root -> refus (liste blanche)' { $e9 -match 'marqueur' } { [string]$e9 }
    Check 'q) WIZZ_APPDATA sans marqueur .wizz-fake-root -> refus (liste blanche)' { $e10 -match 'marqueur' } { [string]$e10 }
    Check 'q) marqueur qui est un DOSSIER (pas un fichier) -> refus' { $e11 -match 'marqueur' } { [string]$e11 }
    # Executions reelles (processus enfants) : refus immediat, sortie 1, stub piege jamais appele.
    $c = New-Case 'q-guard'
    $r = Invoke-Install $c $null @{ WIZZ_APPDATA = $null }
    Check 'q) enfant : WIZZ_LOCALAPPDATA sans WIZZ_APPDATA -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'q) enfant : message clair (ensemble)' { $r.Out -match 'ENSEMBLE' } { $r.Out }
    Check 'q) enfant : marqueur du stub piege ABSENT' { (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
    $c = New-Case 'q-bdcli-alone'
    $r = Invoke-Install $c $null @{ WIZZ_LOCALAPPDATA = $null; WIZZ_APPDATA = $null }
    Check 'q) enfant : WIZZ_BDCLI_PATH seul -> code 1 et message' { ($r.Code -eq 1) -and ($r.Out -match 'WIZZ_BDCLI_PATH') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'q) enfant (BDCLI seul) : stub piege ABSENT' { (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
    $c = New-Case 'q-nomarker'
    $r = Invoke-Install $c $null @{ WIZZ_LOCALAPPDATA = $gN }
    Check 'q) enfant : WIZZ_LOCALAPPDATA sans marqueur -> code 1 et message' { ($r.Code -eq 1) -and ($r.Out -match 'marqueur') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'q) enfant (sans marqueur) : stub piege ABSENT' { (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
}

# ---- s) Invoke-Bdcli : delai maximum + code de sortie (stubs locaux uniquement) ----
Run-Section 's' 4 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    # Un sous-dossier DISTINCT par appel d'Invoke-Bdcli (fichiers de sortie jamais partages -> pas de verrouillage).
    $w = Join-Path $Base 's'; New-Item -ItemType Directory -Path $w -Force | Out-Null
    $w1 = Join-Path $w 'call-slow'; $w2 = Join-Path $w 'call-fast'
    New-Item -ItemType Directory -Path $w1, $w2 -Force | Out-Null
    $slow = Join-Path $w 'slow.cmd'
    [IO.File]::WriteAllText($slow, "@echo off`r`nping -n 30 127.0.0.1 >nul`r`nexit /b 0`r`n")
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $thrown = $null
    try { $null = Invoke-Bdcli $slow $w1 (Join-Path $w1 'slow.log') 2000 } catch { $thrown = $_.Exception.Message }
    $sw.Stop()
    Check 'si) bdcli trop lent -> erreur claire (delai)' { $thrown -match 'delai' } { 'thrown=' + $thrown }
    Check 'si) retour avant la fin naturelle du stub (< 25 s)' { $sw.Elapsed.TotalSeconds -lt 25 } { [string]$sw.Elapsed.TotalSeconds }
    $fast = Join-Path $w 'fast.cmd'
    [IO.File]::WriteAllText($fast, "@echo off`r`necho hi-from-stub`r`nexit /b 3`r`n")
    $log = Join-Path $w2 'fast.log'
    $rc = Invoke-Bdcli $fast $w2 $log 20000
    Check 'si) code de sortie du stub relu (ExitCode via Handle) = 3' { @($rc)[-1] -eq 3 } { 'rc=' + ($rc -join ',') }
    Check 'si) journal ecrit avec la sortie du stub' { [IO.File]::ReadAllText($log) -match 'hi-from-stub' } { 'journal' }
}

# ---- m) Merge-PluginState : casse, fichier verrouille, remplacement ----
Run-Section 'm' 4 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $d = Join-Path $Base 'm'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    $f1 = Join-Path $d 'p1.json'; [IO.File]::WriteAllText($f1, '{"wizz":false}')
    $r1 = Merge-PluginState $f1 'Wizz'
    Check 'm) cle "wizz" (autre casse) -> already, fichier inchange' { ($r1 -eq 'already') -and ([IO.File]::ReadAllText($f1) -eq '{"wizz":false}') } { 'r=' + $r1 }
    $f2 = Join-Path $d 'p2.json'; [IO.File]::WriteAllText($f2, '{"A":true}')
    $fs = [IO.File]::Open($f2, 'Open', 'Read', 'None')
    $r2 = $null; $ex2 = $null
    try { $r2 = Merge-PluginState $f2 'Wizz' } catch { $ex2 = $_.Exception.Message } finally { $fs.Close() }
    Check 'm) fichier verrouille -> unreadable, sans exception' { ($null -eq $ex2) -and ($r2 -eq 'unreadable') } { 'r=' + $r2 + ' ex=' + $ex2 }
    $f3 = Join-Path $d 'p3.json'; [IO.File]::WriteAllText($f3, '{"A":true}')
    $r3 = Merge-PluginState $f3 'Wizz'
    $j3 = $null; try { $j3 = [IO.File]::ReadAllText($f3) | ConvertFrom-Json } catch { }
    Check 'm) fichier existant -> added, A intact, Wizz=true' { ($r3 -eq 'added') -and $j3 -and ($j3.A -eq $true) -and ($j3.Wizz -eq $true) } { 'r=' + $r3 + ' cause=' + $script:MergeError }
    Check 'm) aucun fichier temporaire .wizz-tmp laisse' { -not (Test-Path ($f3 + '.wizz-tmp')) } { 'tmp present' }
}

# ---- i) dossier plugins absent -> cree ----
Run-Section 'i' 3 {
    $c = New-Case 'i-noplugins'
    $res = New-Discord $c '1.0.9' $true
    Check 'i) precondition : plugins absent' { -not (Test-Path (Join-Path $c.App 'BetterDiscord\plugins')) } { 'plugins existe deja' }
    $r = Invoke-Install $c $null
    Check 'i) dossier plugins cree + plugin copie' { $r.Code -eq 0 -and (Same-Hash $c) } { 'code=' + $r.Code }
    Check 'i) marqueur du stub piege ABSENT' { (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
}

# ---- j) source du plugin absente ----
Run-Section 'j' 2 {
    $c = New-Case 'j-nosrc' $false
    $null = New-Discord $c '1.0.9' $true
    $r = Invoke-Install $c $null
    Check 'j) Wizz.plugin.js absent -> code 1, rien cree dans plugins' { $r.Code -eq 1 -and -not (Test-Path (Join-Path $c.App 'BetterDiscord\plugins')) } { 'code=' + $r.Code }
    Check 'j) marqueur du stub piege ABSENT' { (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
}

# ---- k) pre-activation (plugins.json) ----
Run-Section 'k' 15 {
    $stateRel = 'BetterDiscord\data\stable\plugins.json'
    function Run-State($name, $initial, [bool]$bom) {
        $c = New-Case $name
        $null = New-Discord $c '1.0.9' $true
        $sf = Join-Path $c.App $stateRel
        if ($null -ne $initial) {
            New-Item -ItemType Directory -Path (Split-Path $sf) -Force | Out-Null
            [IO.File]::WriteAllText($sf, $initial, (New-Object Text.UTF8Encoding($bom)))
        }
        $r = Invoke-Install $c $null
        return [pscustomobject]@{ C = $c; R = $r; File = $sf }
    }
    $s = Run-State 'k1-missing' $null $false
    $j = $null; try { $j = Get-Content -Raw $s.File | ConvertFrom-Json } catch { }
    Check 'k1) plugins.json absent -> cree avec Wizz=true' { $s.R.Code -eq 0 -and $j -and $j.Wizz -eq $true } { $s.R.Out }
    $bytes = $null
    try { $bytes = [IO.File]::ReadAllBytes($s.File) } catch { }
    Check 'k1) ecrit sans BOM (fichier lu, non vide)' { $null -ne $bytes -and $bytes.Length -gt 0 -and -not ($bytes[0] -eq 0xEF) } { 'BOM present ou fichier illisible' }
    Check 'k1) marqueur du stub piege ABSENT' { (-not (Test-Path $s.C.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }

    $s = Run-State 'k2-merge' '{"Autre":true,"Eteint":false,"n":3}' $true
    $j = $null; try { $j = [IO.File]::ReadAllText($s.File).TrimStart([char]0xFEFF) | ConvertFrom-Json } catch { }
    Check 'k2) fusion : Wizz ajoute, autres cles intactes (fichier avec BOM)' { $j -and $j.Wizz -eq $true -and $j.Autre -eq $true -and $j.Eteint -eq $false -and $j.n -eq 3 } { [IO.File]::ReadAllText($s.File) + ' | sortie=' + $s.R.Out }
    Check 'k2) marqueur du stub piege ABSENT' { (-not (Test-Path $s.C.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }

    $orig = '{"Wizz":false,"Autre":true}'
    $s = Run-State 'k3-already' $orig $false
    Check 'k3) Wizz deja present (false) -> inchange' { [IO.File]::ReadAllText($s.File) -eq $orig } { [IO.File]::ReadAllText($s.File) }
    Check 'k3) marqueur du stub piege ABSENT' { (-not (Test-Path $s.C.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }

    foreach ($badJson in @('{ pas du json', '[1,2]', 'null', '"x"')) {
        $bj = $badJson
        $s = Run-State ('k4-' + [guid]::NewGuid().ToString('N').Substring(0, 6)) $bj $false
        Check ('k4) JSON illisible/non objet (' + $bj + ') -> fichier intact, plugin copie') {
            ([IO.File]::ReadAllText($s.File) -eq $bj) -and $s.R.Code -eq 0 -and (Same-Hash $s.C)
        } { [IO.File]::ReadAllText($s.File) }
        Check ('k4) marqueur du stub piege ABSENT (' + $bj + ')') { (-not (Test-Path $s.C.Marker)) -and (-not (Test-Path $TrapMarker)) } { 'stub piege appele' }
    }
}

# ---- r) injection partielle (I3) ----
Run-Section 'r' 11 {
    # r1 : bdcli cree seulement resources\app\index.js (dossier app NOUVEAU) -> echec, app supprime, Discord intact.
    $c = New-Case 'r1-partial-new'
    $res = New-Discord $c '1.0.9' $false
    $r = Invoke-Install $c (New-Stub $c $res $true 0 $true)
    Check 'r1) injection partielle -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'r1) le stub a bien ete appele (chemin bdcli exerce)' { Test-Path $c.Marker } { 'marqueur absent' }
    Check 'r1) dossier resources\app NOUVEAU supprime' { -not (Test-Path (Join-Path $res 'app')) } { 'app encore present' }
    Check 'r1) app.asar de Discord intact' { (Test-Path (Join-Path $res 'app.asar')) -and ([IO.File]::ReadAllText((Join-Path $res 'app.asar')) -eq 'asar') } { 'app.asar touche' }
    Check 'r1) plugin NON copie' { -not (Test-Path (Plugin-Path $c)) } { 'plugin copie' }

    # r2 : le dossier app EXISTAIT deja -> conserve, avec consigne de reparation manuelle.
    $c = New-Case 'r2-partial-existing'
    $res = New-Discord $c '1.0.9' $false
    New-Item -ItemType Directory -Path (Join-Path $res 'app') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $res 'app\old.txt'), 'avant')
    $r = Invoke-Install $c (New-Stub $c $res $true 0 $true)
    Check 'r2) app existant + injection partielle -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code }
    Check 'r2) dossier app preexistant CONSERVE (old.txt present)' { Test-Path (Join-Path $res 'app\old.txt') } { 'old.txt supprime' }
    Check 'r2) message de reparation manuelle (supprime ce dossier)' { $r.Out -match 'supprime ce dossier' } { $r.Out }

    # r3 : Remove-PartialInjection isole.
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'
    $t = Join-Path $Base 'r3'
    $rs = Join-Path $t 'resources'; New-Item -ItemType Directory -Path (Join-Path $rs 'app') -Force | Out-Null
    $x1 = Remove-PartialInjection $rs $false
    Check 'r3) app nouveau -> removed' { ($x1 -eq 'removed') -and -not (Test-Path (Join-Path $rs 'app')) } { [string]$x1 }
    New-Item -ItemType Directory -Path (Join-Path $rs 'app') -Force | Out-Null
    $x2 = Remove-PartialInjection $rs $true
    Check 'r3) app preexistant -> kept, non supprime' { ($x2 -eq 'kept') -and (Test-Path (Join-Path $rs 'app')) } { [string]$x2 }
    $notRes = Join-Path $t 'autre'; New-Item -ItemType Directory -Path (Join-Path $notRes 'app') -Force | Out-Null
    $x3 = Remove-PartialInjection $notRes $false
    Check 'r3) dossier parent pas nomme "resources" -> refus (failed), rien supprime' { ($x3 -eq 'failed') -and (Test-Path (Join-Path $notRes 'app')) } { [string]$x3 }
}

# =====================================================================================
# u) Remise en etat : fonctions appelees DIRECTEMENT sur des arborescences factices
# =====================================================================================
function New-UCase([string]$name) {
    $root = Join-Path $Base ('u-' + $name)
    $res = Join-Path $root 'local\Discord\app-1.0.9\resources'
    $app = Join-Path $root 'appdata'
    New-Item -ItemType Directory -Path $res, $app -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), ('ORIGINAL-ASAR-' * 300))
    return [pscustomobject]@{ Root = $root; Res = $res; App = $app; Local = (Join-Path $root 'local'); Bd = (Join-Path $app 'BetterDiscord') }
}
Run-Section 'u' 20 {
    $o = Set-EnvTemp @{ WIZZ_LIB_ONLY = '1' }
    try { . $ScriptPath } finally { Restore-Env $o }
    $ErrorActionPreference = 'Continue'

    # u1 : bdcli simule (renommage + app\index.js + arbre BetterDiscord) puis rollback complet.
    $u = New-UCase 'u1'
    $h0 = Hash-Of (Join-Path $u.Res 'app.asar')
    $snap = Get-InstallSnapshot $u.Res $u.App $u.Local
    Move-Item -LiteralPath (Join-Path $u.Res 'app.asar') -Destination (Join-Path $u.Res 'betterdiscord.app.asar')
    New-Item -ItemType Directory -Path (Join-Path $u.Res 'app') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Res 'app\index.js'), 'x')
    New-Item -ItemType Directory -Path (Join-Path $u.Bd 'data\stable'), (Join-Path $u.Bd 'plugins') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\betterdiscord.asar'), 'asar-bd')
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\stable\settings.json'), '{}')
    $rb = Invoke-InstallRollback $snap
    Check 'u1) rollback complet : verification contre le snapshot = OK, aucun ecart' { ($rb.Ok -eq $true) -and (@($rb.Diffs).Count -eq 0) } { ($rb.Diffs | ForEach-Object { $_.Msg }) -join ' | ' }
    Check 'u1) app.asar restaure (meme SHA256), betterdiscord.app.asar absent' { ((Hash-Of (Join-Path $u.Res 'app.asar')) -eq $h0) -and (-not (Test-Path (Join-Path $u.Res 'betterdiscord.app.asar'))) } { 'hash=' + (Hash-Of (Join-Path $u.Res 'app.asar')) }
    Check 'u1) resources\app et BetterDiscord (absents avant) supprimes' { (-not (Test-Path (Join-Path $u.Res 'app'))) -and (-not (Test-Path $u.Bd)) } { 'app ou BetterDiscord encore present' }

    # u2 (viii) : etat INCONNU -> rien supprime, rien renomme, signale.
    $u = New-UCase 'u2'
    $snap = Get-InstallSnapshot $u.Res $u.App $u.Local
    Remove-Item -LiteralPath (Join-Path $u.Res 'app.asar') -Force            # (le harnais seul simule la disparition)
    [IO.File]::WriteAllText((Join-Path $u.Res 'betterdiscord.app.asar'), 'AUTRE CONTENU INCONNU')
    $rb = Invoke-InstallRollback $snap
    Check 'u2) etat inconnu : app.asar NON restaure, betterdiscord.app.asar intact' { (-not (Test-Path (Join-Path $u.Res 'app.asar'))) -and ([IO.File]::ReadAllText((Join-Path $u.Res 'betterdiscord.app.asar')) -eq 'AUTRE CONTENU INCONNU') } { 'etat modifie' }
    Check 'u2) etat inconnu signale (avertissement "inconnu")' { @($rb.Warnings | Where-Object { $_ -match 'inconnu' }).Count -ge 1 } { ($rb.Warnings -join ' | ') }
    Check 'u2) ecart detecte : Ok = false avec reparation manuelle (renommer)' { ($rb.Ok -eq $false) -and (@($rb.Diffs | Where-Object { ($_.Msg -match 'app.asar a disparu') -and ($_.Repair -match 'renomme') }).Count -ge 1) } { ($rb.Diffs | ForEach-Object { $_.Msg + ' -> ' + $_.Repair }) -join ' | ' }
    Check 'u2) aucune action effectuee (liste d actions vide)' { @($rb.Actions).Count -eq 0 } { ($rb.Actions -join ' | ') }

    # u3 : racine BetterDiscord ABSENTE avant, mais contient un fichier utilisateur -> tout ou rien : rien supprime.
    $u = New-UCase 'u3'
    $snap = Get-InstallSnapshot $u.Res $u.App $u.Local
    New-Item -ItemType Directory -Path (Join-Path $u.Bd 'data'), (Join-Path $u.Bd 'plugins') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Bd 'plugins\Mien.plugin.js'), 'plugin utilisateur')
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\betterdiscord.asar'), 'asar-bd')
    $hp = Hash-Of (Join-Path $u.Bd 'plugins\Mien.plugin.js')
    $rb = Invoke-InstallRollback $snap
    Check 'u3) racine absente avant + fichier utilisateur : plugin intact (hash) ET aucun autre fichier supprime' { ((Hash-Of (Join-Path $u.Bd 'plugins\Mien.plugin.js')) -eq $hp) -and (Test-Path (Join-Path $u.Bd 'data\betterdiscord.asar')) } { 'fichier supprime ou modifie' }
    Check 'u3) avertissement "laisse en place"' { @($rb.Warnings | Where-Object { $_ -match 'laisse en place' }).Count -ge 1 } { ($rb.Warnings -join ' | ') }
    Check 'u3) ecart signale (Ok = false, dossier BetterDiscord encore la)' { ($rb.Ok -eq $false) -and (@($rb.Diffs | Where-Object { $_.Msg -match 'BetterDiscord' }).Count -ge 1) } { ($rb.Diffs | ForEach-Object { $_.Msg }) -join ' | ' }

    # u4 : fichier preexistant (plugins.json) modifie par bdcli : jamais retouche par le rollback, ecart signale.
    $u = New-UCase 'u4'
    New-Item -ItemType Directory -Path (Join-Path $u.Bd 'data\stable') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\stable\plugins.json'), '{"Utilisateur":true}')
    $snap = Get-InstallSnapshot $u.Res $u.App $u.Local
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\stable\plugins.json'), '{"Modifie":true}')
    $rb = Invoke-InstallRollback $snap
    Check 'u4) plugins.json preexistant modifie : laisse tel quel (jamais touche)' { [IO.File]::ReadAllText((Join-Path $u.Bd 'data\stable\plugins.json')) -eq '{"Modifie":true}' } { 'plugins.json retouche' }
    Check 'u4) ecart signale (Ok = false, plugins.json cite)' { ($rb.Ok -eq $false) -and (@($rb.Diffs | Where-Object { $_.Msg -match 'plugins\.json' }).Count -ge 1) } { ($rb.Diffs | ForEach-Object { $_.Msg }) -join ' | ' }

    # u5 : jamais d'exception, meme avec un snapshot absent ou vide.
    $thrown = $null; $rbA = $null; $rbB = $null
    try { $rbA = Invoke-InstallRollback $null; $rbB = Invoke-InstallRollback @{} } catch { $thrown = $_.Exception.Message }
    Check 'u5) rollback avec snapshot null / vide : aucune exception, Ok = false' { ($null -eq $thrown) -and ($rbA.Ok -eq $false) -and ($rbB.Ok -eq $false) } { 'thrown=' + $thrown }

    # u6 : contenu du snapshot.
    $u = New-UCase 'u6'
    [IO.File]::WriteAllText((Join-Path $u.Res 'betterdiscord.app.asar'), 'BDASAR-ANCIEN')
    New-Item -ItemType Directory -Path (Join-Path $u.Res 'app\sub') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Res 'app\index.js'), 'idx')
    [IO.File]::WriteAllText((Join-Path $u.Res 'app\sub\x.js'), 'xx')
    New-Item -ItemType Directory -Path (Join-Path $u.Bd 'data\stable'), (Join-Path $u.Bd 'plugins'), (Join-Path $u.Bd 'themes') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\betterdiscord.asar'), 'asar-bd-xyz')
    [IO.File]::WriteAllText((Join-Path $u.Bd 'data\stable\plugins.json'), '{"A":true}')
    [IO.File]::WriteAllText((Join-Path $u.Bd 'plugins\P.plugin.js'), 'plug')
    [IO.File]::WriteAllText((Join-Path $u.Bd 'themes\T.theme.css'), 'theme')
    $sn = Get-InstallSnapshot $u.Res $u.App $u.Local
    Check 'u6) snapshot app.asar : existe + taille + SHA256' {
        $f = Join-Path $u.Res 'app.asar'
        $sn.AppAsar.Exists -and ($sn.AppAsar.Size -eq (Get-Item $f).Length) -and ($sn.AppAsar.Sha256 -eq (Get-FileHash $f -Algorithm SHA256).Hash)
    } { 'app.asar mal releve' }
    Check 'u6) snapshot betterdiscord.app.asar (existence + taille) et dossier app (liste des fichiers)' {
        $sn.BdAsar.Exists -and ($sn.BdAsar.Size -eq 13) -and $sn.AppDirExists -and $sn.AppInv.ContainsKey('index.js') -and $sn.AppInv.ContainsKey('sub\x.js')
    } { 'releve incomplet' }
    Check 'u6) snapshot BetterDiscord : racine, data\ plugins\ themes\, betterdiscord.asar (taille+hash)' {
        $a = $sn.BdInv['data\betterdiscord.asar']
        $sn.BdRootExists -and $sn.BdInv['data'].Dir -and $sn.BdInv['plugins'].Dir -and $sn.BdInv['themes'].Dir -and
        ($a.Size -eq 11) -and ($a.Sha256 -eq (Get-FileHash (Join-Path $u.Bd 'data\betterdiscord.asar') -Algorithm SHA256).Hash)
    } { 'releve BetterDiscord incomplet' }
    Check 'u6) snapshot : hash de plugins.json, du contenu de plugins\ et themes\ ; Discord non lance (WIZZ_NO_PROCESS=1)' {
        ($sn.BdInv['data\stable\plugins.json'].Sha256 -eq (Hash-Of (Join-Path $u.Bd 'data\stable\plugins.json'))) -and
        ($sn.BdInv['plugins\p.plugin.js'].Sha256 -eq (Hash-Of (Join-Path $u.Bd 'plugins\P.plugin.js'))) -and
        ($sn.BdInv['themes\t.theme.css'].Sha256 -eq (Hash-Of (Join-Path $u.Bd 'themes\T.theme.css'))) -and ($sn.DiscordRunning -eq $false)
    } { 'hash manquants' }

    # u7 : classification des fichiers/dossiers crees par bdcli (seuls supprimables).
    Check 'u7) Test-BdOwnFile / Test-BdOwnDir : seuls data\betterdiscord.asar, data\stable\*.json et dossiers vides data/stable/plugins/themes' {
        (Test-BdOwnFile 'data\betterdiscord.asar') -and (Test-BdOwnFile 'data\stable\settings.json') -and (Test-BdOwnDir 'plugins') -and (Test-BdOwnDir 'data\stable') -and
        (-not (Test-BdOwnFile 'plugins\X.plugin.js')) -and (-not (Test-BdOwnFile 'themes\a.theme.css')) -and (-not (Test-BdOwnFile 'data\autre.txt')) -and
        (-not (Test-BdOwnFile 'data\stable\sous\x.json')) -and (-not (Test-BdOwnDir 'data\autre')) -and (-not (Test-BdOwnDir 'plugins\sous'))
    } { 'classification inattendue' }

    # u8 : Get-DiscordProcesses filtre sur la session ET sur le chemin de l'executable.
    $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $lr = Join-Path $Base 'u8\Local'
    function Get-Process {
        [CmdletBinding()] param([string]$Name)
        [pscustomobject]@{ Id = 101; SessionId = $sid; Path = (Join-Path $lr 'Discord\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 102; SessionId = $sid; Path = 'C:\Autre\Discord.exe' }
        [pscustomobject]@{ Id = 103; SessionId = $sid; Path = $null }
        [pscustomobject]@{ Id = 104; SessionId = ($sid + 1); Path = (Join-Path $lr 'Discord\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 105; SessionId = $sid; Path = (Join-Path $lr 'Discord2\app-1\Discord.exe') }
        [pscustomobject]@{ Id = 106; SessionId = $sid; Path = (Join-Path $lr 'DISCORD\app-1\Discord.exe') }
    }
    $ids = (@(Get-DiscordProcesses $lr) | ForEach-Object { [string]$_.Id } | Sort-Object) -join ','
    Check 'u8) Get-DiscordProcesses : seulement la session courante + chemin sous LOCALAPPDATA\Discord\ (casse ignoree ; Discord2, autre chemin, chemin illisible, autre session exclus)' { $ids -eq '101,106' } { 'ids=' + $ids }
    Check 'u8) Test-DiscordRunning : WIZZ_NO_PROCESS=1 -> false sans interroger les processus' { (Test-DiscordRunning $lr) -eq $false } { 'true malgre WIZZ_NO_PROCESS=1' }
}

# =====================================================================================
# v) Remise en etat : installations qui plantent, avec de VRAIS stubs .cmd (processus enfants,
#    WIZZ_NO_PROCESS=1 : aucun processus Discord touche)
# =====================================================================================
Run-Section 'v' 19 {
    # v1 (i) : le stub renomme app.asar, cree app\index.js et un arbre BetterDiscord, puis sort en 1.
    $c = New-Case 'v1-rename-fail'
    $res = New-Discord $c '1.0.9' $false
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), ('ORIGINAL-ASAR-' * 300))
    $h0 = Hash-Of (Join-Path $res 'app.asar')
    $stub = New-StubEx $c $res @{ Rename = $true; AppIndex = $true; DataDirs = $true; EmptyDirs = $true; Exit = 1 }
    $r = Invoke-Install $c $stub
    Check 'v1) stub renomme app.asar + app\index.js puis exit 1 -> code 1' { ($r.Code -eq 1) -and (Test-Path $c.Marker) } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'v1) app.asar restaure avec le MEME SHA256' { (Hash-Of (Join-Path $res 'app.asar')) -eq $h0 } { 'hash=' + (Hash-Of (Join-Path $res 'app.asar')) }
    Check 'v1) betterdiscord.app.asar n existe plus (renomme, pas copie)' { -not (Test-Path (Join-Path $res 'betterdiscord.app.asar')) } { 'present' }
    Check 'v1) resources\app supprime' { -not (Test-Path (Join-Path $res 'app')) } { 'app present' }
    Check 'v1) dossier BetterDiscord (absent avant) supprime' { -not (Test-Path (Join-Path $c.App 'BetterDiscord')) } { 'BetterDiscord present' }
    Check 'v1) message "Installation echouee: remise de Discord dans son etat initial..."' { $r.Out -match 'Installation echouee: remise de Discord dans son etat initial' } { $r.Out }
    Check 'v1) verification de l etat restaure : OK' { $r.Out -match 'Verification de l.etat restaure : OK' } { $r.Out }

    # v2 (ii) : le stub "reussit a moitie" : renomme, cree app\index.js, MAIS pas de data\betterdiscord.asar, exit 0.
    $c = New-Case 'v2-half'
    $res = New-Discord $c '1.0.9' $false
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), ('ORIGINAL-ASAR-' * 300))
    $h0 = Hash-Of (Join-Path $res 'app.asar')
    $stub = New-StubEx $c $res @{ Rename = $true; AppIndex = $true; DataDirs = $true; Exit = 0 }
    $r = Invoke-Install $c $stub
    Check 'v2) installation a moitie (betterdiscord.asar absent) -> code 1, plugin NON copie' { ($r.Code -eq 1) -and (-not (Test-Path (Plugin-Path $c))) } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'v2) app.asar restaure (meme SHA256) et betterdiscord.app.asar absent' { ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) -and (-not (Test-Path (Join-Path $res 'betterdiscord.app.asar'))) } { 'hash=' + (Hash-Of (Join-Path $res 'app.asar')) }
    Check 'v2) resources\app et BetterDiscord (absents avant) supprimes' { (-not (Test-Path (Join-Path $res 'app'))) -and (-not (Test-Path (Join-Path $c.App 'BetterDiscord'))) } { 'reste' }
    Check 'v2) verification de l etat restaure : OK' { $r.Out -match 'Verification de l.etat restaure : OK' } { $r.Out }

    # v3 (iii) : racine BetterDiscord PREEXISTANTE (plugin utilisateur, theme, plugins.json, betterdiscord.asar) : tout intact.
    $c = New-Case 'v3-existing-root'
    $res = New-Discord $c '1.0.9' $false
    $bd = Join-Path $c.App 'BetterDiscord'
    New-Item -ItemType Directory -Path (Join-Path $bd 'plugins'), (Join-Path $bd 'themes'), (Join-Path $bd 'data\stable') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $bd 'plugins\Utilisateur.plugin.js'), '/** @name Utilisateur */')
    [IO.File]::WriteAllText((Join-Path $bd 'themes\Mien.theme.css'), '/* theme */')
    [IO.File]::WriteAllText((Join-Path $bd 'data\stable\plugins.json'), '{"Utilisateur":true}')
    [IO.File]::WriteAllText((Join-Path $bd 'data\betterdiscord.asar'), 'ancien-asar-bd')
    $hAsar = Hash-Of (Join-Path $res 'app.asar')
    $hPlug = Hash-Of (Join-Path $bd 'plugins\Utilisateur.plugin.js'); $hTheme = Hash-Of (Join-Path $bd 'themes\Mien.theme.css')
    $hJson = Hash-Of (Join-Path $bd 'data\stable\plugins.json'); $hBd = Hash-Of (Join-Path $bd 'data\betterdiscord.asar')
    $stub = New-StubEx $c $res @{ AppIndex = $true; DataDirs = $true; Exit = 1 }
    $r = Invoke-Install $c $stub
    Check 'v3) racine preexistante : echec -> code 1, stub appele' { ($r.Code -eq 1) -and (Test-Path $c.Marker) } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'v3) plugin utilisateur intact (SHA256)' { (Hash-Of (Join-Path $bd 'plugins\Utilisateur.plugin.js')) -eq $hPlug } { 'plugin modifie' }
    Check 'v3) theme utilisateur intact (SHA256)' { (Hash-Of (Join-Path $bd 'themes\Mien.theme.css')) -eq $hTheme } { 'theme modifie' }
    Check 'v3) plugins.json intact (SHA256)' { (Hash-Of (Join-Path $bd 'data\stable\plugins.json')) -eq $hJson } { 'plugins.json modifie' }
    Check 'v3) data\betterdiscord.asar preexistant intact (SHA256)' { (Hash-Of (Join-Path $bd 'data\betterdiscord.asar')) -eq $hBd } { 'asar modifie' }
    Check 'v3) fichier cree par le stub (data\stable\settings.json) supprime, resources\app supprime, app.asar intact' {
        (-not (Test-Path (Join-Path $bd 'data\stable\settings.json'))) -and (-not (Test-Path (Join-Path $res 'app'))) -and ((Hash-Of (Join-Path $res 'app.asar')) -eq $hAsar)
    } { 'etat final incorrect' }
    Check 'v3) verification de l etat restaure : OK' { $r.Out -match 'Verification de l.etat restaure : OK' } { $r.Out }
    Check 'v3) aucune relance/arret de processus (WIZZ_NO_PROCESS=1) : le stub piege global n a jamais ete appele' { -not (Test-Path $TrapMarker) } { 'stub piege appele' }
}

# =====================================================================================
# y) Controle statique (arbre syntaxique) : appels interdits dans install-windows.ps1
# =====================================================================================
function Find-ForbiddenCalls([string]$Text) {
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
        if (($name -match '^taskkill(\.exe)?$') -and ($fn -ne 'Invoke-Bdcli')) { [void]$found.Add('taskkill') }
        if (($name -match '\\Stop-Process$') -or (($name -eq 'Stop-Process') -and ($fn -ne 'Stop-DiscordAndWait'))) { [void]$found.Add('Stop-Process') }
        if ($name -match '^(Invoke-Expression|iex)$') { [void]$found.Add('Invoke-Expression') }
        if ($name -eq 'Remove-Item') {
            $rec = $false
            foreach ($el in $cmd.CommandElements) {
                if (($el -is [System.Management.Automation.Language.CommandParameterAst]) -and ($el.ParameterName -match '^Rec')) { $rec = $true }
            }
            # -Recurse : permis seulement dans Remove-PartialInjection et dans le nettoyage final (hors fonction) du dossier temporaire.
            if ($rec -and $fn -and ($fn -ne 'Remove-PartialInjection')) { [void]$found.Add('Remove-Item-Recurse') }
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
Run-Section 'y' 6 {
    $sample = @'
function A { taskkill.exe /PID 1 /F }
function B { Microsoft.PowerShell.Management\Stop-Process -Name Discord }
$x = [Diagnostics.Process]::GetProcessesByName('Discord')
[System.Diagnostics.Process]::Start('x')
iex 'x'
function C { Remove-Item -LiteralPath 'x' -Recurse -Force }
function Invoke-Bdcli { & taskkill.exe /PID 2 /T /F; $p.Kill() }
'@
    $fs = @(Find-ForbiddenCalls $sample)
    Check 'y) detecteur : repere taskkill hors Invoke-Bdcli (une fois), Stop-Process qualifie, Process statique (x2), iex, Remove-Item -Recurse hors fonction autorisee' {
        (@($fs | Where-Object { $_ -eq 'taskkill' }).Count -eq 1) -and ($fs -contains 'Stop-Process') -and (@($fs | Where-Object { $_ -eq 'Process-static' }).Count -eq 2) -and
        ($fs -contains 'Invoke-Expression') -and ($fs -contains 'Remove-Item-Recurse')
    } { $fs -join ',' }
    $real = @(Find-ForbiddenCalls $ScriptText)
    Check 'y) install-windows.ps1 : taskkill uniquement dans Invoke-Bdcli' { $real -notcontains 'taskkill' } { $real -join ',' }
    Check 'y) install-windows.ps1 : Stop-Process seulement dans Stop-DiscordAndWait, jamais qualifie par module' { $real -notcontains 'Stop-Process' } { $real -join ',' }
    Check 'y) install-windows.ps1 : ni [Diagnostics.Process]::Start/Kill/GetProcessesByName' { $real -notcontains 'Process-static' } { $real -join ',' }
    Check 'y) install-windows.ps1 : pas d Invoke-Expression (ni iex)' { $real -notcontains 'Invoke-Expression' } { $real -join ',' }
    Check 'y) install-windows.ps1 : Remove-Item -Recurse seulement dans Remove-PartialInjection (et nettoyage final du dossier temporaire, hors fonction)' { $real -notcontains 'Remove-Item-Recurse' } { $real -join ',' }
}

# =====================================================================================
# x) Scenarios a ESPIONS : Invoke-Main appelle des fonctions espionnes, jamais les vraies.
# =====================================================================================
function Get-EvIndex($ev, [string]$prefix) {
    for ($i = 0; $i -lt $ev.Count; $i++) { if ($ev[$i] -like ($prefix + '*')) { return $i } }
    return -1
}
function Get-EvCount($ev, [string]$prefix) { return @($ev | Where-Object { $_ -like ($prefix + '*') }).Count }

function Invoke-Spied($c, [string]$res, [hashtable]$o) {
    $ev = New-Object System.Collections.ArrayList
    $st = @{ Running = [bool]$o.Running; Stuck = [bool]$o.Stuck; Slept = 0; Now = [datetime]'2030-01-01T00:00:00'; BdcliCalled = $false }
    $sid = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $appDir = Join-Path $res 'app'
    $appAsarPath = Join-Path $res 'app.asar'
    $bdAsarPath = Join-Path $res 'betterdiscord.app.asar'
    $discordExe = Join-Path $c.Local 'Discord\app-1.0.9\Discord.exe'
    $lines = New-Object System.Collections.ArrayList
    $code = $null; $thrown = $null
    $vars = @{ WIZZ_LOCALAPPDATA = $c.Local; WIZZ_APPDATA = $c.App; WIZZ_SKIP_NETCHECK = '1'; WIZZ_ALLOW_ADMIN = '1'; WIZZ_LIB_ONLY = '1' }
    $old = Set-EnvTemp $vars
    try {
        . (Join-Path $c.Pkg 'install-windows.ps1')
        [Environment]::SetEnvironmentVariable('WIZZ_LIB_ONLY', $null, 'Process')
        $script:DiscordWasRunning = $false; $script:TempDir = $null
        $origMerge = ${function:Merge-PluginState}
        $origCopy = ${function:Copy-WizzPlugin}
        $origTest = ${function:Test-BdInstalled}
        $origSnap = ${function:Get-InstallSnapshot}
        $origRb = ${function:Invoke-InstallRollback}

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
            [void]$ev.Add('start:' + (Split-Path -Leaf $FilePath) + ' ' + ($ArgumentList -join ' ') + '|appExists=' + (Test-Path -LiteralPath $appDir) + '|appAsar=' + (Test-Path -LiteralPath $appAsarPath))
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
        function Invoke-Bdcli {
            param($Exe, $WorkDir, $LogFile, $TimeoutMs)
            [void]$ev.Add('bdcli')
            $st.BdcliCalled = $true
            switch ($o.Bdcli) {
                'ok' { Add-BdFiles $c $res; return 0 }
                'partial' { New-Item -ItemType Directory -Path $appDir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $appDir 'index.js'), 'x'); return 0 }
                'half' {
                    Move-Item -LiteralPath $appAsarPath -Destination $bdAsarPath
                    New-Item -ItemType Directory -Path $appDir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $appDir 'index.js'), 'x')
                    return 0
                }
                'throw' {
                    Move-Item -LiteralPath $appAsarPath -Destination $bdAsarPath
                    New-Item -ItemType Directory -Path $appDir -Force | Out-Null; [IO.File]::WriteAllText((Join-Path $appDir 'index.js'), 'x')
                    throw 'bdcli ne s''est pas termine dans le delai de 180 s (simule)'
                }
                default { return 1 }
            }
        }
        function Test-BdInstalled {
            param($Resources, $AppData)
            if ($o.VerifyThrows -and $st.BdcliCalled) { throw 'verification simulee en echec' }
            return (& $origTest $Resources $AppData)
        }
        function Get-InstallSnapshot { param($Res, $AppData, $LocalAppData) [void]$ev.Add('snapshot'); return (& $origSnap $Res $AppData $LocalAppData) }
        function Invoke-InstallRollback { param($Snap) [void]$ev.Add('rollback'); return (& $origRb $Snap) }
        function Merge-PluginState { param($File, $Name) [void]$ev.Add('merge'); return (& $origMerge $File $Name) }
        function Copy-WizzPlugin {
            param($Src, $PluginsDir)
            [void]$ev.Add('copy')
            if ($o.CopyThrows) { throw 'copie simulee en echec' }
            return (& $origCopy $Src $PluginsDir)
        }
        # Garde : AUCUN processus reel ne doit pouvoir etre touche. On verifie que tout est espionne AVANT de lever WIZZ_NO_PROCESS.
        foreach ($n in @('Get-Process', 'Stop-Process', 'Start-Process', 'Start-Sleep', 'Get-Date', 'Invoke-Bdcli')) {
            if ((Get-Command $n).CommandType -ne 'Function') { throw ('GARDE : espion absent pour ' + $n + ' - scenario annule') }
        }
        [Environment]::SetEnvironmentVariable('WIZZ_NO_PROCESS', '0', 'Process')
        try {
            foreach ($item in @(Invoke-Main 6>&1)) {
                if ($item -is [System.Management.Automation.InformationRecord]) { [void]$lines.Add($item.ToString()) }
                elseif ($item -is [int]) { $code = $item }
            }
        } catch { $thrown = $_.Exception.Message }
    } finally {
        [Environment]::SetEnvironmentVariable('WIZZ_NO_PROCESS', '1', 'Process')   # protection de la section 0 rendue
        Restore-Env $old
        if ($script:TempDir -and (Test-Path -LiteralPath $script:TempDir)) { Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue }
        $script:DiscordWasRunning = $false; $script:TempDir = $null
    }
    return [pscustomobject]@{ Code = $code; Out = ($lines -join "`n"); Thrown = $thrown; Ev = @($ev.ToArray()); Slept = $st.Slept }
}
function New-UpdateExe($c) { [IO.File]::WriteAllText((Join-Path $c.Local 'Discord\Update.exe'), 'x') }

Run-Section 'x' 47 {
    $stateRel = 'BetterDiscord\data\stable\plugins.json'

    # X1 : chemin nominal, Discord tourne, BD absent. Ordre : fermeture -> bdcli -> fusion -> relance. (vi) aucun rollback.
    $c = New-Case 'x1-nominal'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; OtherSession = $true; Foreign = $true; Bdcli = 'ok' }
    $iStop = Get-EvIndex $r.Ev 'stop:4242'; $iBd = Get-EvIndex $r.Ev 'bdcli'; $iMerge = Get-EvIndex $r.Ev 'merge'; $iStart = Get-EvIndex $r.Ev 'start:'
    Check 'x1) succes sans exception (code 0)' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' ev=' + ($r.Ev -join ' ; ') }
    Check 'x1) ordre fermeture -> bdcli -> fusion plugins.json -> relance' { ($iStop -ge 0) -and ($iStop -lt $iBd) -and ($iBd -lt $iMerge) -and ($iMerge -lt $iStart) } { $r.Ev -join ' ; ' }
    Check 'x1) relance via Update.exe --processStart Discord.exe, une seule fois' { ((Get-EvCount $r.Ev 'start:') -eq 1) -and ($r.Ev[$iStart] -like 'start:Update.exe --processStart Discord.exe|*') } { $r.Ev -join ' ; ' }
    Check 'x1) seul le Discord de LA session ET du dossier LOCALAPPDATA\Discord est arrete (ni autre session, ni autre chemin)' { ((Get-EvCount $r.Ev 'stop:9999') -eq 0) -and ((Get-EvCount $r.Ev 'stop:8888') -eq 0) -and ((Get-EvCount $r.Ev 'stop:4242') -eq 1) } { $r.Ev -join ' ; ' }
    Check 'x1) plugins.json contient Wizz=true' { $j = [IO.File]::ReadAllText((Join-Path $c.App $stateRel)) | ConvertFrom-Json; $j.Wizz -eq $true } { 'plugins.json' }
    Check 'x1) message "Ne ferme pas cette fenetre" avant l installation' { $r.Out -match 'Ne ferme pas cette fenetre, Discord sera relance' } { $r.Out }
    Check 'x1) plugin copie avant la fusion' { (Get-EvIndex $r.Ev 'copy') -lt $iMerge } { $r.Ev -join ' ; ' }
    Check 'x1) (vi) installation reussie : un snapshot, AUCUN rollback, etat final = installe' {
        ((Get-EvCount $r.Ev 'snapshot') -eq 1) -and ((Get-EvCount $r.Ev 'rollback') -eq 0) -and ($r.Out -notmatch 'remise de Discord') -and
        (Test-Path (Join-Path $res 'app\index.js')) -and (Test-Path (Join-Path $res 'betterdiscord.app.asar')) -and (Test-Path (Join-Path $c.App 'BetterDiscord\data\betterdiscord.asar'))
    } { $r.Ev -join ' ; ' }

    # X2 : une exception (copie) apres bdcli -> Discord relance quand meme (finally) ; PAS de rollback (BD est installe).
    $c = New-Case 'x2-finally'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'ok'; CopyThrows = $true }
    Check 'x2) exception propagee (copie simulee)' { $r.Thrown -match 'copie simulee' } { 'thrown=' + $r.Thrown }
    Check 'x2) relance dans le finally, APRES bdcli' { ((Get-EvIndex $r.Ev 'start:') -gt (Get-EvIndex $r.Ev 'bdcli')) -and ((Get-EvIndex $r.Ev 'bdcli') -gt (Get-EvIndex $r.Ev 'stop:')) } { $r.Ev -join ' ; ' }
    Check 'x2) pas de fusion plugins.json apres l exception' { (Get-EvCount $r.Ev 'merge') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x2) echec de la seule copie du plugin : AUCUN rollback, BetterDiscord reste installe' {
        ((Get-EvCount $r.Ev 'rollback') -eq 0) -and (Test-Path (Join-Path $res 'app\index.js')) -and (Test-Path (Join-Path $c.App 'BetterDiscord\data\betterdiscord.asar'))
    } { $r.Ev -join ' ; ' }

    # X3 : BD deja installe, Discord tourne -> pre-activation sautee, Discord ni ferme ni relance. (vii) ni snapshot ni rollback.
    $c = New-Case 'x3-running-installed'; $res = New-Discord $c '1.0.9' $true; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'ok' }
    Check 'x3) code 0' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) } { 'code=' + $r.Code + ' ' + $r.Thrown }
    Check 'x3) Discord tourne -> AUCUNE fusion plugins.json' { (Get-EvCount $r.Ev 'merge') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x3) plugins.json non cree' { -not (Test-Path (Join-Path $c.App $stateRel)) } { 'plugins.json cree' }
    Check 'x3) Discord non ferme' { (Get-EvCount $r.Ev 'stop:') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x3) Discord non relance (il n a pas ete ferme)' { (Get-EvCount $r.Ev 'start:') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x3) (vii) branche "deja installe" : snapshot et rollback NON utilises, bdcli non appele' { ((Get-EvCount $r.Ev 'snapshot') -eq 0) -and ((Get-EvCount $r.Ev 'rollback') -eq 0) -and ((Get-EvCount $r.Ev 'bdcli') -eq 0) } { $r.Ev -join ' ; ' }

    # X4 : pas d'Update.exe -> repli sur Discord.exe ; ni l'un ni l'autre -> message, pas d'exception.
    $c = New-Case 'x4-fallback'; $res = New-Discord $c '1.0.9' $false
    [IO.File]::WriteAllText((Join-Path (Split-Path -Parent $res) 'Discord.exe'), 'x')
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'ok' }
    Check 'x4) sans Update.exe : relance par Discord.exe' { ($r.Code -eq 0) -and ((Get-EvIndex $r.Ev 'start:Discord.exe') -ge 0) -and ((Get-EvCount $r.Ev 'start:Update.exe') -eq 0) } { $r.Ev -join ' ; ' }
    $c = New-Case 'x4b-noexe'; $res = New-Discord $c '1.0.9' $false
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'ok' }
    Check 'x4) ni Update.exe ni Discord.exe : aucune relance, message ATTENTION, pas d exception' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) -and ((Get-EvCount $r.Ev 'start:') -eq 0) -and ($r.Out -match 'ATTENTION') } { ($r.Ev -join ' ; ') + ' | ' + $r.Out }
    Check 'x4) le repli ne relance qu une fois au plus' { (Get-EvCount $r.Ev 'start:') -le 1 } { $r.Ev -join ' ; ' }

    # X5 : Discord ne se ferme pas -> delai de 15 s (horloge simulee), erreur DANS la phase -> rollback (rien a defaire), relance quand meme.
    $c = New-Case 'x5-stuck'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; Stuck = $true; Bdcli = 'ok' }
    Check 'x5) erreur apres 15 s (code 1, message affiche)' { ($r.Code -eq 1) -and ($r.Out -match '15 s') } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' out=' + $r.Out }
    Check 'x5) delai simule cumule = 15 s (15000 a 15300 ms)' { ($r.Slept -ge 15000) -and ($r.Slept -le 15300) } { 'slept=' + $r.Slept }
    Check 'x5) bdcli jamais lance' { (Get-EvCount $r.Ev 'bdcli') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x5) Discord relance malgre l echec (finally)' { (Get-EvCount $r.Ev 'start:') -eq 1 } { $r.Ev -join ' ; ' }
    Check 'x5) aucune fusion plugins.json' { (Get-EvCount $r.Ev 'merge') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x5) exception dans la phase -> rollback execute AVANT la relance' { ((Get-EvIndex $r.Ev 'rollback') -ge 0) -and ((Get-EvIndex $r.Ev 'rollback') -lt (Get-EvIndex $r.Ev 'start:')) } { $r.Ev -join ' ; ' }

    # X6 : Discord ne tournait pas -> ni arret ni relance, mais fusion (pre-activation).
    $c = New-Case 'x6-notrunning'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $false; Bdcli = 'ok' }
    Check 'x6) code 0' { ($r.Code -eq 0) -and ($null -eq $r.Thrown) } { 'code=' + $r.Code + ' ' + $r.Thrown }
    Check 'x6) aucun arret de processus' { (Get-EvCount $r.Ev 'stop:') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x6) aucune relance (Discord ne tournait pas)' { (Get-EvCount $r.Ev 'start:') -eq 0 } { $r.Ev -join ' ; ' }
    Check 'x6) pre-activation effectuee (fusion)' { (Get-EvCount $r.Ev 'merge') -eq 1 } { $r.Ev -join ' ; ' }

    # X7 : injection partielle (app nouveau) -> supprime AVANT la relance de Discord.
    $c = New-Case 'x7-partial'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'partial' }
    Check 'x7) verification disque en echec -> code 1' { $r.Code -eq 1 } { 'code=' + $r.Code + ' ' + $r.Thrown }
    Check 'x7) resources\app nouveau supprime AVANT la relance (appExists=False au moment du start)' { ($r.Ev | Where-Object { $_ -like 'start:*' }) -like '*appExists=False|*' } { $r.Ev -join ' ; ' }
    Check 'x7) dossier app absent a la fin' { -not (Test-Path (Join-Path $res 'app')) } { 'app present' }
    Check 'x7) ni plugin copie ni fusion' { ((Get-EvCount $r.Ev 'merge') -eq 0) -and ((Get-EvCount $r.Ev 'copy') -eq 0) } { $r.Ev -join ' ; ' }

    # X8 (iv) : bdcli depasse le delai APRES avoir renomme app.asar et cree app\ -> rollback, puis relance.
    $c = New-Case 'x8-timeout'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), ('ORIGINAL-ASAR-' * 300))
    $h0 = Hash-Of (Join-Path $res 'app.asar')
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'throw' }
    Check 'x8) code 1 avec message de delai' { ($r.Code -eq 1) -and ($r.Out -match 'delai') } { 'code=' + $r.Code + ' ' + $r.Out }
    Check 'x8) Discord relance' { (Get-EvCount $r.Ev 'start:') -eq 1 } { $r.Ev -join ' ; ' }
    Check 'x8) rien copie ni fusionne' { ((Get-EvCount $r.Ev 'merge') -eq 0) -and ((Get-EvCount $r.Ev 'copy') -eq 0) } { $r.Ev -join ' ; ' }
    Check 'x8) (iv) timeout -> rollback AVANT la relance ; a la relance app.asar est en place et app\ absent' {
        ((Get-EvCount $r.Ev 'rollback') -eq 1) -and ((Get-EvIndex $r.Ev 'rollback') -lt (Get-EvIndex $r.Ev 'start:')) -and (($r.Ev | Where-Object { $_ -like 'start:*' }) -like '*appExists=False|appAsar=True')
    } { $r.Ev -join ' ; ' }
    Check 'x8) app.asar identique (SHA256) a celui d avant la tentative' { (Hash-Of (Join-Path $res 'app.asar')) -eq $h0 } { 'hash=' + (Hash-Of (Join-Path $res 'app.asar')) }

    # X9 (v) : exception levee DANS la phase (verification) apres un demi-succes de bdcli -> rollback puis relance.
    $c = New-Case 'x9-exception'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    [IO.File]::WriteAllText((Join-Path $res 'app.asar'), ('ORIGINAL-ASAR-' * 300))
    $h0 = Hash-Of (Join-Path $res 'app.asar')
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'half'; VerifyThrows = $true }
    Check 'x9) exception dans la phase -> code 1 et message d erreur' { ($r.Code -eq 1) -and ($r.Out -match 'verification simulee') } { 'code=' + $r.Code + ' thrown=' + $r.Thrown + ' out=' + $r.Out }
    Check 'x9) (v) ordre : fermeture -> bdcli -> rollback -> relance' {
        $a = Get-EvIndex $r.Ev 'stop:4242'; $b = Get-EvIndex $r.Ev 'bdcli'; $d = Get-EvIndex $r.Ev 'rollback'; $e = Get-EvIndex $r.Ev 'start:'
        ($a -ge 0) -and ($a -lt $b) -and ($b -lt $d) -and ($d -lt $e)
    } { $r.Ev -join ' ; ' }
    Check 'x9) etat restaure AU MOMENT de la relance (app\ absent, app.asar present) et app.asar au meme SHA256' {
        (($r.Ev | Where-Object { $_ -like 'start:*' }) -like '*appExists=False|appAsar=True') -and ((Hash-Of (Join-Path $res 'app.asar')) -eq $h0) -and (-not (Test-Path (Join-Path $res 'betterdiscord.app.asar')))
    } { $r.Ev -join ' ; ' }
    Check 'x9) ni plugin copie ni fusion' { ((Get-EvCount $r.Ev 'merge') -eq 0) -and ((Get-EvCount $r.Ev 'copy') -eq 0) } { $r.Ev -join ' ; ' }

    # X10 (ix) : bdcli en echec simple, Discord tournait -> ordre bdcli < rollback < relance + messages.
    $c = New-Case 'x10-order'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $true; Bdcli = 'fail' }
    Check 'x10) (ix) ordre : bdcli < rollback < relance de Discord' { ((Get-EvIndex $r.Ev 'bdcli') -ge 0) -and ((Get-EvIndex $r.Ev 'bdcli') -lt (Get-EvIndex $r.Ev 'rollback')) -and ((Get-EvIndex $r.Ev 'rollback') -lt (Get-EvIndex $r.Ev 'start:')) } { $r.Ev -join ' ; ' }
    Check 'x10) messages : "Installation echouee: remise..." puis verification OK' { ($r.Out -match 'Installation echouee: remise de Discord dans son etat initial') -and ($r.Out -match 'Verification de l.etat restaure : OK') } { $r.Out }

    # X11 : Discord ne tournait pas, bdcli en echec -> rollback, mais ni arret ni relance.
    $c = New-Case 'x11-notrunning-fail'; $res = New-Discord $c '1.0.9' $false; New-UpdateExe $c
    $r = Invoke-Spied $c $res @{ Running = $false; Bdcli = 'fail' }
    Check 'x11) Discord ne tournait pas : rollback execute, aucun arret, aucune relance' { ($r.Code -eq 1) -and ((Get-EvCount $r.Ev 'rollback') -eq 1) -and ((Get-EvCount $r.Ev 'stop:') -eq 0) -and ((Get-EvCount $r.Ev 'start:') -eq 0) } { 'code=' + $r.Code + ' ' + ($r.Ev -join ' ; ') }
}

# =====================================================================================
# z) exclusion mutuelle "Local\Wizz-Installer" (tenue par un AUTRE processus), ordre WIZZ_LIB_ONLY, relance de Discord
# =====================================================================================
Run-Section 'z' 5 {
    $c = New-Case 'z-held'
    $res = New-Discord $c '1.0.9' $true
    $stub = New-Stub $c $res $true 0
    $sig0 = (Get-ChildItem -LiteralPath $c.App -Recurse -Force | ForEach-Object { $_.FullName }) -join '|'
    $h = Start-MutexHolder
    $r = $null
    try { $r = Invoke-Install $c $stub } finally { Stop-MutexHolder $h }
    Check 'z) mutex tenu par un autre processus : refus (code 1) avec "Une installation ou desinstallation est deja en cours"' {
        ($h.State -eq 'held') -and ($r.Code -eq 1) -and ($r.Out -match 'Une installation ou desinstallation est deja en cours')
    } { 'holder=' + $h.State + ' code=' + $r.Code + ' ' + $r.Out }
    Check 'z) refus par le mutex : rien modifie (plugin non copie, dossier BetterDiscord inchange, bdcli et piege non appeles)' {
        (-not (Test-Path (Plugin-Path $c))) -and (-not (Test-Path $c.Marker)) -and (-not (Test-Path $TrapMarker)) -and (((Get-ChildItem -LiteralPath $c.App -Recurse -Force | ForEach-Object { $_.FullName }) -join '|') -eq $sig0)
    } { 'etat modifie' }
    $r2 = Invoke-Install $c $stub
    Check 'z) mutex libere : l installation procede (code 0, plugin copie, hash identique)' { ($r2.Code -eq 0) -and (Same-Hash $c) } { 'code=' + $r2.Code + ' ' + $r2.Out }
    Check 'z) install-windows.ps1 : le return de WIZZ_LIB_ONLY precede le point d entree et suit toutes les fonctions (arbre syntaxique)' { (Test-LibOnlyOrder $ScriptText) -eq '' } { Test-LibOnlyOrder $ScriptText }
    Check 'z) Start-DiscordAgain : tous les Say sont dans un try (un tube ferme ne doit pas empecher la relance)' {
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
    Check 'w) vrai Discord inchange (processus principal, dossiers app-*, resources\app, plugins.json, plugin Wizz)' { $after -eq $WitnessBefore } { "AVANT:`n" + $WitnessBefore + "`nAPRES:`n" + $after }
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
