; MIT · Karto current-user installer. No stock reinstall/uninstall branch.
Unicode true
RequestExecutionLevel user
Name "{{product_name}}"
OutFile "{{out_file}}"
; A backslash before a Handlebars expression quotes it. Expand the name in NSIS.
!define KARTO_NAME "{{product_name}}"
InstallDir "$LOCALAPPDATA\Programs\${KARTO_NAME}"
VIProductVersion "{{version_with_build}}"
VIAddVersionKey "ProductName" "{{product_name}}"
VIAddVersionKey "FileVersion" "{{version}}"
VIAddVersionKey "FileDescription" "Karto setup"
VIAddVersionKey "LegalCopyright" "Karto Contributors"
{{#if installer_icon}}
Icon "{{installer_icon}}"
{{/if}}
{{#if uninstaller_sign_cmd}}
!uninstfinalize '{{uninstaller_sign_cmd}}'
{{/if}}
!include "FileFunc.nsh"
Var Session
Var SetupPid
Var Updating
PageEx directory
  PageCallbacks directoryPre
PageExEnd
Function directoryPre
  StrCmp $Updating "1" 0 +2
    Abort
FunctionEnd

; Keep the handle until process exit. A duplicate handle never grants a lease.
!macro AcquireSession
  System::Call 'kernel32::GetCurrentProcessId() i.r0'
  StrCpy $SetupPid $0
  StrCpy $2 100
  retry:
  System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Global\app.karto.win.session") p.r0 ?e'
  Pop $1
  StrCmp $0 0 busy
  StrCmp $1 183 0 acquired
  System::Call 'kernel32::CloseHandle(p r0)'
  IntOp $2 $2 - 1
  IntCmp $2 0 busy
  Sleep 50
  Goto retry
  busy:
    MessageBox MB_OK|MB_ICONSTOP "Karto is busy. Try again later." /SD IDOK
    SetErrorLevel 1
    Abort
  acquired:
  StrCpy $Session $0
!macroend
Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

!macro RunMigration mode
  nsExec::ExecToStack /TIMEOUT=90000 '"$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\migration.ps1" -Mode ${mode} -Destination "$INSTDIR" -Version "{{version}}" -Publisher "{{manufacturer}}" -SetupPid $SetupPid -Updating "$Updating" -Package "$EXEPATH"'
  Pop $0
  Pop $1
  StrCmp $0 "0" +4
    MessageBox MB_OK|MB_ICONSTOP "Karto — $1" /SD IDOK
    SetErrorLevel 1
    Abort
  StrCmp $1 "" +2
    DetailPrint "$1"
!macroend

Function .onInit
  !insertmacro AcquireSession
  StrCpy $Updating "0"
  InitPluginsDir
  ${GetParameters} $3
  ClearErrors
  ${GetOptions} $3 "/UPDATE" $4
  IfErrors manual
    StrCpy $Updating "1"
    ClearErrors
    ${GetOptions} $3 "/KARTO=" $4
    IfErrors invalid
    FileOpen $5 "$PLUGINSDIR\claim.txt" w
    FileWriteUTF16LE $5 "$4"
    FileClose $5
    IfErrors invalid manual
  invalid:
    SetErrorLevel 1
    Abort
  manual:
  SetOutPath "$PLUGINSDIR"
  File "/oname=migration.ps1" "{{tauri_dir}}\installer\migration.ps1"
  !insertmacro RunMigration Plan
  ReadINIStr $INSTDIR "$PLUGINSDIR\plan.ini" "Setup" "Root"
  StrCmp $INSTDIR "" 0 +2
    Abort
FunctionEnd

Section
  SetOutPath "$PLUGINSDIR"
  File "/oname=karto-win.exe" "{{main_binary_path}}"
  {{#each resources}}
  File "/oname={{this.[1]}}" "{{no-escape @key}}"
  {{/each}}
  WriteUninstaller "$PLUGINSDIR\uninstall.exe"
  !insertmacro RunMigration Install
SectionEnd

Function .onUserAbort
  StrCmp $Updating "1" 0 done
    !insertmacro RunMigration Cancel
  done:
FunctionEnd

Section "Uninstall"
  !insertmacro AcquireSession
  StrCpy $Updating "0"
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "/oname=migration.ps1" "{{tauri_dir}}\installer\migration.ps1"
  !insertmacro RunMigration Remove
SectionEnd
