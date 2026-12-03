#define PingrVersion "1.0.0"

[Setup]
AppId=Pingr.LocalMessenger
AppName=Ryadom
AppVersion={#PingrVersion}
AppVerName=Ryadom {#PingrVersion}
AppPublisher=urbanowner1
AppComments=Co-author ChatGPT (OpenAI)
DefaultDirName={localappdata}\Programs\Pingr
UsePreviousAppDir=yes
DefaultGroupName=Ryadom
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=Pingr-Setup
Compression=lzma2
SolidCompression=yes
SetupIconFile=..\windows\runner\resources\app_icon.ico
WizardStyle=modern
DisableWelcomePage=no
CloseApplications=yes
RestartApplications=no
UninstallDisplayIcon={app}\pingr.exe

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Ryadom"; Filename: "{app}\pingr.exe"; AppUserModelID: "com.teamurban.pingr"

[InstallDelete]
Type: files; Name: "{group}\Pingr.lnk"

[Run]
Filename: "{app}\pingr.exe"; Description: "Запустить Ryadom"; Flags: nowait postinstall skipifsilent

[Code]
function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo,
  MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  ExistingExe, PreviousVersion: String;
begin
  ExistingExe := ExpandConstant('{app}\pingr.exe');
  if FileExists(ExistingExe) then
  begin
    if GetVersionNumbersString(ExistingExe, PreviousVersion) then
      Result := 'Обновление Ryadom ' + PreviousVersion + ' до {#PingrVersion}'
    else
      Result := 'Обновление установленной версии Ryadom до {#PingrVersion}';
  end
  else
    Result := 'Новая установка Pingr {#PingrVersion}';
  Result := Result + NewLine + NewLine + MemoDirInfo;
  if MemoGroupInfo <> '' then Result := Result + NewLine + NewLine + MemoGroupInfo;
  if MemoTasksInfo <> '' then Result := Result + NewLine + NewLine + MemoTasksInfo;
  Result := Result + NewLine + NewLine +
    'Установщик содержит всю программу. Загрузка приложения из интернета не требуется.';
end;
