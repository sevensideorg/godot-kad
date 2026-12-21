Unicode True
!include "MUI2.nsh"
!include "x64.nsh"
!include "LogicLib.nsh"
Name "PCB Studio ${RELEASE} (${ARCH})"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\PCB Studio\${RELEASE}-${ARCH}"
RequestExecutionLevel user
SetCompressor /SOLID lzma
CRCCheck on
VIProductVersion "0.0.1.0"
VIAddVersionKey "ProductName" "PCB Studio"
VIAddVersionKey "FileDescription" "PCB Studio alpha installer"
VIAddVersionKey "FileVersion" "${RELEASE}"
VIAddVersionKey "LegalCopyright" "PCB Studio contributors; Godot Engine contributors"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\PCBStudio-${RELEASE}-${ARCH}"
!define MENU "PCB Studio ${RELEASE} (${ARCH})"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TEXT "Install the PCB Studio development alpha for ${ARCH}.$\r$\n$\r$\nFor low-speed PCB design and evaluation. KiCad 9 is required for full DRC, refill and manufacturing output. Windows hardware and manufactured-board validation remain pending."
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${LICENSE}"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  SetShellVarContext current
  SetRegView 64
  !if "${ARCH}" == "arm64"
    ${IfNot} ${IsNativeARM64}
      MessageBox MB_OK|MB_ICONSTOP "This installer requires Windows ARM64. Choose the x64 installer for an Intel or AMD PC."
      Abort
    ${EndIf}
  !else
    ${IfNot} ${IsNativeAMD64}
      MessageBox MB_OK|MB_ICONSTOP "This installer requires Windows x64. Choose the ARM64 installer for Windows on ARM."
      Abort
    ${EndIf}
  !endif
FunctionEnd

Section "PCB Studio"
  SetShellVarContext current
  SetRegView 64
  !include "${FILES}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "$SMPROGRAMS\${MENU}"
  CreateShortcut "$SMPROGRAMS\${MENU}\PCB Studio.lnk" "$INSTDIR\app\PCB Studio.exe"
  CreateShortcut "$SMPROGRAMS\${MENU}\Uninstall.lnk" "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "${KEY}" "DisplayName" "PCB Studio ${RELEASE} (${ARCH})"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${RELEASE}"
  WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${KEY}" "UninstallString" '$\"$INSTDIR\Uninstall.exe$\"'
  WriteRegStr HKCU "${KEY}" "QuietUninstallString" '$\"$INSTDIR\Uninstall.exe$\" /S'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  SetRegView 64
  !include "${REMOVE}"
  Delete /REBOOTOK "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${MENU}\PCB Studio.lnk"
  Delete "$SMPROGRAMS\${MENU}\Uninstall.lnk"
  RMDir "$SMPROGRAMS\${MENU}"
  DeleteRegKey HKCU "${KEY}"
SectionEnd
