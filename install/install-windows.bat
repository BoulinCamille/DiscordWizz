@echo off
setlocal EnableExtensions
title Installation de Wizz

rem Lanceur : toute la logique est dans install-windows.ps1 (a cote de ce fichier).
rem Messages volontairement sans accents : aucun souci d'encodage de la console.
if not exist "%~dp0install-windows.ps1" (
  echo ERREUR : install-windows.ps1 est introuvable a cote de ce script.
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
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-windows.ps1"
set "RC=%ERRORLEVEL%"

:end
echo.
if not "%WIZZ_NO_PAUSE%"=="1" pause
exit /b %RC%
