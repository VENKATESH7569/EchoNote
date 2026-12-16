[Setup]
AppId=EchoNote.Desktop
AppName=EchoNote
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\EchoNote
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
SetupIconFile={#AppIcon}
UninstallDisplayIcon={app}\EchoNote.exe
Compression=lzma2/fast
SolidCompression=yes
SetupLogging=yes
RestartApplications=no
DisableProgramGroupPage=yes
[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "\_internal\update-build.txt,\_internal\VCRUNTIME140*.dll"; Flags: recursesubdirs createallsubdirs ignoreversion
; A still-exiting inference process can hold these libraries open. For equal
; versions, replace only if the file contents differ.
Source: "{#SourceDir}\_internal\VCRUNTIME140*.dll"; DestDir: "{app}\_internal"; Flags: replacesameversion
Source: "{#SourceDir}\_internal\update-build.txt"; DestDir: "{app}\_internal"; Flags: ignoreversion
[Icons]
Name: "{userprograms}\EchoNote"; Filename: "{app}\EchoNote.exe"; AppUserModelID: "EchoNote.Desktop"
[UninstallDelete]
Type: files; Name: "{app}\echonote-runtime.json"
Type: files; Name: "{app}\installed-build.txt"
[Run]
Filename: "{app}\EchoNote.exe"; Description: "Open EchoNote"; Flags: postinstall nowait skipifsilent

Filename: "{app}\EchoNote.exe"; Flags: nowait skipifnotsilent; Check: IsUpdaterRun

[Code]
procedure CurStepChanged(CurStep: TSetupStep);
var
  Build: AnsiString;
begin
  if CurStep = ssPostInstall then begin
    if not LoadStringFromFile(ExpandConstant('{app}\_internal\update-build.txt'), Build) then
      RaiseException('Could not read the installed build.');
    if not SaveStringToFile(ExpandConstant('{app}\installed-build.txt'), Build, False) then
      RaiseException('Could not confirm installation. Run the installer again to repair EchoNote.');
  end;
end;

function OpenProcess(Access: LongWord; Inherit: Boolean; Pid: LongWord): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(Handle: THandle; Timeout: LongWord): LongWord;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Pid: Integer;
  Handle: THandle;
begin
  Result := '';
  Pid := StrToIntDef(ExpandConstant('{param:ECHONOTEPID|0}'), 0);
  if Pid <= 0 then Exit;
  Handle := OpenProcess($00100000, False, Pid);
  if Handle = 0 then Exit;
  try
    if WaitForSingleObject(Handle, 60000) <> 0 then
      Result := 'EchoNote is still closing. Finish the active session and retry the update.';
  finally
    CloseHandle(Handle);
  end;
end;

function IsUpdaterRun: Boolean;
begin
  Result := ExpandConstant('{param:ECHONOTEUPDATE|0}') = '1';
end;
