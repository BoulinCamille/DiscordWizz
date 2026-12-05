' Wizz - lanceur sans console de la fenetre d'installation (ASCII pur : aucun souci d'encodage).
' Lance powershell.exe en style de fenetre 0 (cache) : aucune console ne s'affiche, meme sous Windows Terminal
' (qui ignore -WindowStyle Hidden). Toute la logique reste dans wizz-installer-gui.ps1 (a cote de ce fichier).
' Les guillemets sont doubles ("") dans les chaines VBScript : le dossier peut contenir espaces, accents,
' parentheses ou &. Wizz-Installateur.bat appelle ce fichier ; tu peux aussi double-cliquer dessus directement.
Option Explicit

Dim sh, fso, dir, ps, gui, cmd, rc, title
title = "Wizz - Installateur"
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
ps = sh.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
gui = dir & "\wizz-installer-gui.ps1"

If Not fso.FileExists(ps) Then
  MsgBox "Windows PowerShell est introuvable :" & vbCrLf & ps & vbCrLf & vbCrLf & "La fenetre ne peut pas s'ouvrir. Utilise le repli en console : install-windows.bat ou desinstaller-windows.bat.", 16, title
  WScript.Quit 1
End If
If Not fso.FileExists(gui) Then
  MsgBox "wizz-installer-gui.ps1 est introuvable a cote de ce lanceur :" & vbCrLf & gui & vbCrLf & vbCrLf & "Dezippe TOUT le contenu de l'archive dans un dossier, puis relance.", 16, title
  WScript.Quit 1
End If

cmd = """" & ps & """ -NoProfile -ExecutionPolicy Bypass -STA -File """ & gui & """"
On Error Resume Next
rc = sh.Run(cmd, 0, False)
If Err.Number <> 0 Then
  MsgBox "Impossible de lancer Windows PowerShell (erreur " & Err.Number & ") :" & vbCrLf & Err.Description & vbCrLf & vbCrLf & "Commande : " & cmd, 16, title
  WScript.Quit 1
End If
