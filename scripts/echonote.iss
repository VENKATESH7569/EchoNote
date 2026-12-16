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
DisableProgramGroupPage=yes
[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
[Icons]
Name: "{userprograms}\EchoNote"; Filename: "{app}\EchoNote.exe"; AppUserModelID: "EchoNote.Desktop"
[UninstallDelete]
Type: files; Name: "{app}\echonote-runtime.json"
[Run]
Filename: "{app}\EchoNote.exe"; Description: "Open EchoNote"; Flags: postinstall nowait skipifsilent

Filename: "{app}\EchoNote.exe"; Flags: nowait skipifnotsilent; Check: IsUpdaterRun

[Code]
function IsUpdaterRun: Boolean;
begin
  Result := ExpandConstant('{param:ECHONOTEUPDATE|0}') = '1';
end;
