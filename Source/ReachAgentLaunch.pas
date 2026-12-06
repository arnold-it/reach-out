unit ReachAgentLaunch;

{ Helpers used by the Reach helped-PC service (ReachServiceHost) to launch the
  Reach agent into the interactive desktop of the console session.

  The LocalSystem service launches the desktop broker into the active console
  session on winsta0\default. A dedicated broker thread can then attach to the
  current input desktop (including winsta0\Winlogon) for the limited local
  capture/input requests Reach makes after its own consent dialog. The service
  is installed by the admin installer, appears in services.msc, and logs every
  launch. This unit only starts the broker; it carries no relay traffic.

  No screen or input data passes through here; it only starts processes. }

interface

uses
  Winapi.Windows, System.SysUtils, System.IOUtils;

/// The session currently shown on the physical console (the monitor and
/// keyboard). $FFFFFFFF when there is none (e.g. during a switch).
function ActiveConsoleSession: DWORD;

/// Launches "<this exe> /agent <AExtraArgs>" as SYSTEM in ASessionId, on the
/// interactive window station and the default desktop. Returns the process
/// handle in AProcess (caller closes it). False on failure (reason logged).
function LaunchAgentInSession(ASessionId: DWORD; const AExtraArgs: string;
  out AProcess: THandle): Boolean;

/// Launches "<this exe> <AArgs>" as SYSTEM in ASessionId on winsta0\default,
/// like LaunchAgentInSession (which uses it with /agent). Used for the sign-in
/// screen client (/logon, ReachLogon).
function LaunchSystemInSession(ASessionId: DWORD; const AArgs: string;
  out AProcess: THandle): Boolean;

/// True when this process runs as Local System.
function IsLocalSystemProcess: Boolean;

/// Service mode: starts "<this exe> /tray /servicemode" as the user signed in
/// to ASessionId (their own token and environment, not SYSTEM), so Reach Out
/// runs for them in the background. False when nobody is signed in there or
/// the start failed (reason logged).
function LaunchUserReachInSession(ASessionId: DWORD): Boolean;

/// The shared data folder for the helped PC (C:\ProgramData\Reach), created if
/// missing. Readable by Administrators and SYSTEM.
function ReachDataDir: string;

/// Appends a timestamped line to C:\ProgramData\Reach\ReachService.log.
procedure ServiceLog(const AText: string);

implementation

const
  // SetTokenInformation(TokenSessionId) and CreateProcessAsUser need these
  // privileges; the LocalSystem service account holds them.
  SE_TCB = 'SeTcbPrivilege';
  SE_ASSIGNPRIMARYTOKEN = 'SeAssignPrimaryTokenPrivilege';
  SE_INCREASE_QUOTA = 'SeIncreaseQuotaPrivilege';

var
  GLogLock: TRTLCriticalSection;
  GLogReady: Boolean;

function ReachDataDir: string;
begin
  Result := TPath.Combine(GetEnvironmentVariable('ProgramData'), 'Reach');
  if not TDirectory.Exists(Result) then
    try
      TDirectory.CreateDirectory(Result);
    except
      // leave it; the caller's write will fail and be ignored
    end;
end;

procedure ServiceLog(const AText: string);
var
  Line: string;
begin
  if not GLogReady then
  begin
    InitializeCriticalSection(GLogLock);
    GLogReady := True;
  end;
  Line := FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + '  ' + AText + sLineBreak;
  EnterCriticalSection(GLogLock);
  try
    try
      TFile.AppendAllText(TPath.Combine(ReachDataDir, 'ReachService.log'), Line,
        TEncoding.UTF8);
    except
      // logging must never crash the service
    end;
  finally
    LeaveCriticalSection(GLogLock);
  end;
end;

function ActiveConsoleSession: DWORD;
begin
  Result := WTSGetActiveConsoleSessionId;
end;

procedure EnablePrivilege(AToken: THandle; const AName: string);
var
  Tp: TTokenPrivileges;
  Luid: Int64;   // LookupPrivilegeValue takes its LUID as Int64 here
  Ret: DWORD;
begin
  if not LookupPrivilegeValue(nil, PChar(AName), Luid) then
    Exit;
  Tp.PrivilegeCount := 1;
  // LUID and Int64 are both 8 bytes; copy the bytes to avoid a type mismatch.
  Move(Luid, Tp.Privileges[0].Luid, SizeOf(Tp.Privileges[0].Luid));
  Tp.Privileges[0].Attributes := SE_PRIVILEGE_ENABLED;
  Ret := 0;
  AdjustTokenPrivileges(AToken, False, Tp, 0, nil, Ret);
end;

function LaunchAgentInSession(ASessionId: DWORD; const AExtraArgs: string;
  out AProcess: THandle): Boolean;
var
  Args: string;
begin
  Args := '/agent';
  if AExtraArgs <> '' then
    Args := Args + ' ' + AExtraArgs;
  Result := LaunchSystemInSession(ASessionId, Args, AProcess);
end;

function IsWellKnownSidApi(pSid: Pointer; WellKnownSidType: Integer): BOOL;
  stdcall; external 'advapi32.dll' name 'IsWellKnownSid';

function IsLocalSystemProcess: Boolean;
const
  WinLocalSystemSid = 22;
var
  Token: THandle;
  Buf: array[0..255] of Byte;
  Len: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then
    Exit;
  try
    Len := 0;
    if GetTokenInformation(Token, TokenUser, @Buf[0], SizeOf(Buf), Len) then
      Result := IsWellKnownSidApi(PSIDAndAttributes(@Buf[0])^.Sid, WinLocalSystemSid);
  finally
    CloseHandle(Token);
  end;
end;

function LaunchSystemInSession(ASessionId: DWORD; const AArgs: string;
  out AProcess: THandle): Boolean;
var
  ProcToken, DupToken: THandle;
  Si: TStartupInfo;
  Pi: TProcessInformation;
  CmdLine: string;
  SessId: DWORD;
begin
  Result := False;
  AProcess := 0;

  // Start from this (SYSTEM) process's token, duplicate it as a primary token
  // we can hand to CreateProcessAsUser, and point it at the target session.
  if not OpenProcessToken(GetCurrentProcess,
    TOKEN_DUPLICATE or TOKEN_QUERY or TOKEN_ADJUST_PRIVILEGES, ProcToken) then
  begin
    ServiceLog('OpenProcessToken failed: ' + SysErrorMessage(GetLastError));
    Exit;
  end;
  try
    EnablePrivilege(ProcToken, SE_TCB);
    EnablePrivilege(ProcToken, SE_ASSIGNPRIMARYTOKEN);
    EnablePrivilege(ProcToken, SE_INCREASE_QUOTA);

    if not DuplicateTokenEx(ProcToken, TOKEN_ALL_ACCESS, nil,
      SecurityImpersonation, TokenPrimary, DupToken) then
    begin
      ServiceLog('DuplicateTokenEx failed: ' + SysErrorMessage(GetLastError));
      Exit;
    end;
    try
      SessId := ASessionId;
      if not SetTokenInformation(DupToken, TokenSessionId, @SessId,
        SizeOf(SessId)) then
      begin
        ServiceLog('SetTokenInformation(session ' + IntToStr(ASessionId) +
          ') failed: ' + SysErrorMessage(GetLastError));
        Exit;
      end;

      FillChar(Si, SizeOf(Si), 0);
      Si.cb := SizeOf(Si);
      // The interactive desktop of the session. The agent itself switches to
      // the current input desktop (default or Winlogon) frame by frame.
      Si.lpDesktop := PChar('winsta0\default');
      Si.dwFlags := STARTF_USESHOWWINDOW;
      Si.wShowWindow := SW_SHOW;

      CmdLine := '"' + ParamStr(0) + '" ' + AArgs;
      UniqueString(CmdLine);

      FillChar(Pi, SizeOf(Pi), 0);
      if not CreateProcessAsUser(DupToken, nil, PChar(CmdLine), nil, nil, False,
        NORMAL_PRIORITY_CLASS or CREATE_NEW_CONSOLE, nil, nil, Si, Pi) then
      begin
        ServiceLog('CreateProcessAsUser (session ' + IntToStr(ASessionId) +
          ') failed: ' + SysErrorMessage(GetLastError));
        Exit;
      end;
      CloseHandle(Pi.hThread);
      AProcess := Pi.hProcess;
      Result := True;
      ServiceLog(Format('Launched %s (pid %d) in session %d',
        [AArgs, Pi.dwProcessId, ASessionId]));
    finally
      CloseHandle(DupToken);
    end;
  finally
    CloseHandle(ProcToken);
  end;
end;

function WTSQueryUserToken(SessionId: ULONG; var phToken: THandle): BOOL; stdcall;
  external 'wtsapi32.dll';
function CreateEnvironmentBlock(var lpEnvironment: Pointer; hToken: THandle;
  bInherit: BOOL): BOOL; stdcall; external 'userenv.dll';
function DestroyEnvironmentBlock(lpEnvironment: Pointer): BOOL; stdcall;
  external 'userenv.dll';

function LaunchUserReachInSession(ASessionId: DWORD): Boolean;
var
  UserToken: THandle;
  Env: Pointer;
  Si: TStartupInfo;
  Pi: TProcessInformation;
  CmdLine: string;
begin
  Result := False;
  // The token of the user signed in to that session (only SYSTEM may ask);
  // fails when nobody is signed in (the sign-in screen)
  UserToken := 0;
  if not WTSQueryUserToken(ASessionId, UserToken) then
    Exit;
  try
    Env := nil;
    if not CreateEnvironmentBlock(Env, UserToken, False) then
      Env := nil;
    try
      FillChar(Si, SizeOf(Si), 0);
      Si.cb := SizeOf(Si);
      Si.lpDesktop := PChar('winsta0\default');
      CmdLine := '"' + ParamStr(0) + '" /tray /servicemode';
      UniqueString(CmdLine);
      FillChar(Pi, SizeOf(Pi), 0);
      if not CreateProcessAsUser(UserToken, nil, PChar(CmdLine), nil, nil, False,
        NORMAL_PRIORITY_CLASS or CREATE_UNICODE_ENVIRONMENT, Env,
        PChar(ExtractFilePath(ParamStr(0))), Si, Pi) then
      begin
        ServiceLog('Starting Reach Out for the user in session ' +
          IntToStr(ASessionId) + ' failed: ' + SysErrorMessage(GetLastError));
        Exit;
      end;
      CloseHandle(Pi.hThread);
      CloseHandle(Pi.hProcess);
      Result := True;
      ServiceLog(Format('Service mode: started Reach Out (pid %d) for the user in ' +
        'session %d', [Pi.dwProcessId, ASessionId]));
    finally
      if Env <> nil then
        DestroyEnvironmentBlock(Env);
    end;
  finally
    CloseHandle(UserToken);
  end;
end;

initialization

finalization
  if GLogReady then
    DeleteCriticalSection(GLogLock);

end.
