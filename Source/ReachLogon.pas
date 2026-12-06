unit ReachLogon;

{ Reach Out at the Windows sign-in screen.

  After the helper restarts a PC, or on a PC that is always reachable
  (Unattended on, service mode on, a Pro license on one side), the support
  service (ReachServiceHost) starts "Reach.exe /logon" as SYSTEM in the console
  session while nobody is signed in there. That copy connects to the relay with
  the PC's kept (pinned) ID and lets the helper see and use the sign-in screen
  through the existing desktop broker (ReachCapture). As soon as someone signs
  in it tells the helper (mkLogonHandover), says BYE to the relay and quits; the
  person's own Reach Out then takes the ID over and the helper reconnects.

  Who may connect at the sign-in screen:
  - the helper who restarted the PC. Just before the restart the helped PC made
    a one-time restart ticket (32 random bytes) and gave it to that helper over
    the end-to-end encrypted session (mkRestartTicket). Only its SHA-256 is kept
    here, for 15 minutes. The same ticket also lets that helper back in once
    after the sign-in without the consent question; then it is used up.
  - any helper, when this PC has Unattended on and service mode is on (an
    administrator switch); the relay still requires a Pro license for that.

  Settings live in HKLM\SOFTWARE\Reach Out\Logon, a key only SYSTEM and
  Administrators can read or write. The person's own Reach Out cannot write
  there: it hands its server, kept ID and license to the SYSTEM desktop broker
  over the local broker pipe (BrokerCall), and the broker checks and writes
  them. The ID secret and license key are also DPAPI-encrypted for this PC.
  A restart ticket can only be made from an allowed Reach session. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes;

const
  /// Event the service sets to ask the sign-in screen client to leave.
  LogonQuitEventName = 'Global\ReachLogonQuit';
  /// Event the desktop broker sets to ask the service for Ctrl+Alt+Del.
  LogonSasEventName = 'Global\ReachSendSas';
  /// Minutes a restart ticket stays valid (counted from the restart click).
  LogonTicketMinutes = 15;

/// Reach.exe /logon: runs the sign-in screen client until someone signs in.
procedure RunLogonClient;

/// Service: True when a sign-in screen client should run now (a valid restart
/// ticket, or Unattended + service mode) and the settings are complete.
function LogonClientWanted: Boolean;

/// Service: like LogonClientWanted, with the reason in words when it is not
/// wanted (for the log).
function LogonClientWhy(out AWhy: string): Boolean;

/// Service: a restart ticket is waiting for its helper (not used or expired).
function RestartTicketPending: Boolean;

/// Someone is signed in to ASessionId (Windows knows a user name for it).
function SessionHasUser(ASessionId: DWORD): Boolean;

/// A named event only SYSTEM can open (manual reset, not set).
function CreateSystemEvent(const AName: string): THandle;

/// Service: lets Windows accept Ctrl+Alt+Del from services (SendSAS), unless a
/// policy already decides it. Logged.
procedure AllowSoftwareSas;

/// Service: Ctrl+Alt+Del on the console (SendSAS from sas.dll).
function SendSasNow: Boolean;

/// Service: starts / stops the service's own small pipe for the settings and
/// restart tickets of a Reach Out that is not on the PC's screen (a Remote
/// Desktop session has no desktop broker).
procedure StartLogonServicePipe;
procedure StopLogonServicePipe;

implementation

uses
  Winapi.Messages, System.Win.Registry, System.DateUtils, System.NetEncoding, System.StrUtils,
  Vcl.Forms,
  Vcl.ExtCtrls, ReachCrypto, ReachNet, ReachCapture, ReachSession,
  ReachAgentLaunch;

const
  LogonKey = 'SOFTWARE\Reach Out\Logon';
  // Only SYSTEM and Administrators, not inherited from SOFTWARE (users can read
  // that); CI so values written later keep it
  LogonKeySddl = 'D:P(A;CI;KA;;;SY)(A;CI;KA;;;BA)';
  SystemOnlySddl = 'D:P(A;;GA;;;SY)';
  ServiceModeKey = 'SOFTWARE\Reach Out';
  ServiceModeValue = 'KeepReachRunning';
  CRYPTPROTECT_UI_FORBIDDEN = $1;
  CRYPTPROTECT_LOCAL_MACHINE = $4;
  WTSUserName = 5;
  RepublishMs = 10 * 60 * 1000;  // send unchanged settings again this often
  HandoverWaitMs = 3000;         // leaving: time for the helper to hear it

type
  TDataBlob = record
    cbData: DWORD;
    pbData: PByte;
  end;
  PDataBlob = ^TDataBlob;

  TLogonConfig = record
    Host: string;
    Port: Integer;
    RelayKey: string;     // 128 hex digits, required (no trust on first use)
    TcpPorts: string;
    ID: string;           // the kept ID (9 digits)
    Secret: string;       // 64 hex digits that claim it
    License: string;      // '' = the free key
    Unattended: Boolean;  // the person's Unattended switch
    UserName: string;     // who set it, for the log
    TicketHash: string;   // SHA-256 of the restart ticket, lower-case hex
    TicketExpires: Int64; // Unix seconds (UTC)
    function Complete: Boolean;
    function TicketValid: Boolean;
  end;

function CryptProtectData(pDataIn: PDataBlob; szDataDescr: PWideChar;
  pOptionalEntropy: PDataBlob; pvReserved: Pointer; pPromptStruct: Pointer;
  dwFlags: DWORD; pDataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptProtectData';
function CryptUnprotectData(pDataIn: PDataBlob; ppszDataDescr: Pointer;
  pOptionalEntropy: PDataBlob; pvReserved: Pointer; pPromptStruct: Pointer;
  dwFlags: DWORD; pDataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptUnprotectData';
function ConvertSddl(StringSecurityDescriptor: PWideChar;
  StringSDRevision: DWORD; out SecurityDescriptor: Pointer;
  SecurityDescriptorSize: PULONG): BOOL; stdcall;
  external 'advapi32.dll' name 'ConvertStringSecurityDescriptorToSecurityDescriptorW';
function WTSQuerySessionInformationW(hServer: THandle; SessionId: DWORD;
  WTSInfoClass: Integer; out ppBuffer: PWideChar; out pBytesReturned: DWORD): BOOL;
  stdcall; external 'wtsapi32.dll';
procedure WTSFreeMemory(pMemory: Pointer); stdcall; external 'wtsapi32.dll';

var
  GEntropy: TBytes;
  // Person's Reach Out: what was last handed to the broker, and by which client
  GLastPublished: string;
  GPublishedBy: TReachClient;
  GNextRepublish: UInt64;
  GPublishFailLogged: Boolean;
  // SYSTEM broker: the last settings line it logged (logged when it changes)
  GLastSavedLog: string;

{ Small helpers }

function NowUnix: Int64;
begin
  Result := DateTimeToUnix(Now, False);
end;

function EntropyBlob: TDataBlob;
begin
  if Length(GEntropy) = 0 then
    GEntropy := TEncoding.UTF8.GetBytes('Reach Out sign-in screen v1');
  Result.cbData := Length(GEntropy);
  Result.pbData := @GEntropy[0];
end;

function MachineProtect(const AText: string): string;
var
  InB, OutB, Ent: TDataBlob;
  Plain, Cipher: TBytes;
  B64: TBase64Encoding;
begin
  Result := '';
  Plain := TEncoding.UTF8.GetBytes(AText);
  if Length(Plain) = 0 then
    Exit;
  InB.cbData := Length(Plain);
  InB.pbData := @Plain[0];
  Ent := EntropyBlob;
  if not CryptProtectData(@InB, nil, @Ent, nil, nil,
    CRYPTPROTECT_UI_FORBIDDEN or CRYPTPROTECT_LOCAL_MACHINE, @OutB) then
    Exit;
  try
    SetLength(Cipher, OutB.cbData);
    Move(OutB.pbData^, Cipher[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  B64 := TBase64Encoding.Create(0);  // no line breaks
  try
    Result := B64.EncodeBytesToString(Cipher);
  finally
    B64.Free;
  end;
end;

function MachineUnprotect(const AText: string): string;
var
  InB, OutB, Ent: TDataBlob;
  Cipher, Plain: TBytes;
begin
  Result := '';
  if AText = '' then
    Exit;
  try
    Cipher := TNetEncoding.Base64.DecodeStringToBytes(AText);
  except
    Exit;
  end;
  if Length(Cipher) = 0 then
    Exit;
  InB.cbData := Length(Cipher);
  InB.pbData := @Cipher[0];
  Ent := EntropyBlob;
  if not CryptUnprotectData(@InB, nil, @Ent, nil, nil,
    CRYPTPROTECT_UI_FORBIDDEN, @OutB) then
    Exit;
  try
    SetLength(Plain, OutB.cbData);
    if OutB.cbData > 0 then
      Move(OutB.pbData^, Plain[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  Result := TEncoding.UTF8.GetString(Plain);
end;

function IsHex(const S: string; ALen: Integer): Boolean;
var
  C: Char;
begin
  Result := Length(S) = ALen;
  if Result then
    for C in S do
      if not CharInSet(C, ['0'..'9', 'a'..'f', 'A'..'F']) then
        Exit(False);
end;

function IsDigits(const S: string; ALen: Integer): Boolean;
var
  C: Char;
begin
  Result := (Length(S) = ALen) and (S[1] <> '0');
  if Result then
    for C in S do
      if not CharInSet(C, ['0'..'9']) then
        Exit(False);
end;

function IsPlain(const S: string; AMax: Integer): Boolean;
var
  C: Char;
begin
  Result := Length(S) <= AMax;
  if Result then
    for C in S do
      if (C < ' ') or (C = #127) then
        Exit(False);
end;

function IsPortList(const S: string): Boolean;
var
  C: Char;
begin
  Result := Length(S) <= 64;
  if Result then
    for C in S do
      if not CharInSet(C, ['0'..'9', ',']) then
        Exit(False);
end;

function TicketHashOf(const ATicketHex: string): string;
begin
  Result := LowerCase(BytesToHex(Sha256(HexToBytes(ATicketHex))));
end;

function ServiceModeIsOn: Boolean;
var
  Reg: TRegistry;
begin
  Result := False;
  Reg := TRegistry.Create(KEY_READ or KEY_WOW64_64KEY);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    try
      if Reg.OpenKeyReadOnly(ServiceModeKey) and Reg.ValueExists(ServiceModeValue) then
        Result := Reg.ReadInteger(ServiceModeValue) <> 0;
    except
      Result := False;
    end;
  finally
    Reg.Free;
  end;
end;

function CreateSystemEvent(const AName: string): THandle;
var
  SA: TSecurityAttributes;
  SD: Pointer;
begin
  Result := 0;
  SD := nil;
  if not ConvertSddl(SystemOnlySddl, 1, SD, nil) then
    Exit;
  try
    FillChar(SA, SizeOf(SA), 0);
    SA.nLength := SizeOf(SA);
    SA.lpSecurityDescriptor := SD;
    Result := CreateEvent(@SA, True, False, PChar(AName));
  finally
    LocalFree(HLOCAL(SD));
  end;
end;

function SessionHasUser(ASessionId: DWORD): Boolean;
var
  Buf: PWideChar;
  Len: DWORD;
begin
  Result := False;
  Buf := nil;
  if WTSQuerySessionInformationW(0, ASessionId, WTSUserName, Buf, Len) then
    try
      Result := (Buf <> nil) and (Buf^ <> #0);
    finally
      WTSFreeMemory(Buf);
    end;
end;

{ Settings in HKLM\SOFTWARE\Reach Out\Logon }

function TLogonConfig.Complete: Boolean;
begin
  Result := (Host <> '') and (Port > 0) and (Port < 65536) and
    IsHex(RelayKey, 128) and IsDigits(ID, 9) and IsHex(Secret, 64);
end;

function TLogonConfig.TicketValid: Boolean;
begin
  Result := IsHex(TicketHash, 64) and (NowUnix < TicketExpires);
end;

function LoadConfig(out ACfg: TLogonConfig): Boolean;
var
  Reg: TRegistry;

  function S(const AName: string): string;
  begin
    if Reg.ValueExists(AName) then
      Result := Reg.ReadString(AName)
    else
      Result := '';
  end;

begin
  ACfg := Default(TLogonConfig);
  Result := False;
  Reg := TRegistry.Create(KEY_READ or KEY_WOW64_64KEY);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    try
      if not Reg.OpenKeyReadOnly(LogonKey) then
        Exit;
      ACfg.Host := S('Host');
      ACfg.Port := StrToIntDef(S('Port'), 0);
      ACfg.RelayKey := S('RelayKey');
      ACfg.TcpPorts := S('TcpPorts');
      ACfg.ID := S('ID');
      ACfg.Secret := MachineUnprotect(S('Secret'));
      ACfg.License := MachineUnprotect(S('License'));
      ACfg.Unattended := S('Unattended') = '1';
      ACfg.UserName := S('User');
      ACfg.TicketHash := S('TicketHash');
      ACfg.TicketExpires := StrToInt64Def(S('TicketExpires'), 0);
      Result := True;
    except
      Result := False;
    end;
  finally
    Reg.Free;
  end;
end;

/// Opens (creating it with its SYSTEM/Administrators-only access) the key for
/// writing. Only the SYSTEM broker and the service write here.
function OpenConfigForWrite(out AReg: TRegistry): Boolean;
var
  SA: TSecurityAttributes;
  SD: Pointer;
  Key: HKEY;
  Disp: DWORD;
begin
  Result := False;
  AReg := nil;
  SD := nil;
  if not ConvertSddl(LogonKeySddl, 1, SD, nil) then
    Exit;
  try
    FillChar(SA, SizeOf(SA), 0);
    SA.nLength := SizeOf(SA);
    SA.lpSecurityDescriptor := SD;
    if RegCreateKeyEx(HKEY_LOCAL_MACHINE, LogonKey, 0, nil,
      REG_OPTION_NON_VOLATILE, KEY_READ or KEY_WRITE or KEY_WOW64_64KEY, @SA,
      Key, @Disp) <> ERROR_SUCCESS then
      Exit;
    RegCloseKey(Key);
  finally
    LocalFree(HLOCAL(SD));
  end;
  AReg := TRegistry.Create(KEY_READ or KEY_WRITE or KEY_WOW64_64KEY);
  AReg.RootKey := HKEY_LOCAL_MACHINE;
  Result := AReg.OpenKey(LogonKey, False);
  if not Result then
    FreeAndNil(AReg);
end;

procedure ClearTicket;
var
  Reg: TRegistry;
begin
  if not OpenConfigForWrite(Reg) then
    Exit;
  try
    Reg.DeleteValue('TicketHash');
    Reg.DeleteValue('TicketExpires');
  finally
    Reg.Free;
  end;
end;

{ Broker side (SYSTEM): writes what the person's Reach Out hands over }

function ParseLines(const AText: string): TStringList;
begin
  Result := TStringList.Create;
  Result.NameValueSeparator := '=';
  Result.Text := AText;
end;

function SaveConfigText(const AText: string): Boolean;
var
  L: TStringList;
  Cfg: TLogonConfig;
  Reg: TRegistry;
begin
  Result := False;
  Cfg := Default(TLogonConfig);
  L := ParseLines(AText);
  try
    if Trim(AText) = '' then
    begin
      // The person stopped keeping the ID: forget everything
      if not OpenConfigForWrite(Reg) then
        Exit;
      try
        Reg.CloseKey;
        Reg.DeleteKey(LogonKey);
      finally
        Reg.Free;
      end;
      ServiceLog('Sign-in screen: settings removed (the ID is no longer kept)');
      Exit(True);
    end;
    Cfg.Host := Trim(L.Values['host']);
    Cfg.Port := StrToIntDef(L.Values['port'], 0);
    Cfg.RelayKey := Trim(L.Values['key']);
    Cfg.TcpPorts := Trim(L.Values['tcp']);
    Cfg.ID := Trim(L.Values['id']);
    Cfg.Secret := Trim(L.Values['secret']);
    Cfg.License := Trim(L.Values['license']);
    Cfg.Unattended := L.Values['unattended'] = '1';
    Cfg.UserName := Trim(L.Values['user']);
    // Checked here, in the SYSTEM broker: the sender is only a user program
    if not Cfg.Complete or not IsPlain(Cfg.Host, 253) or (Pos(' ', Cfg.Host) > 0) or
       not IsPlain(Cfg.License, 2000) or not IsPlain(Cfg.UserName, 256) or
       not IsPortList(Cfg.TcpPorts) then
    begin
      ServiceLog(Format('Sign-in screen: settings from Reach Out refused ' +
        '(incomplete or invalid: host "%s", port %d, key %d chars, ID "%s", ' +
        'secret %d chars, tcp "%s")', [Cfg.Host, Cfg.Port, Length(Cfg.RelayKey),
        Cfg.ID, Length(Cfg.Secret), Cfg.TcpPorts]));
      Exit;
    end;
    if not OpenConfigForWrite(Reg) then
    begin
      ServiceLog('Sign-in screen: could not write ' + LogonKey);
      Exit;
    end;
    try
      Reg.WriteString('Host', Cfg.Host);
      Reg.WriteString('Port', IntToStr(Cfg.Port));
      Reg.WriteString('RelayKey', Cfg.RelayKey);
      Reg.WriteString('TcpPorts', Cfg.TcpPorts);
      Reg.WriteString('ID', Cfg.ID);
      Reg.WriteString('Secret', MachineProtect(Cfg.Secret));
      Reg.WriteString('License', MachineProtect(Cfg.License));
      Reg.WriteString('Unattended', IntToStr(Ord(Cfg.Unattended)));
      Reg.WriteString('User', Cfg.UserName);
      Result := True;
    finally
      Reg.Free;
    end;
    if Format('%s|%s|%d|%d', [Cfg.ID, Cfg.Host, Cfg.Port, Ord(Cfg.Unattended)]) <>
       GLastSavedLog then
    begin
      GLastSavedLog := Format('%s|%s|%d|%d',
        [Cfg.ID, Cfg.Host, Cfg.Port, Ord(Cfg.Unattended)]);
      ServiceLog(Format('Sign-in screen: settings saved for ID %s on %s:%d ' +
        '(user %s, unattended %s)', [FormatReachID(Cfg.ID), Cfg.Host, Cfg.Port,
        Cfg.UserName, IfThen(Cfg.Unattended, 'on', 'off')]));
    end;
  finally
    L.Free;
  end;
end;

function SaveTicketHex(const ATicketHex: string): Boolean;
var
  Reg: TRegistry;
begin
  Result := False;
  if not IsHex(ATicketHex, 64) then
  begin
    ServiceLog('Sign-in screen: restart ticket refused (not 64 hex digits)');
    Exit;
  end;
  if not OpenConfigForWrite(Reg) then
  begin
    ServiceLog('Sign-in screen: restart ticket not kept, could not write ' +
      LogonKey + ' (' + SysErrorMessage(GetLastError) + ')');
    Exit;
  end;
  try
    // The broker's own clock sets the end; the sender cannot make it longer
    Reg.WriteString('TicketHash', TicketHashOf(ATicketHex));
    Reg.WriteString('TicketExpires', IntToStr(NowUnix + LogonTicketMinutes * 60));
    Result := True;
  finally
    Reg.Free;
  end;
  ServiceLog(Format('Sign-in screen: restart ticket kept for %d minutes',
    [LogonTicketMinutes]));
end;

function CheckTicketHex(const ATicketHex: string; AConsume: Boolean): Boolean;
var
  Cfg: TLogonConfig;
begin
  Result := IsHex(ATicketHex, 64) and LoadConfig(Cfg) and Cfg.TicketValid and
    SameBytesConstTime(TextBytes(TicketHashOf(ATicketHex)),
      TextBytes(LowerCase(Cfg.TicketHash)));
  if Result and AConsume then
  begin
    ClearTicket;
    ServiceLog('Sign-in screen: restart ticket used after the sign-in');
  end;
end;

function SignalSas: Boolean;
var
  H: THandle;
begin
  H := OpenEvent(EVENT_MODIFY_STATE, False, LogonSasEventName);
  Result := H <> 0;
  if Result then
  begin
    Result := SetEvent(H);
    CloseHandle(H);
  end;
end;

function BrokerExtra(ACommand: Byte; const ARequest: TBytes; AAllowed: Boolean;
  out AResponse: TBytes): Boolean;
var
  Text: string;
  L: TStringList;
begin
  Result := False;
  AResponse := nil;
  if Length(ARequest) > 8192 then
    Exit;
  if Length(ARequest) > 0 then
    Text := TEncoding.UTF8.GetString(ARequest)
  else
    Text := '';
  case ACommand of
    BrokerCmdLogonConfig:
      Result := SaveConfigText(Text);
    BrokerCmdLogonTicket:
      // Only from a Reach session that was allowed
      if AAllowed then
      begin
        L := ParseLines(Text);
        try
          Result := SaveTicketHex(Trim(L.Values['ticket']));
        finally
          L.Free;
        end;
      end
      else
        ServiceLog('Sign-in screen: restart ticket refused (the Reach Out ' +
          'session asking for it was not allowed on this broker connection)');
    BrokerCmdLogonCheck:
      begin
        L := ParseLines(Text);
        try
          AResponse := TBytes.Create(Ord(CheckTicketHex(Trim(L.Values['ticket']),
            L.Values['consume'] = '1')));
          Result := True;
        finally
          L.Free;
        end;
      end;
    BrokerCmdSas:
      if AAllowed then
        Result := SignalSas;
  end;
end;

{ The person's own Reach Out: hands settings and tickets to the broker }

{ The service's own pipe (Remote Desktop sessions) }

const
  LogonPipeName = '\\.\pipe\ReachLogonService';
  LogonPipeSddl = 'D:P(A;;GA;;;SY)(A;;GRGW;;;IU)';
  LogonPipeMax = 8192;
  LogonPipeRejectRemote = $00000008;
  LogonPipeFirstInstance = $00080000;
  LogonQueryLimited = $1000;

type
  TLogonPipeHeader = packed record
    Command: Byte;
    Status: Byte;    // answer: 0 = done
    Length: DWORD;
  end;

  TLogonPipeThread = class(TThread)
  protected
    procedure Execute; override;
  end;

function LpCancelSynchronousIo(hThread: THandle): BOOL; stdcall;
  external kernel32 name 'CancelSynchronousIo';
function LpGetNamedPipeClientProcessId(Pipe: THandle; out ClientProcessId: ULONG): BOOL;
  stdcall; external kernel32 name 'GetNamedPipeClientProcessId';
function LpGetNamedPipeServerSessionId(Pipe: THandle; out ServerSessionId: ULONG): BOOL;
  stdcall; external kernel32 name 'GetNamedPipeServerSessionId';
function LpQueryFullProcessImageName(hProcess: THandle; dwFlags: DWORD;
  lpExeName: PWideChar; var lpdwSize: DWORD): BOOL; stdcall;
  external kernel32 name 'QueryFullProcessImageNameW';

var
  GLogonPipeThread: TLogonPipeThread;

function PipeRead(H: THandle; var ABuf; ALen: DWORD): Boolean;
var
  P: PByte;
  Got: DWORD;
begin
  P := @ABuf;
  while ALen > 0 do
  begin
    if not ReadFile(H, P^, ALen, Got, nil) or (Got = 0) then
      Exit(False);
    Inc(P, Got);
    Dec(ALen, Got);
  end;
  Result := True;
end;

function PipeWrite(H: THandle; const ABuf; ALen: DWORD): Boolean;
var
  P: PByte;
  Done: DWORD;
begin
  P := @ABuf;
  while ALen > 0 do
  begin
    if not WriteFile(H, P^, ALen, Done, nil) or (Done = 0) then
      Exit(False);
    Inc(P, Done);
    Dec(ALen, Done);
  end;
  Result := True;
end;

/// Service side: the client is Reach.exe from the same folder as the service.
function PipeClientIsReach(APipe: THandle; out ASession: DWORD;
  out AWhy: string): Boolean;
var
  Pid: ULONG;
  Proc: THandle;
  Buf: array[0..MAX_PATH * 4] of Char;
  N: DWORD;
begin
  Result := False;
  ASession := $FFFFFFFF;
  if not LpGetNamedPipeClientProcessId(APipe, Pid) or (Pid = 0) then
  begin
    AWhy := 'no client process id';
    Exit;
  end;
  if not ProcessIdToSessionId(Pid, ASession) then
    ASession := $FFFFFFFF;
  Proc := OpenProcess(LogonQueryLimited, False, Pid);
  if Proc = 0 then
  begin
    AWhy := Format('could not open client process %d', [Pid]);
    Exit;
  end;
  try
    N := Length(Buf);
    if not LpQueryFullProcessImageName(Proc, 0, @Buf[0], N) then
    begin
      AWhy := Format('no path for client process %d', [Pid]);
      Exit;
    end;
    Result := SameText(ExpandFileName(string(Buf)), ExpandFileName(ParamStr(0)));
    if not Result then
      AWhy := Format('client "%s" is not "%s"', [string(Buf), ParamStr(0)]);
  finally
    CloseHandle(Proc);
  end;
end;

procedure TLogonPipeThread.Execute;
var
  SA: TSecurityAttributes;
  SD: Pointer;
  Pipe: THandle;
  Hdr: TLogonPipeHeader;
  Req, Resp: TBytes;
  OK: Boolean;
  Why: string;
  ClientSession: DWORD;
  LastFailLog, LastRejectLog: UInt64;
begin
  SD := nil;
  if not ConvertSddl(LogonPipeSddl, 1, SD, nil) then
  begin
    ServiceLog('Sign-in screen: service pipe security failed');
    Exit;
  end;
  LastFailLog := 0;
  LastRejectLog := 0;
  try
    FillChar(SA, SizeOf(SA), 0);
    SA.nLength := SizeOf(SA);
    SA.lpSecurityDescriptor := SD;
    while not Terminated do
    begin
      Pipe := CreateNamedPipe(LogonPipeName, PIPE_ACCESS_DUPLEX or
        LogonPipeFirstInstance, PIPE_TYPE_BYTE or PIPE_READMODE_BYTE or
        PIPE_WAIT or LogonPipeRejectRemote, 1, 65536, 65536, 1000, @SA);
      if Pipe = INVALID_HANDLE_VALUE then
      begin
        if (LastFailLog = 0) or (GetTickCount64 - LastFailLog >= 60000) then
        begin
          ServiceLog('Sign-in screen: service pipe not created: ' +
            SysErrorMessage(GetLastError));
          LastFailLog := GetTickCount64;
        end;
        Sleep(1000);
        Continue;
      end;
      try
        if (ConnectNamedPipe(Pipe, nil) or (GetLastError = ERROR_PIPE_CONNECTED)) and
           not Terminated then
        begin
          if not PipeClientIsReach(Pipe, ClientSession, Why) then
          begin
            if (LastRejectLog = 0) or (GetTickCount64 - LastRejectLog >= 10000) then
            begin
              ServiceLog('Sign-in screen: service pipe refused a client: ' + Why);
              LastRejectLog := GetTickCount64;
            end;
          end
          else if PipeRead(Pipe, Hdr, SizeOf(Hdr)) and (Hdr.Length <= LogonPipeMax) then
          begin
            SetLength(Req, Hdr.Length);
            if (Hdr.Length = 0) or PipeRead(Pipe, Req[0], Hdr.Length) then
            begin
              Resp := nil;
              OK := False;
              // Only settings, tickets and the ticket check; Ctrl+Alt+Del and
              // the screen stay with the desktop broker of the PC's screen
              if Hdr.Command in [BrokerCmdLogonConfig, BrokerCmdLogonTicket,
                BrokerCmdLogonCheck] then
              begin
                if Hdr.Command = BrokerCmdLogonTicket then
                  ServiceLog(Format('Sign-in screen: restart ticket from Reach ' +
                    'Out in session %d (not on the screen, e.g. Remote Desktop)',
                    [ClientSession]));
                try
                  // Like the broker's "allowed" check: the sender is Reach.exe
                  // of this PC; the relay and consent stay its job
                  OK := BrokerExtra(Hdr.Command, Req, True, Resp);
                except
                  OK := False;
                  Resp := nil;
                end;
              end;
              Hdr.Status := Ord(not OK);
              Hdr.Length := Length(Resp);
              if PipeWrite(Pipe, Hdr, SizeOf(Hdr)) and (Length(Resp) > 0) then
                PipeWrite(Pipe, Resp[0], Length(Resp));
              FlushFileBuffers(Pipe);
            end;
          end;
        end;
      finally
        DisconnectNamedPipe(Pipe);
        CloseHandle(Pipe);
      end;
    end;
  finally
    LocalFree(HLOCAL(SD));
  end;
end;

procedure StartLogonServicePipe;
begin
  if GLogonPipeThread <> nil then
    Exit;
  GLogonPipeThread := TLogonPipeThread.Create(True);
  GLogonPipeThread.FreeOnTerminate := False;
  GLogonPipeThread.Start;
end;

procedure StopLogonServicePipe;
var
  H: THandle;
begin
  if GLogonPipeThread = nil then
    Exit;
  GLogonPipeThread.Terminate;
  LpCancelSynchronousIo(GLogonPipeThread.Handle);
  if WaitForSingleObject(GLogonPipeThread.Handle, 2000) <> WAIT_OBJECT_0 then
  begin
    // Still waiting for a client: be that client for a moment
    H := CreateFile(LogonPipeName, GENERIC_READ or GENERIC_WRITE, 0, nil,
      OPEN_EXISTING, 0, 0);
    if H <> INVALID_HANDLE_VALUE then
      CloseHandle(H);
    WaitForSingleObject(GLogonPipeThread.Handle, 3000);
  end;
  FreeAndNil(GLogonPipeThread);
end;

/// The person's Reach Out, not on the PC's screen: one request to the service.
function ServiceCall(ACommand: Byte; const ARequest: TBytes;
  out AResponse: TBytes): Boolean;
var
  H: THandle;
  Hdr: TLogonPipeHeader;
  Sess: ULONG;
begin
  Result := False;
  AResponse := nil;
  if Length(ARequest) > LogonPipeMax then
    Exit;
  if not WaitNamedPipe(LogonPipeName, 2000) then
    Exit;
  H := CreateFile(LogonPipeName, GENERIC_READ or GENERIC_WRITE, 0, nil,
    OPEN_EXISTING, SECURITY_SQOS_PRESENT or SECURITY_IDENTIFICATION, 0);
  if H = INVALID_HANDLE_VALUE then
    Exit;
  try
    // The settings hold the ID secret: only a service (session 0) gets them
    if not LpGetNamedPipeServerSessionId(H, Sess) or (Sess <> 0) then
      Exit;
    Hdr.Command := ACommand;
    Hdr.Status := 0;
    Hdr.Length := Length(ARequest);
    if not PipeWrite(H, Hdr, SizeOf(Hdr)) then
      Exit;
    if (Hdr.Length > 0) and not PipeWrite(H, ARequest[0], Hdr.Length) then
      Exit;
    if not PipeRead(H, Hdr, SizeOf(Hdr)) or (Hdr.Length > LogonPipeMax) then
      Exit;
    SetLength(AResponse, Hdr.Length);
    if (Hdr.Length > 0) and not PipeRead(H, AResponse[0], Hdr.Length) then
      Exit;
    Result := Hdr.Status = 0;
  finally
    CloseHandle(H);
  end;
end;

/// This Reach Out is not on the PC's screen (Remote Desktop, or another
/// user's session): there is no desktop broker for it.
function NotOnTheScreen: Boolean;
var
  Mine: DWORD;
begin
  Result := ProcessIdToSessionId(GetCurrentProcessId, Mine) and
    (Mine <> WTSGetActiveConsoleSessionId);
end;

function BrokerSend(ACommand: Byte; const AText: string;
  out AResponse: TBytes): Boolean;
var
  Data: TBytes;
begin
  Data := TEncoding.UTF8.GetBytes(AText);
  if NotOnTheScreen and (ACommand in [BrokerCmdLogonConfig,
    BrokerCmdLogonTicket, BrokerCmdLogonCheck]) then
  begin
    try
      Result := ServiceCall(ACommand, Data, AResponse);
    except
      Result := False;
    end;
    Exit;
  end;
  try
    Result := BrokerCall(ACommand, Data, AResponse);
  except
    Result := False;
  end;
end;

/// The person's Reach Out: a line in %APPDATA%\Reach\Reach.log.
procedure UserLog(const S: string);
var
  F: TextFile;
  Path: string;
begin
  try
    Path := IncludeTrailingPathDelimiter(GetEnvironmentVariable('APPDATA')) +
      'Reach\Reach.log';
    AssignFile(F, Path);
    if FileExists(Path) then
      Append(F)
    else
      Rewrite(F);
    try
      WriteLn(F, FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + '  [logon] ' + S);
    finally
      CloseFile(F);
    end;
  except
    // diagnostics must never get in the way
  end;
end;

function ConfigText(AClient: TReachClient): string;
var
  ID: string;
begin
  Result := '';
  ID := AClient.PinnedID;
  if ID = '' then
    ID := AClient.MyID;
  if not AClient.IDPinned or (AClient.PinSecret = '') or
     (AClient.RelayKeyHex = '') or (ID = '') then
    Exit;
  Result := 'host=' + AClient.RelayHost + sLineBreak +
    'port=' + IntToStr(AClient.RelayPort) + sLineBreak +
    'key=' + AClient.RelayKeyHex + sLineBreak +
    'tcp=' + GRelayTcpPorts + sLineBreak +
    'id=' + ID + sLineBreak +
    'secret=' + AClient.PinSecret + sLineBreak +
    'license=' + AClient.LicenseKey + sLineBreak +
    'unattended=' + IntToStr(Ord(AClient.Unattended)) + sLineBreak +
    'user=' + GetEnvironmentVariable('USERNAME');
end;

procedure PublishConfig(AClient: TReachClient; AForce: Boolean);
var
  Text: string;
  Resp: TBytes;
begin
  Text := ConfigText(AClient);
  if Text <> '' then
  begin
    if not AForce and (Text = GLastPublished) and
       (GetTickCount64 < GNextRepublish) then
      Exit;
    if BrokerSend(BrokerCmdLogonConfig, Text, Resp) then
    begin
      if AForce or (Text <> GLastPublished) then
        UserLog('sign-in screen settings handed to the support service');
      GLastPublished := Text;
      GPublishedBy := AClient;
      GNextRepublish := GetTickCount64 + RepublishMs;
      GPublishFailLogged := False;
    end
    else if AForce or not GPublishFailLogged then
    begin
      UserLog('sign-in screen settings NOT taken by the support service ' +
        '(no service, or it refused them; see ReachService.log)');
      GPublishFailLogged := True;
    end;
  end
  else if AForce then
    UserLog(Format('sign-in screen settings not sent: kept ID %s, secret %s, ' +
      'server key %s', [BoolToStr(AClient.IDPinned, True),
      BoolToStr(AClient.PinSecret <> '', True),
      BoolToStr(AClient.RelayKeyHex <> '', True)]))
  else if (GPublishedBy = AClient) and (GLastPublished <> '') then
  begin
    // This client no longer keeps its ID: the sign-in screen copy must not
    // claim it any more
    if BrokerSend(BrokerCmdLogonConfig, '', Resp) then
    begin
      GLastPublished := '';
      GPublishedBy := nil;
    end;
  end;
end;

procedure HelloHook(AClient: TReachClient);
begin
  PublishConfig(AClient, False);
end;

procedure PrepareLogonNow(AClient: TReachClient);
begin
  PublishConfig(AClient, True);
end;

function BrokerSaveTicket(const ATicketHex: string): Boolean;
var
  Resp: TBytes;
begin
  Result := BrokerSend(BrokerCmdLogonTicket, 'ticket=' + ATicketHex, Resp);
end;

function BrokerCheckTicket(const ATicketHex: string; AConsume: Boolean): Boolean;
var
  Resp: TBytes;
begin
  Result := BrokerSend(BrokerCmdLogonCheck, 'ticket=' + ATicketHex + sLineBreak +
    'consume=' + IntToStr(Ord(AConsume)), Resp) and (Length(Resp) = 1) and
    (Resp[0] = 1);
end;

function BrokerSas: Boolean;
var
  Resp: TBytes;
begin
  Result := BrokerSend(BrokerCmdSas, '', Resp);
end;

{ The sign-in screen copy itself (SYSTEM): direct access to the settings }

function DirectCheckTicket(const ATicketHex: string; AConsume: Boolean): Boolean;
begin
  // Not used up here: the helper may need to reconnect until someone signs in
  Result := CheckTicketHex(ATicketHex, False);
end;

function DirectSaveTicket(const ATicketHex: string): Boolean;
begin
  Result := SaveTicketHex(ATicketHex);
end;

function DirectSas: Boolean;
begin
  Result := SignalSas;
end;

function RestartTicketPending: Boolean;
var
  Cfg: TLogonConfig;
begin
  Result := LoadConfig(Cfg) and Cfg.Complete and Cfg.TicketValid;
end;

function LogonClientWanted: Boolean;
var
  Why: string;
begin
  Result := LogonClientWhy(Why);
end;

function LogonClientWhy(out AWhy: string): Boolean;
var
  Cfg: TLogonConfig;
begin
  Result := False;
  if not LoadConfig(Cfg) then
    AWhy := 'no settings from Reach Out yet (' + LogonKey + ' missing)'
  else if not Cfg.Complete then
    AWhy := 'the settings from Reach Out are incomplete'
  else if Cfg.TicketValid then
  begin
    AWhy := 'restart ticket';
    Result := True;
  end
  else if Cfg.Unattended and ServiceModeIsOn then
  begin
    AWhy := 'unattended';
    Result := True;
  end
  else if Cfg.TicketHash = '' then
    AWhy := 'no restart ticket, and unattended or service mode is off'
  else
    AWhy := 'the restart ticket has expired, and unattended or service mode is off';
end;

{ A small note on the sign-in screen while a helper is connected }

var
  GNoticeText: string;

function NoticeWndProc(Wnd: HWND; Msg: UINT; WParam: WPARAM;
  LParam: LPARAM): LRESULT; stdcall;
var
  PS: TPaintStruct;
  DC: HDC;
  R: TRect;
  Font, OldFont: HFONT;
begin
  case Msg of
    WM_PAINT:
      begin
        DC := BeginPaint(Wnd, PS);
        try
          GetClientRect(Wnd, R);
          FillRect(DC, R, GetSysColorBrush(COLOR_HIGHLIGHT));
          SetBkMode(DC, TRANSPARENT);
          SetTextColor(DC, GetSysColor(COLOR_HIGHLIGHTTEXT));
          Font := CreateFont(-18, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, DEFAULT_CHARSET,
            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
            DEFAULT_PITCH, 'Segoe UI');
          OldFont := SelectObject(DC, Font);
          DrawText(DC, PChar(GNoticeText), -1, R, DT_CENTER or DT_VCENTER or
            DT_SINGLELINE or DT_END_ELLIPSIS);
          SelectObject(DC, OldFont);
          DeleteObject(Font);
        finally
          EndPaint(Wnd, PS);
        end;
        Result := 0;
      end;
    WM_MOUSEACTIVATE:
      Result := MA_NOACTIVATE;
  else
    Result := DefWindowProc(Wnd, Msg, WParam, LParam);
  end;
end;

type
  /// Shows GNoticeText at the top of the Winlogon desktop until terminated.
  TLogonNotice = class(TThread)
  protected
    procedure Execute; override;
  end;

procedure TLogonNotice.Execute;
const
  NoticeClass = 'ReachOutLogonNotice';
  W = 520;
  H = 40;
var
  Desk: HDESK;
  WC: TWndClass;
  Wnd: HWND;
  Msg: TMsg;
  NextTop: UInt64;
begin
  Desk := OpenDesktop('Winlogon', 0, False, GENERIC_ALL);
  if Desk = 0 then
  begin
    ServiceLog('Sign-in screen: no note (Winlogon desktop: ' +
      SysErrorMessage(GetLastError) + ')');
    Exit;
  end;
  try
    if not SetThreadDesktop(Desk) then
      Exit;
    FillChar(WC, SizeOf(WC), 0);
    WC.lpfnWndProc := @NoticeWndProc;
    WC.hInstance := HInstance;
    WC.lpszClassName := NoticeClass;
    WC.hCursor := LoadCursor(0, IDC_ARROW);
    Winapi.Windows.RegisterClass(WC);
    Wnd := CreateWindowEx(WS_EX_TOPMOST or WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE,
      NoticeClass, 'Reach Out', WS_POPUP or WS_BORDER,
      (GetSystemMetrics(SM_CXSCREEN) - W) div 2, 0, W, H, 0, 0, HInstance, nil);
    if Wnd = 0 then
      Exit;
    ShowWindow(Wnd, SW_SHOWNOACTIVATE);
    NextTop := 0;
    while not Terminated do
    begin
      while PeekMessage(Msg, 0, 0, 0, PM_REMOVE) do
      begin
        TranslateMessage(Msg);
        DispatchMessage(Msg);
      end;
      // Stay above the sign-in screen, which may come to the front later
      if GetTickCount64 >= NextTop then
      begin
        SetWindowPos(Wnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or
          SWP_NOACTIVATE or SWP_SHOWWINDOW);
        NextTop := GetTickCount64 + 2000;
      end;
      Sleep(150);
    end;
    DestroyWindow(Wnd);
  finally
    CloseDesktop(Desk);
  end;
end;

{ The sign-in screen client }

type
  TLogonHost = class
  private
    FCfg: TLogonConfig;
    FClient: TReachClient;
    FSession: TReachSession;
    FTimer: TTimer;
    FSessionId: DWORD;
    FQuitEvent: THandle;
    FUnattended: Boolean;
    FPinnedOnce: Boolean;
    FLeaving: Boolean;
    FLeaveAt: UInt64;
    FDone: Boolean;
    FNotice: TLogonNotice;
    procedure Tick(Sender: TObject);
    procedure ClientID(Sender: TObject);
    procedure ClientPin(Sender: TObject; AOK: Boolean; const AText: string);
    procedure ClientConnected(Sender: TObject);
    procedure ClientDisconnected(Sender: TObject);
    procedure ClientFailed(Sender: TObject; const AText: string);
    procedure ClientLog(Sender: TObject; const AText: string);
    procedure SessionAllowed(Sender: TObject);
    procedure ShowNotice(AOn: Boolean);
    procedure Leave(const AWhy: string);
    function StillWanted: Boolean;
  public
    constructor Create(const ACfg: TLogonConfig);
    destructor Destroy; override;
    property Done: Boolean read FDone;
  end;

constructor TLogonHost.Create(const ACfg: TLogonConfig);
begin
  inherited Create;
  FCfg := ACfg;
  if not ProcessIdToSessionId(GetCurrentProcessId, FSessionId) then
    FSessionId := $FFFFFFFF;
  FQuitEvent := OpenEvent(SYNCHRONIZE, False, LogonQuitEventName);
  FUnattended := FCfg.Unattended and ServiceModeIsOn;
  if FCfg.TcpPorts <> '' then
    GRelayTcpPorts := FCfg.TcpPorts;
  FClient := TReachClient.Create(FCfg.Host, FCfg.Port, FCfg.RelayKey);
  FClient.OnID := ClientID;
  FClient.OnPin := ClientPin;
  FClient.OnConnected := ClientConnected;
  FClient.OnDisconnected := ClientDisconnected;
  FClient.OnFailed := ClientFailed;
  FClient.OnLog := ClientLog;
  // Unattended tells the relay, which allows it only with a Pro license; with
  // only a restart ticket this copy checks the ticket itself (ReachSession)
  FClient.Unattended := FUnattended;
  if (FCfg.License <> '') and not SameText(FCfg.License, ReachFreeLicenseKey) then
    FClient.SetLicense(FCfg.License);
  FClient.Start;
  FClient.PinID(FCfg.ID, FCfg.Secret);
  FTimer := TTimer.Create(nil);
  FTimer.Interval := 1000;
  FTimer.OnTimer := Tick;
  FTimer.Enabled := True;
  ServiceLog(Format('Sign-in screen: Reach Out started in session %d for ID %s ' +
    '(%s)', [FSessionId, FormatReachID(FCfg.ID),
    IfThen(FUnattended, 'unattended', 'restart ticket only')]));
end;

destructor TLogonHost.Destroy;
begin
  FTimer.Free;
  ShowNotice(False);
  FreeAndNil(FSession);
  FClient.Free;  // says BYE to the relay
  if FQuitEvent <> 0 then
    CloseHandle(FQuitEvent);
  ServiceLog('Sign-in screen: Reach Out stopped');
  inherited;
end;

function TLogonHost.StillWanted: Boolean;
var
  Cfg: TLogonConfig;
begin
  Result := LoadConfig(Cfg) and Cfg.Complete and (Cfg.ID = FCfg.ID) and
    (Cfg.TicketValid or (Cfg.Unattended and ServiceModeIsOn));
end;

procedure TLogonHost.Leave(const AWhy: string);
begin
  if FLeaving then
    Exit;
  FLeaving := True;
  FLeaveAt := GetTickCount64 + HandoverWaitMs;
  ServiceLog('Sign-in screen: leaving, ' + AWhy);
  if FSession <> nil then
    FSession.SendLogonHandover  // the helper reconnects to the person's copy
  else
    FDone := True;
end;

procedure TLogonHost.Tick(Sender: TObject);
begin
  if FLeaving then
  begin
    // Leave once the helper has the hand-over message (or after a moment)
    if (FSession = nil) or (FSession.Backlog = 0) or
       (GetTickCount64 >= FLeaveAt) then
      FDone := True;
    Exit;
  end;
  if (FQuitEvent <> 0) and (WaitForSingleObject(FQuitEvent, 0) = WAIT_OBJECT_0) then
    Leave('the support service asked')
  else if SessionHasUser(FSessionId) then
    Leave('someone signed in')
  else if WTSGetActiveConsoleSessionId <> FSessionId then
    Leave('another session is on the screen now')
  else if (FSession = nil) and not StillWanted then
    Leave('the restart ticket expired or the settings changed');
end;

procedure TLogonHost.ClientID(Sender: TObject);
begin
  // The person's own Reach Out took the kept ID (it signs in with the same
  // secret): stop claiming it at once, or the two would take it from each
  // other, and leave
  if FPinnedOnce and (FClient.MyID <> FCfg.ID) then
  begin
    FClient.ForgetPin;
    Leave('the ID is in use by the signed-in Reach Out');
  end;
end;

procedure TLogonHost.ClientPin(Sender: TObject; AOK: Boolean; const AText: string);
begin
  if AOK then
    FPinnedOnce := True
  else
  begin
    ServiceLog('Sign-in screen: the server did not give the kept ID (' + AText + ')');
    Leave('no kept ID');
  end;
end;

procedure TLogonHost.ClientConnected(Sender: TObject);
begin
  FreeAndNil(FSession);
  if FLeaving then
  begin
    FClient.Disconnect;
    Exit;
  end;
  ServiceLog('Sign-in screen: ' + FormatReachID(FClient.PartnerID) +
    ' connects, check number ' + FClient.CheckNumber);
  FSession := TReachSession.Create(FClient, False, FUnattended);
  FSession.OnAllowed := SessionAllowed;
end;

procedure TLogonHost.ClientDisconnected(Sender: TObject);
begin
  FreeAndNil(FSession);
  ShowNotice(False);
  ServiceLog('Sign-in screen: session ended');
  if FLeaving then
    FDone := True;
end;

procedure TLogonHost.ClientFailed(Sender: TObject; const AText: string);
begin
  ServiceLog('Sign-in screen: ' + AText);
end;

procedure TLogonHost.ClientLog(Sender: TObject; const AText: string);
begin
  ServiceLog('Sign-in screen: ' + AText);
end;

procedure TLogonHost.SessionAllowed(Sender: TObject);
var
  Who: string;
begin
  Who := '';
  if FSession <> nil then
    Who := FSession.HelperName;
  if Who = '' then
    Who := FClient.PartnerName;
  if Who = '' then
    Who := 'Your helper';
  ServiceLog('Sign-in screen: ' + Who + ' is connected');
  GNoticeText := 'Reach Out: ' + Who + ' is connected to this PC';
  ShowNotice(True);
end;

procedure TLogonHost.ShowNotice(AOn: Boolean);
begin
  if AOn and (FNotice = nil) then
  begin
    FNotice := TLogonNotice.Create(True);
    FNotice.FreeOnTerminate := False;
    FNotice.Start;
  end
  else if not AOn and (FNotice <> nil) then
  begin
    FNotice.Terminate;
    FNotice.WaitFor;
    FreeAndNil(FNotice);
  end;
end;

procedure RunLogonClient;
var
  Cfg: TLogonConfig;
  Host: TLogonHost;
begin
  // Only the support service starts this, as SYSTEM, at the sign-in screen
  if not IsLocalSystemProcess then
    Exit;
  if not LoadConfig(Cfg) or not Cfg.Complete then
  begin
    ServiceLog('Sign-in screen: no complete settings; not started');
    Exit;
  end;
  if not (Cfg.TicketValid or (Cfg.Unattended and ServiceModeIsOn)) then
  begin
    ServiceLog('Sign-in screen: no valid restart ticket and not unattended; not started');
    Exit;
  end;
  Application.Initialize;
  Application.ShowMainForm := False;
  Host := TLogonHost.Create(Cfg);
  try
    while not Host.Done and not Application.Terminated do
      Application.HandleMessage;
  finally
    Host.Free;
  end;
end;

{ Service helpers }

procedure AllowSoftwareSas;
const
  PolicyKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';
  PolicyValue = 'SoftwareSASGeneration';
var
  Reg: TRegistry;
begin
  Reg := TRegistry.Create(KEY_READ or KEY_WRITE or KEY_WOW64_64KEY);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    try
      // 1 = services may send Ctrl+Alt+Del. A value that is already there
      // (an administrator's or a group policy's choice) is left alone.
      if Reg.OpenKey(PolicyKey, False) and not Reg.ValueExists(PolicyValue) then
      begin
        Reg.WriteInteger(PolicyValue, 1);
        ServiceLog('Ctrl+Alt+Del from the helper allowed (SoftwareSASGeneration=1)');
      end;
    except
      on E: Exception do
        ServiceLog('Could not allow Ctrl+Alt+Del from the helper: ' + E.Message);
    end;
  finally
    Reg.Free;
  end;
end;

type
  TSendSAS = procedure(AsUser: BOOL); stdcall;

function SendSasNow: Boolean;
var
  Lib: HMODULE;
  Proc: TSendSAS;
begin
  Result := False;
  Lib := LoadLibrary('sas.dll');
  if Lib = 0 then
  begin
    ServiceLog('Ctrl+Alt+Del: sas.dll not found');
    Exit;
  end;
  try
    @Proc := GetProcAddress(Lib, 'SendSAS');
    if Assigned(Proc) then
    begin
      Proc(False);  // False: as a service
      Result := True;
      ServiceLog('Ctrl+Alt+Del sent for the helper');
    end;
  finally
    FreeLibrary(Lib);
  end;
end;

initialization
  // The SYSTEM desktop broker writes settings and tickets
  GBrokerExtra := BrokerExtra;
  if FindCmdLineSwitch('logon', True) then
  begin
    // This copy runs at the sign-in screen as SYSTEM
    GLogonMode := True;
    GCheckRestartTicket := DirectCheckTicket;
    GSaveRestartTicket := DirectSaveTicket;
    GSendSas := DirectSas;
  end
  else if not FindCmdLineSwitch('agent', True) and
    not FindCmdLineSwitch('service', True) then
  begin
    // The person's own Reach Out
    GHelloHook := HelloHook;
    GPrepareLogon := PrepareLogonNow;
    GCheckRestartTicket := BrokerCheckTicket;
    GSaveRestartTicket := BrokerSaveTicket;
    GSendSas := BrokerSas;
  end;

end.
