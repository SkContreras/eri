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
DisableStartupPrompt=yes
DisableWelcomePage=yes
DisableDirPage=yes
DisableFinishedPage=yes
ShowLanguageDialog=no
PrivilegesRequired=lowest
ChangesAssociations=yes
MinVersion=10.0
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\sameeri.exe
OutputDir=build\windows
OutputBaseFilename=sameeri-{#MyAppVersion}-windows-x64-autosetup
SetupIconFile=windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "build\windows\MicrosoftEdgeWebview2Setup.exe"; Flags: dontcopy
Source: "build\windows\installer-input\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Registry]
Root: HKCU; Subkey: "Software\Classes\sameeri"; ValueType: string; ValueName: ""; ValueData: "URL:Sameeri"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\sameeri"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\sameeri\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\sameeri.exe"",0"
Root: HKCU; Subkey: "Software\Classes\sameeri\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\sameeri.exe"" ""%1"""

[Icons]
Name: "{group}\Sameeri"; Filename: "{app}\sameeri.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\sameeri.exe"; WorkingDir: "{app}"; Flags: nowait skipifsilent

[CustomMessages]
spanish.WebViewFailed=No se pudo instalar Microsoft Edge WebView2. Comprueba la conexión a Internet y vuelve a intentar.
english.WebViewFailed=Microsoft Edge WebView2 could not be installed. Check your internet connection and try again.

[Code]
const
  WebViewKey = 'Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';

function HasWebView2(Root: Integer): Boolean;
var
  Version: String;
begin
  Result := RegQueryStringValue(Root, WebViewKey, 'pv', Version) and
    (Version <> '') and (Version <> '0.0.0.0');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ExitCode: Integer;
begin
  Result := '';
  if HasWebView2(HKLM32) or HasWebView2(HKCU) then Exit;
  ExtractTemporaryFile('MicrosoftEdgeWebview2Setup.exe');
  if not Exec(ExpandConstant('{tmp}\MicrosoftEdgeWebview2Setup.exe'), '/silent /install',
      '', SW_HIDE, ewWaitUntilTerminated, ExitCode) or
      not (HasWebView2(HKLM32) or HasWebView2(HKCU)) then
    Result := CustomMessage('WebViewFailed');
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  { The progress window stays visible during an ordinary double-click install. }
  if (CurPageID = wpReady) and not WizardSilent then
    PostMessage(WizardForm.NextButton.Handle, $00F5, 0, 0); { BM_CLICK }
end;
