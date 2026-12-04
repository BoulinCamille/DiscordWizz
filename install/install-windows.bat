@echo off
setlocal EnableExtensions
title Installation de Wizz

rem Messages volontairement sans accents : aucun souci d'encodage de la console.
set "SRC=%~dp0Wizz.plugin.js"
set "BD=%APPDATA%\BetterDiscord"
set "DEST=%BD%\plugins"

echo.
echo === Installation de Wizz ===
echo.

if not exist "%SRC%" goto :nosrc
if not exist "%BD%\" goto :nobd

if not exist "%DEST%\" mkdir "%DEST%"
if not exist "%DEST%\" goto :nodest

copy /Y "%SRC%" "%DEST%\Wizz.plugin.js" >nul
if errorlevel 1 goto :copyfail

if not exist "%DEST%\Wizz.plugin.js" goto :verifyfail
for %%F in ("%SRC%") do set "S1=%%~zF"
for %%F in ("%DEST%\Wizz.plugin.js") do set "S2=%%~zF"
if not "%S1%"=="%S2%" goto :verifyfail
fc /b "%SRC%" "%DEST%\Wizz.plugin.js" >nul
if errorlevel 1 goto :verifyfail

echo Wizz installe. Recharge Discord avec Ctrl+R, puis active Wizz dans Reglages utilisateur ^> Plugins.
echo.
echo Fichier installe : %DEST%\Wizz.plugin.js
echo.
pause
exit /b 0

:nosrc
echo ERREUR : le fichier Wizz.plugin.js est introuvable.
echo Il doit se trouver dans le meme dossier que ce script :
echo   %~dp0
echo Dezippe d'abord tout le contenu de l'archive, puis relance ce fichier.
goto :fail

:nobd
echo BetterDiscord n'est pas installe.
echo Installe-le d'abord depuis https://betterdiscord.app puis relance ce fichier.
echo Rien n'a ete copie.
goto :fail

:nodest
echo ERREUR : impossible de creer le dossier :
echo   %DEST%
goto :fail

:copyfail
echo ERREUR : la copie a echoue. Ferme les fenetres de l'Explorateur qui utilisent ce dossier et reessaie.
goto :fail

:verifyfail
echo ERREUR : le fichier copie est absent ou different de l'original. Relance l'installation.
goto :fail

:fail
echo.
pause
exit /b 1
