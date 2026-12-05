@echo off
setlocal EnableExtensions
title Desinstallation de Wizz

rem Repli en console : toute la logique est dans uninstall-windows.ps1 (a cote de ce fichier).
rem Retire Wizz ET BetterDiscord d'un coup (voir LISEZ-MOI.txt). Aucune connexion Internet.
rem Le script affiche d'abord son plan puis demande de taper OUI avant de modifier quoi que ce soit.
rem Code de sortie : 0 = succes, 1 = echec ou annule, 2 = desinstallation partielle (reste a faire a la main).
rem Messages volontairement sans accents : aucun souci d'encodage de la console.
if not exist "%~dp0uninstall-windows.ps1" (
  echo ERREUR : uninstall-windows.ps1 est introuvable a cote de ce script.
  echo Dezippe TOUT le contenu de l'archive dans un dossier, puis relance.
  set "RC=1"
  goto :end
)

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" (
  echo ERREUR : Windows PowerShell est introuvable : %PS%
  set "RC=1"
  goto :end
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall-windows.ps1"
set "RC=%ERRORLEVEL%"

:end
echo.
if not "%WIZZ_NO_PAUSE%"=="1" pause
exit /b %RC%
