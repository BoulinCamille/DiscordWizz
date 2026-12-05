@echo off
setlocal EnableExtensions
title Wizz - Installateur

rem Lanceur de la fenetre : toute la logique est dans wizz-installer-gui.ps1 (a cote de ce fichier).
rem Chemin normal : Wizz-Installateur.vbs lance PowerShell avec une fenetre cachee (style 0), meme sous Windows
rem Terminal qui ignore -WindowStyle Hidden. Repli (wscript ou .vbs indisponible) : un PowerShell intermediaire
rem lance la fenetre avec CreateNoWindow (aucune console non plus), puis la fenetre masque/detache elle-meme sa
rem console si besoin.
rem Messages volontairement sans accents : aucun souci d'encodage de la console.
rem Le dossier peut contenir espaces, accents, parentheses ou & : chaque chemin est entre guillemets.
set "MISSING="
for %%F in (wizz-installer-gui.ps1 install-windows.ps1 uninstall-windows.ps1 Wizz.plugin.js) do (
  if not exist "%~dp0%%F" (
    echo ERREUR : %%F est introuvable a cote de ce lanceur.
    set "MISSING=1"
  )
)
if defined MISSING goto :missing

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" goto :nops

set "WSC=%SystemRoot%\System32\wscript.exe"
if not exist "%WSC%" goto :fallback
if not exist "%~dp0Wizz-Installateur.vbs" goto :fallback
"%WSC%" //nologo "%~dp0Wizz-Installateur.vbs"
if errorlevel 1 goto :fallback
exit /b 0

:fallback
rem Un petit PowerShell (qui tourne dans CETTE console) verifie que Windows Forms et System.Drawing se chargent
rem (sinon la fenetre ne s'ouvrirait jamais : on affiche l'erreur ici, code non nul), puis lance la fenetre avec
rem CreateNoWindow (aucune console, meme sous Windows Terminal, contrairement a -WindowStyle Hidden).
rem Les chemins passent par des variables d'environnement : aucun souci de guillemets, d'espaces ou de &.
set "WIZZ_LAUNCH_PS=%PS%"
set "WIZZ_LAUNCH_GUI=%~dp0wizz-installer-gui.ps1"
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop; Add-Type -AssemblyName System.Drawing -ErrorAction Stop } catch { exit 3 }; try { $psi = New-Object Diagnostics.ProcessStartInfo($env:WIZZ_LAUNCH_PS, ('-NoProfile -ExecutionPolicy Bypass -STA -File ' + [char]34 + $env:WIZZ_LAUNCH_GUI + [char]34)); $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; [void][Diagnostics.Process]::Start($psi) } catch { exit 4 }"
if errorlevel 4 goto :nops
if errorlevel 1 goto :noforms
exit /b 0

:missing
echo Dezippe TOUT le contenu de l'archive dans un dossier, puis relance.
goto :fail

:noforms
echo ERREUR : les composants Windows Forms de PowerShell (System.Windows.Forms / System.Drawing) ne se chargent pas.
echo La fenetre ne peut pas s'ouvrir. Utilise le repli en console : install-windows.bat ou desinstaller-windows.bat.
goto :fail

:nops
echo ERREUR : Windows PowerShell est introuvable ou ne se lance pas : %PS%
echo La fenetre ne peut pas s'ouvrir. Utilise le repli en console : install-windows.bat ou desinstaller-windows.bat.
goto :fail

:fail
echo.
if not "%WIZZ_NO_PAUSE%"=="1" pause
exit /b 1
