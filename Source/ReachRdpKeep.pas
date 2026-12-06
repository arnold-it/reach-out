unit ReachRdpKeep;

{ Keeps the screen of a Remote Desktop session going after the Remote Desktop
  window is closed (the session is then "disconnected").

  A disconnected session keeps running, but Windows no longer draws its
  desktop: Reach Out in it has nothing to show, and a helper sees no picture
  until someone connects with Remote Desktop again. The Reach Support Agent
  service (LocalSystem) therefore moves such a session to the PC's own screen,
  the console, as "tscon <id> /dest:console" does. The desktop keeps being
  drawn there and Reach Out keeps working; connecting with Remote Desktop
  again simply takes the session back.

  Only a disconnected session that runs Reach Out, and only while nobody is
  signed in at the console. The session is then visible, unlocked, on that
  screen, so by default this happens on virtual machines only (Proxmox/QEMU,
  Hyper-V, VMware, VirtualBox, Parallels, Xen), whose screen is a console
  window for administrators. [Service] KeepScreenOnDisconnect= in Reach.ini
  next to Reach.exe: 1 always, 0 never (only administrators can change it).

  (A minimized Remote Desktop window stops the drawing too; that is a setting
  of the PC that runs the Remote Desktop window: Reach Out Settings > Network.) }

interface

/// Called from the service loop every few seconds.
procedure KeepRdpSessionsDrawing;

implementation

uses
  Winapi.Windows, Winapi.TlHelp32, System.SysUtils, System.Classes, System.IniFiles,
  System.Win.Registry, ReachAgentLaunch;

const
  CheckEveryMs = 5000;
  RetryFailedMs = 60 * 1000;
  WTS_CURRENT_SERVER_HANDLE = 0;

{$MINENUMSIZE 4}  // C enums are 4 bytes
type
  WTS_CONNECTSTATE_CLASS = (WTSActive, WTSConnected, WTSConnectQuery, WTSShadow,
    WTSDisconnected, WTSIdle, WTSListen, WTSReset, WTSDown, WTSInit);

  PWTS_SESSION_INFOW = ^WTS_SESSION_INFOW;
  WTS_SESSION_INFOW = record
    SessionId: DWORD;
    pWinStationName: PWideChar;
    State: WTS_CONNECTSTATE_CLASS;
  end;

const
  WTSUserName = 5;   // WTS_INFO_CLASS

function WTSEnumerateSessionsW(hServer: THandle; Reserved, Version: DWORD;
  var ppSessionInfo: PWTS_SESSION_INFOW; var pCount: DWORD): BOOL; stdcall;
  external 'wtsapi32.dll';
function WTSQuerySessionInformationW(hServer: THandle; SessionId: DWORD;
  WTSInfoClass: DWORD; var ppBuffer: PWideChar; var pBytesReturned: DWORD): BOOL;
  stdcall; external 'wtsapi32.dll';
procedure WTSFreeMemory(pMemory: Pointer); stdcall; external 'wtsapi32.dll';
function WTSConnectSessionW(LogonId, TargetLogonId: ULONG; pPassword: PWideChar;
  bWait: BOOL): BOOL; stdcall; external 'wtsapi32.dll';

var
  GNextCheck: UInt64;
  GDecided: Boolean;
  GEnabled: Boolean;
  GFailedSession: DWORD = $FFFFFFFF;
  GFailedAt: UInt64;

function IsVirtualMachine: Boolean;
const
  Marks: array[0..9] of string = ('QEMU', 'KVM', 'PROXMOX', 'VMWARE', 'VIRTUALBOX',
    'VBOX', 'PARALLELS', 'VIRTUAL MACHINE', 'XEN', 'BOCHS');
var
  R: TRegistry;
  Text: string;
  M: string;
begin
  Result := False;
  Text := '';
  R := TRegistry.Create(KEY_READ);
  try
    R.RootKey := HKEY_LOCAL_MACHINE;
    if R.OpenKeyReadOnly('HARDWARE\DESCRIPTION\System\BIOS') then
    begin
      if R.ValueExists('SystemManufacturer') then
        Text := Text + ' ' + R.ReadString('SystemManufacturer');
      if R.ValueExists('SystemProductName') then
        Text := Text + ' ' + R.ReadString('SystemProductName');
    end;
  except
    // no answer: treat as a physical PC
  end;
  R.Free;
  Text := UpperCase(Text);
  for M in Marks do
    if Pos(M, Text) > 0 then
      Exit(True);
end;

procedure Decide;
var
  Ini: TIniFile;
  Setting: Integer;
  IniName: string;
begin
  GDecided := True;
  Setting := -1;  // not set: virtual machines only
  IniName := ExtractFilePath(ParamStr(0)) + 'Reach.ini';
  if FileExists(IniName) then
  begin
    Ini := TIniFile.Create(IniName);
    try
      Setting := Ini.ReadInteger('Service', 'KeepScreenOnDisconnect', -1);
    finally
      Ini.Free;
    end;
  end;
  if Setting = -1 then
    GEnabled := IsVirtualMachine
  else
    GEnabled := Setting <> 0;
  if GEnabled then
    ServiceLog('Remote Desktop: a disconnected session with Reach Out moves to the ' +
      'console, so its screen keeps going')
  else
    ServiceLog('Remote Desktop: disconnected sessions stay as they are ' +
      '([Service] KeepScreenOnDisconnect=1 in Reach.ini to change)');
end;

function SessionUser(ASession: DWORD): string;
var
  Buf: PWideChar;
  Bytes: DWORD;
begin
  Result := '';
  Buf := nil;
  if WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, ASession, WTSUserName,
    Buf, Bytes) then
  try
    Result := Buf;
  finally
    WTSFreeMemory(Buf);
  end;
end;

/// A Reach.exe (Reach Out) running in ASession?
function ReachRunsIn(ASession: DWORD): Boolean;
var
  Snap: THandle;
  E: TProcessEntry32;
  S: DWORD;
begin
  Result := False;
  Snap := CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if Snap = INVALID_HANDLE_VALUE then
    Exit;
  try
    E.dwSize := SizeOf(E);
    if Process32First(Snap, E) then
      repeat
        if SameText(E.szExeFile, 'Reach.exe') and
          ProcessIdToSessionId(E.th32ProcessID, S) and (S = ASession) then
          Exit(True);
      until not Process32Next(Snap, E);
  finally
    CloseHandle(Snap);
  end;
end;

/// The same through tscon.exe, when the API call is refused. Reach.exe is
/// 32-bit: Sysnative is the real System32 on 64-bit Windows.
function TsconToConsole(ASession: DWORD): Boolean;
var
  Exe, CmdLine: string;
  Si: TStartupInfo;
  Pi: TProcessInformation;
  Code: DWORD;
begin
  Result := False;
  Exe := GetEnvironmentVariable('SystemRoot') + '\Sysnative\tscon.exe';
  if not FileExists(Exe) then
    Exe := GetEnvironmentVariable('SystemRoot') + '\System32\tscon.exe';
  CmdLine := Format('"%s" %d /dest:console', [Exe, ASession]);
  UniqueString(CmdLine);
  FillChar(Si, SizeOf(Si), 0);
  Si.cb := SizeOf(Si);
  if not CreateProcess(nil, PChar(CmdLine), nil, nil, False, CREATE_NO_WINDOW, nil,
    nil, Si, Pi) then
    Exit;
  try
    if WaitForSingleObject(Pi.hProcess, 10000) = WAIT_OBJECT_0 then
      Result := GetExitCodeProcess(Pi.hProcess, Code) and (Code = 0);
  finally
    CloseHandle(Pi.hThread);
    CloseHandle(Pi.hProcess);
  end;
end;

procedure KeepRdpSessionsDrawing;
var
  Now64: UInt64;
  Console, Count, I: DWORD;
  Info, P: PWTS_SESSION_INFOW;
begin
  Now64 := GetTickCount64;
  if Now64 < GNextCheck then
    Exit;
  GNextCheck := Now64 + CheckEveryMs;
  if not GDecided then
    Decide;
  if not GEnabled then
    Exit;
  Console := WTSGetActiveConsoleSessionId;
  if Console = $FFFFFFFF then
    Exit;
  // Somebody is signed in at the PC's own screen: never take it over
  if SessionUser(Console) <> '' then
    Exit;
  Info := nil;
  if not WTSEnumerateSessionsW(WTS_CURRENT_SERVER_HANDLE, 0, 1, Info, Count) then
    Exit;
  try
    P := Info;
    for I := 1 to Count do
    begin
      if (P.State = WTSDisconnected) and (P.SessionId <> 0) and
        (P.SessionId <> Console) and
        not ((P.SessionId = GFailedSession) and (Now64 - GFailedAt < RetryFailedMs)) and
        (SessionUser(P.SessionId) <> '') and ReachRunsIn(P.SessionId) then
      begin
        if WTSConnectSessionW(P.SessionId, Console, PWideChar(''), False) or
          TsconToConsole(P.SessionId) then
          ServiceLog(Format('Remote Desktop: session %d was disconnected; moved to ' +
            'the console so Reach Out can keep showing it', [P.SessionId]))
        else
        begin
          GFailedSession := P.SessionId;
          GFailedAt := Now64;
          ServiceLog(Format('Remote Desktop: could not move session %d to the ' +
            'console: %s', [P.SessionId, SysErrorMessage(GetLastError)]));
        end;
        Break;  // one at a time
      end;
      Inc(P);
    end;
  finally
    WTSFreeMemory(Info);
  end;
end;

end.
