; What the uninstaller adds to Tauri's own (tauri.conf.json, bundle >
; windows > nsis > installerHooks). Tauri deletes only the window's files:
; the player's data is in %APPDATA%\AzerothCapital (main.rs), the Battle.net
; keys and the notification addresses in Credential Manager.
;
; They go only when the player ticked "Delete the application data" (or gave
; /DELETEAPPDATA), and never in an update: the same condition as Tauri's.
; crates/capital-desktop/tests/installer.rs holds this file to it.

!macro NSIS_HOOK_POSTUNINSTALL
  ${If} $DeleteAppDataCheckboxState = 1
  ${AndIf} $UpdateMode <> 1
  ${AndIf} $APPDATA != ""
    SetShellVarContext current
    RmDir /r "$APPDATA\AzerothCapital"
    System::Call 'advapi32::CredDeleteW(w "battlenet.Azeroth Capital", i 1, i 0)'
    System::Call 'advapi32::CredDeleteW(w "channels.Azeroth Capital", i 1, i 0)'
  ${EndIf}
!macroend
