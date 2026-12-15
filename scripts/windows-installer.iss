#if VER < EncodeVer(7, 0, 0)
  #error 需要 Inno Setup 7 或更高版本。
#endif

[Setup]
AppId=com.coolyang.transnap
AppName=TranSnap
AppVersion={#AppVersion}
VersionInfoVersion={#FileVersion}
AppPublisher=The TranSnap Authors
AppPublisherURL=https://github.com/1504101951/TranSnap
AppSupportURL=https://github.com/1504101951/TranSnap/issues
DefaultDirName={localappdata}\Programs\TranSnap
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
SetupArchitecture=x64
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19041
OutputBaseFilename=TranSnap-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\TranSnap.exe
CloseApplications=yes
RestartApplications=no
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "zhcn"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\TranSnap"; Filename: "{app}\TranSnap.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\TranSnap.exe"; WorkingDir: "{app}"; Flags: nowait

[Code]
function FindWindow(ClassName, WindowName: String): HWND;
  external 'FindWindowW@user32.dll stdcall';

function CloseTranSnap: Boolean;
var
  Main: HWND;
  Attempt: Integer;
begin
  Result := True;
  if not CheckForMutexes('Local\TranSnapInstance') then Exit;
  Main := FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', 'TranSnap');
  if Main <> 0 then PostMessage(Main, $0010, 0, 0);
  for Attempt := 1 to 300 do begin
    if not CheckForMutexes('Local\TranSnapInstance') then Exit;
    Sleep(100);
  end;
  Result := False;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not CloseTranSnap then
    Result := 'TranSnap 仍在运行。请先保存采集结果并退出 TranSnap，再重试安装。';
end;

function InitializeUninstall: Boolean;
begin
  Result := CloseTranSnap;
  if not Result then
    SuppressibleMsgBox('TranSnap 仍在运行。请先保存采集结果并退出 TranSnap，再重试卸载。', mbError, MB_OK, IDOK);
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  AppPath, Command, RunKey: String;
  Code: Integer;
begin
  if Step <> usUninstall then Exit;
  AppPath := ExpandConstant('{app}\TranSnap.exe');
  RunKey := 'Software\Microsoft\Windows\CurrentVersion\Run';
  if RegQueryStringValue(HKEY_CURRENT_USER, RunKey, 'TranSnap', Command) and
     (CompareText(Command, '"' + AppPath + '" --launched-at-login') = 0) then
    RegDeleteValue(HKEY_CURRENT_USER, RunKey, 'TranSnap');
  if UninstallSilent then Exit;
  if not Exec(AppPath, '--uninstall-options', ExpandConstant('{app}'), SW_SHOW, ewWaitUntilTerminated, Code) or
     (Code <> 0) then
    MsgBox('未能完成 TranSnap 数据清理。请检查应用数据目录及 Windows 凭据管理器。', mbError, MB_OK);
end;
