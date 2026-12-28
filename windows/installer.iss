#define MyAppName "Downbie"
#define MyAppVersion "1.1.0"
#define MyAppPublisher "Downbie"
#define MyAppExeName "Downbie.exe"
#define MyAppURL "https://github.com/lennox0909/Downbie"

[Setup]
AppId={{DD3BD496-6D41-5EF4-ACB6-DB95426542F1}}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
UninstallDisplayName={#MyAppName} {#MyAppVersion}
DisableDirPage=no
DisableProgramGroupPage=no
LicenseFile=
OutputDir=release
OutputBaseFilename=Downbie-1.1.0-win-x64
Compression=lzma
SolidCompression=yes
PrivilegesRequired=lowest
ChangesAssociations=yes
ChangesEnvironment=no
CreateUninstallRegKey=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "quicklaunchicon"; Description: "{cm:CreateQuickLaunchIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Source]
Source="release\Downbie-win32-x64\*"; DestDir="{app}"; Flags:ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{commondesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
