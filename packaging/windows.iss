[Setup]
AppId=Pingr.LocalMessenger
AppName=Pingr
AppVersion=1.1.1
AppPublisher=urbanowner1
AppComments=Co-author ChatGPT (OpenAI)
DefaultDirName={localappdata}\Programs\Pingr
DefaultGroupName=Pingr
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=Pingr-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\pingr.exe

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Pingr"; Filename: "{app}\pingr.exe"

[Run]
Filename: "{app}\pingr.exe"; Description: "Launch Pingr"; Flags: nowait postinstall skipifsilent
