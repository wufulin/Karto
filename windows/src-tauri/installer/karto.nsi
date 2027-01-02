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
Page directory
Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

!macro RunMigration mode
  nsExec::ExecToStack /TIMEOUT=90000 '"$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\migration.ps1" -Mode ${mode} -Destination "$INSTDIR" -Version "{{version}}" -Publisher "{{manufacturer}}"'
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
  InitPluginsDir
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

Section "Uninstall"
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "/oname=migration.ps1" "{{tauri_dir}}\installer\migration.ps1"
  !insertmacro RunMigration Remove
SectionEnd
