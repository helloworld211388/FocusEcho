Unicode true
RequestExecutionLevel user
SetCompressor /SOLID lzma
!include "MUI2.nsh"
!include "x64.nsh"

Name "FocusEcho"
OutFile "..\dist\FocusEcho-Windows-x64-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\FocusEcho"
!define UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\FocusEcho"
!define MUI_ICON "FocusEcho.ico"
!define MUI_UNICON "FocusEcho.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\FocusEcho.exe"
!define MUI_FINISHPAGE_RUN_TEXT "打开 FocusEcho"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

VIProductVersion "${VERSION}.0"
VIAddVersionKey /LANG=${LANG_SIMPCHINESE} "ProductName" "FocusEcho"
VIAddVersionKey /LANG=${LANG_SIMPCHINESE} "FileDescription" "FocusEcho 安装程序"
VIAddVersionKey /LANG=${LANG_SIMPCHINESE} "LegalCopyright" "Copyright (c) 2026 helloworld211388"
VIAddVersionKey /LANG=${LANG_SIMPCHINESE} "FileVersion" "${VERSION}"
VIAddVersionKey /LANG=${LANG_SIMPCHINESE} "ProductVersion" "${VERSION}"

!macro EnsureClosed
  FindWindow $0 "FocusEcho.TimerPanel"
  StrCmp $0 0 closed
  MessageBox MB_OK|MB_ICONEXCLAMATION "请先右键单击系统托盘中的 FocusEcho 图标，选择「退出 FocusEcho」，然后重试。" /SD IDOK
  SetErrorLevel 2
  Abort
  closed:
!macroend

Function .onInit
  !insertmacro EnsureClosed
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "此安装包需要 64 位 Windows。" /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Function un.onInit
  !insertmacro EnsureClosed
FunctionEnd

Section
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File "..\dist\FocusEcho.exe"
  File "..\LICENSE"
  File "..\THIRD_PARTY_NOTICES.txt"
  File "..\dist\Windows-Notices.txt"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$DESKTOP\FocusEcho.lnk" "$INSTDIR\FocusEcho.exe"
  CreateShortcut "$SMPROGRAMS\FocusEcho.lnk" "$INSTDIR\FocusEcho.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayName" "FocusEcho"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "Publisher" "FocusEcho"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "DisplayIcon" "$INSTDIR\FocusEcho.exe"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTALL_KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTALL_KEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  Delete "$DESKTOP\FocusEcho.lnk"
  Delete "$SMPROGRAMS\FocusEcho.lnk"
  Delete "$INSTDIR\FocusEcho.exe"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\THIRD_PARTY_NOTICES.txt"
  Delete "$INSTDIR\Windows-Notices.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${UNINSTALL_KEY}"
SectionEnd
