#ifndef MyAppVersion
  #error Supply MyAppVersion from the release tag.
#endif

[Setup]
AppId={{F51C1626-D9FC-4B3F-96E8-44376B107835}
AppName=Sameeri
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyAppVersion}
AppPublisher=SkContreras
AppPublisherURL=https://github.com/SkContreras/eri
AppUpdatesURL=https://github.com/SkContreras/eri/releases
DefaultDirName={localappdata}\Programs\Sameeri
DefaultGroupName=Sameeri
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
MinVersion=10.0
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\sameeri.exe
OutputDir=build\windows
OutputBaseFilename=sameeri-{#MyAppVersion}-windows-x64-setup
SetupIconFile=windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "build\windows\installer-input\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Sameeri"; Filename: "{app}\sameeri.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Sameeri"; Filename: "{app}\sameeri.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\sameeri.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Sameeri}"; Flags: nowait postinstall skipifsilent
