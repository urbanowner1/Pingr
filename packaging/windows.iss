#define PingrVersion "1.0.0"

[Setup]
AppId=Pingr.LocalMessenger
AppName=Pingr
AppVersion={#PingrVersion}
AppVerName=Pingr {#PingrVersion}
AppPublisher=urbanowner1
AppComments=Co-author ChatGPT (OpenAI)
DefaultDirName={localappdata}\Programs\Pingr
UsePreviousAppDir=yes
DefaultGroupName=Pingr
UsePreviousGroup=no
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
UninstallDisplayName=Pingr
UninstallDisplayIcon={app}\pingr.exe

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Дополнительно:"; Flags: unchecked

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Pingr"; Filename: "{app}\pingr.exe"
Name: "{group}\Удалить Pingr"; Filename: "{uninstallexe}"
Name: "{autodesktop}\Pingr"; Filename: "{app}\pingr.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\pingr.exe"; Description: "Запустить Pingr"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: filesandordirs; Name: "{app}"

[Code]
var
  KeepDataPage: TInputOptionWizardPage;

function UserDataDir: String;
begin
  Result := ExpandConstant('{userappdata}\dev.pingr\pingr');
end;

procedure InitializeWizard;
begin
  KeepDataPage := CreateInputOptionPage(wpSelectTasks,
    'Пользовательские данные',
    'Что сделать с данными при удалении приложения',
    'История чатов, профили и настройки хранятся отдельно от программы. ' +
    'Оставьте флажок, чтобы сохранить их при удалении и восстановить при повторной установке.',
    True, False);
  KeepDataPage.Add('Сохранить пользовательские данные, историю чатов и настройки профиля');
  KeepDataPage.Values[0] := True;
end;

function ShouldKeepData: Boolean;
begin
  Result := (KeepDataPage = nil) or KeepDataPage.Values[0];
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo,
  MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  ExistingExe, PreviousVersion: String;
begin
  Result := '';
  if MemoUserInfoInfo <> '' then Result := Result + MemoUserInfoInfo;
  if MemoDirInfo <> '' then Result := Result + NewLine + NewLine + MemoDirInfo;
  if MemoGroupInfo <> '' then Result := Result + NewLine + NewLine + MemoGroupInfo;
  if MemoTasksInfo <> '' then Result := Result + NewLine + NewLine + MemoTasksInfo;
  ExistingExe := ExpandConstant('{app}\pingr.exe');
  if FileExists(ExistingExe) then
  begin
    if not GetVersionNumbersString(ExistingExe, PreviousVersion) then
      PreviousVersion := '';
    if PreviousVersion <> '' then
      Result := Result + NewLine + NewLine +
        'Установленная версия: ' + PreviousVersion + '. Данные профиля сохраняются.';
  end;
  Result := Result + NewLine + NewLine +
    'Установщик содержит всю программу. Загрузка приложения из интернета не требуется.';
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    DataDir := UserDataDir;
    if not ShouldKeepData then
    begin
      if DirExists(DataDir) then
        DelTree(DataDir, True, True, True);
    end;
  end;
end;
