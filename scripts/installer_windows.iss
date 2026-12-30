; installer_windows.iss
; AgentOS Desktop Windows Inno Setup installer script
;
; All paths are relative to the scripts\ directory containing this .iss file, referencing project resources via relative paths.
; Invoked automatically by phase 5 of build_windows.ps1, and can also be compiled manually:
;   iscc scripts\installer_windows.iss
;
; Installer output goes to: build\windows\x64\installer\
;
; Auto-update (agentos-updater):
;   After the updater downloads and signature-verifies the installer, an elevated helper runs this installer in /SILENT mode;
;   CloseApplications=force + CloseApplicationsFilter ensure the old version's processes are closed automatically during updates.
;   Old WinSparkle clients online also run with /SILENT, so the behavior stays compatible.

#define ProjectRoot AddBackslash(GetEnv("AGENTOS_PROJECT_DIR"))
#if ProjectRoot == "\"
  #define ProjectRoot AddBackslash(SourcePath + "..")
#endif
#define BuildRunner ProjectRoot + "\build\windows\x64\runner"
#define MyAppExe BuildRunner + "\Release\AgentOSDesktop.exe"
; ReleaseDir: the directory from which ISCC reads source files. build_windows.ps1 maps the Release directory to a drive letter (e.g. Y:) and passes it via /DReleaseDir=Y:,
; to shorten the paths ISCC sees (ISCC does not support source paths > 260 characters); for manual compilation it falls back to the full path of the Release directory by default.
#ifndef ReleaseDir
  #define ReleaseDir BuildRunner + "\Release"
#endif
#ifndef MyAppVersion
  #define MyAppVersion GetVersionNumbersString(MyAppExe)
#endif

[Setup]
AppId={{B5E2F8A1-7C4D-4A3E-9F6B-1D8E0C2A5F7D}
AppName=AgentOS Desktop
AppVersion={#MyAppVersion}
AppPublisher=LiteVar
DefaultDirName={autopf}\AgentOS Desktop
DefaultGroupName=AgentOS Desktop
OutputDir={#ProjectRoot}\build\windows\x64\installer
OutputBaseFilename=AgentOSDesktop_Windows_x64_v{#MyAppVersion}
; LZMA2 multi-threaded compression: compared with the default single-threaded lzma, it compresses in parallel on multi-core CPUs,
; for a 2-4x speedup with almost no loss in compression ratio
Compression=lzma2/normal
SolidCompression=yes
LZMANumBlockThreads=4
LZMABlockSize=65536
SetupIconFile={#ProjectRoot}\windows\runner\resources\app_icon.ico
LanguageDetectionMethod=uilanguage
ShowLanguageDialog=no
CloseApplications=force
CloseApplicationsFilter=AgentOSDesktop.exe
RestartApplications=yes

[InstallDelete]
; Clean the old native binary directories before installing, to avoid leftover files from old versions
Type: filesandordirs; Name: "{app}\data\bin"

; agentos:// is written to HKCU by the app at startup (see windows/runner/deep_link_manager.cpp),
; the installer script does not create this key; on uninstall the whole key tree is removed to avoid a leftover protocol handler.
[Registry]
Root: HKCU; Subkey: "Software\Classes\agentos"; Flags: dontcreatekey uninsdeletekey

[Files]
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ProjectRoot}\windows\runner\resources\app_icon.ico"; DestDir: "{app}"

[Icons]
; AppUserModelID / ToastActivatorCLSID must match windows/runner/native_notification_manager.cpp
; so toast notifications (and their action buttons) activate this app, even when it is closed.
; Note: ISCC wraps AppUserModelToastActivatorCLSID in braces itself, so write the bare GUID here
; (the "{{GUID}" escaping is only for [Setup] AppId and is rejected as "not a valid GUID value" in this parameter).
Name: "{group}\AgentOS Desktop"; Filename: "{app}\AgentOSDesktop.exe"; AppUserModelID: "net.djbird.AgentOSDesktop"; AppUserModelToastActivatorCLSID: "8F3A1C52-6D47-4B1E-9A2D-5C7E0B4F1A93"
Name: "{group}\Uninstall AgentOS Desktop"; Filename: "{uninstallexe}"
Name: "{commondesktop}\AgentOS Desktop"; Filename: "{app}\AgentOSDesktop.exe"; IconFilename: "{app}\app_icon.ico"

[Run]
Filename: "{app}\AgentOSDesktop.exe"; Description: "Start AgentOS Desktop"; Flags: nowait postinstall skipifsilent
