; LingoX Windows installer (Inno Setup 6).
;
; Built by tools/release.sh, which passes the defines below:
;   ISCC.exe /DAppVersion=0.1.1+2 /DSourceDir=<...>\build\windows\x64\runner\Release /DOutputDir=<...>\dist lingox.iss
;
; Per-user install (no admin / UAC). The fixed AppId lets new versions upgrade the
; existing install in place. User data lives in %USERPROFILE%\.lingox and is never touched.

#ifndef AppVersion
  #define AppVersion "0.0.0+0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif

#define MyAppName "LingoX"
#define MyAppExe "lingox.exe"

[Setup]
; Fixed GUID: do not change, or upgrades will install side by side.
AppId={{28758E4C-E4E0-4033-977A-A30C7F2ED135}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppVerName={#MyAppName} {#AppVersion}
AppPublisher={#MyAppName}
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExe}
UninstallDisplayName={#MyAppName}
OutputDir={#OutputDir}
OutputBaseFilename={#MyAppName}-{#AppVersion}-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close a running LingoX before replacing its files (the in-app updater relies on this).
CloseApplications=yes
CloseApplicationsFilter={#MyAppExe}
RestartApplications=no

[Languages]
; No ChineseSimplified.isl ships with the installed Inno Setup 6 (C:\Data\tools\InnoSetup6\Languages),
; so the installer UI is English only. Add Chinese here if a translation file is installed later.
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"; Tasks: desktopicon

[Run]
; No skipifsilent: after a silent update (/SILENT from the in-app updater) the app restarts.
Filename: "{app}\{#MyAppExe}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall
