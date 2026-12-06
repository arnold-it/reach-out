unit ReachServiceUpdate;

{ Updates for a Reach Out installed with the support service (ReachAdminSetup:
  Program Files, Reach Support Agent as LocalSystem).

  The Reach Out window (ReachUpdate) finds and checks a new build by itself,
  but it runs as the signed-in person and cannot write Program Files. Then it
  only signals the event Global\ReachUpdateRequest. The service, which can
  write there, fetches the signed update file itself, downloads the Reach.exe
  it names straight into the program folder and checks its size and SHA-256,
  exactly as the window does. Nothing the person hands over is ever used: the
  signal only says "look now". The new Reach.exe takes the place of the
  running one (renamed to Reach.old.exe, like the window does), a customer's
  built-in server and company name are put back in (ReachEmbed), and the window
  sees the new build on disk and restarts itself.

  The service then restarts itself on the new build: it starts
  "Reach.exe /restartservice /waitpid:<pid>" and stops; that helper waits for
  it to end and starts the service again. The service also does this when it
  finds a newer Reach.exe on disk put there another way (an elevated Reach Out
  or a new setup), so the service never keeps running old code.

  Settings: [Update] Url= and Enabled= in Reach.ini next to Reach.exe (only
  administrators can change that file). Logged in ReachService.log. }

interface

/// Called once when the service starts: creates the signal and removes
/// Reach.old*.exe left by an earlier update.
procedure ServiceUpdateStart;

/// Called from the service loop (every few seconds). True when a newer
/// Reach.exe is in place and the restart helper is running: the service must
/// stop now.
function ServiceUpdateRestartNow: Boolean;

/// The Reach Out window: asks the service to install the new build. False
/// when there is no service to ask.
function RequestServiceUpdate: Boolean;

/// True when the command line is /restartservice: waits (Reach.dpr has done
/// /waitpid already), starts the service again and returns True so the .dpr
/// quits.
function HandleServiceRestart: Boolean;

implementation

uses
  Winapi.Windows, Winapi.WinSvc, System.SysUtils, System.Classes, System.IOUtils,
  System.IniFiles, System.Hash, System.Net.HttpClient, System.SyncObjs,
  ReachAgentLaunch, ReachUpdate, ReachUpdateFile, ReachEmbed;

const
  RequestEventName = 'Global\ReachUpdateRequest';
  ServiceName = 'ReachService';
  // SYSTEM and Administrators everything; signed-in users may only signal it
  // (EVENT_MODIFY_STATE or SYNCHRONIZE)
  RequestEventSddl = 'D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x100002;;;AU)';
  SDDL_REVISION_1 = 1;
  MinRequestGapMs = 10 * 60 * 1000;   // at most one attempt per 10 minutes
  DiskCheckEveryMs = 60 * 1000;       // a newer Reach.exe on disk?
  MaxExeSize = 64 * 1024 * 1024;

  StateIdle = 0;
  StateBusy = 1;
  StateInstalled = 2;

function ConvertStringSecurityDescriptorToSecurityDescriptorW(
  StringSecurityDescriptor: LPCWSTR; StringSDRevision: DWORD;
  var SecurityDescriptor: PSECURITY_DESCRIPTOR;
  SecurityDescriptorSize: PULONG): BOOL; stdcall;
  external advapi32 name 'ConvertStringSecurityDescriptorToSecurityDescriptorW';

var
  GRequest: THandle;
  GRunningBuild: Integer;    // the build this service process started with
  GState: Integer;           // StateIdle / StateBusy / StateInstalled
  GLastAttempt: UInt64;
  GNextDiskCheck: UInt64;
  GHaveAttempt: Boolean;

function ExeDir: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ReachExePath));
end;

procedure ReadSettings(out AUrl: string; out AEnabled: Boolean);
var
  Ini: TIniFile;
begin
  AUrl := EffectiveUpdateUrl('');  // built in (Corporate: its own relay) or the vendor's
  AEnabled := True;
  if not FileExists(ExeDir + 'Reach.ini') then
    Exit;
  Ini := TIniFile.Create(ExeDir + 'Reach.ini');
  try
    AUrl := EffectiveUpdateUrl(Ini.ReadString('Update', 'Url', ''));
    AEnabled := Ini.ReadBool('Update', 'Enabled', True);
  finally
    Ini.Free;
  end;
end;

procedure ServiceUpdateStart;
var
  Sd: PSECURITY_DESCRIPTOR;
  Sa: TSecurityAttributes;
begin
  GRunningBuild := OwnBuildNumber;
  GNextDiskCheck := TThread.GetTickCount64 + DiskCheckEveryMs;
  RemoveOldExe;
  Sd := nil;
  if not ConvertStringSecurityDescriptorToSecurityDescriptorW(PChar(RequestEventSddl),
    SDDL_REVISION_1, Sd, nil) then
  begin
    ServiceLog('Update: no security descriptor for the update signal: ' +
      SysErrorMessage(GetLastError));
    Exit;
  end;
  try
    Sa.nLength := SizeOf(Sa);
    Sa.lpSecurityDescriptor := Sd;
    Sa.bInheritHandle := False;
    GRequest := CreateEvent(@Sa, False, False, RequestEventName);  // auto-reset
    if GRequest = 0 then
      ServiceLog('Update: could not create the update signal: ' +
        SysErrorMessage(GetLastError));
  finally
    LocalFree(HLOCAL(Sd));
  end;
end;

/// Starts "Reach.exe /restartservice /waitpid:<this pid>" without a window.
function StartRestartHelper: Boolean;
var
  Si: TStartupInfo;
  Pi: TProcessInformation;
  CmdLine: string;
begin
  CmdLine := Format('"%s" /restartservice /waitpid:%d', [ReachExePath,
    GetCurrentProcessId]);
  UniqueString(CmdLine);
  FillChar(Si, SizeOf(Si), 0);
  Si.cb := SizeOf(Si);
  FillChar(Pi, SizeOf(Pi), 0);
  Result := CreateProcess(nil, PChar(CmdLine), nil, nil, False, DETACHED_PROCESS,
    nil, PChar(ExeDir), Si, Pi);
  if Result then
  begin
    CloseHandle(Pi.hThread);
    CloseHandle(Pi.hProcess);
  end
  else
    ServiceLog('Update: the restart helper did not start: ' +
      SysErrorMessage(GetLastError));
end;

/// The background work: fetch, check, put in place. Runs in its own thread.
procedure InstallLatest;
var
  Url, Text, Why, Exe, Dl, NewExe, OldExe, Config, Sha: string;
  Enabled: Boolean;
  Http: THTTPClient;
  Resp: IHTTPResponse;
  Info: TUpdateInfo;
  Stream: TFileStream;
  Own: Integer;
begin
  ReadSettings(Url, Enabled);
  if not Enabled then
  begin
    ServiceLog('Update: asked, but [Update] Enabled=0 in ' + ExeDir + 'Reach.ini');
    Exit;
  end;
  if not UpdateUrlAllowed(Url) then
  begin
    ServiceLog('Update: asked, but the update address is not http:// or https://');
    Exit;
  end;
  Exe := ReachExePath;
  Own := OwnBuildNumber;  // what is on disk now
  Dl := ExeDir + 'Reach.dl.exe';
  NewExe := ExeDir + 'Reach.new.exe';
  Http := THTTPClient.Create;
  try
    Http.ConnectionTimeout := 15000;
    Http.ResponseTimeout := 60000;
    Http.UserAgent := 'ReachOutService/' + IntToStr(Own);
    Resp := Http.Get(Url + '?b=' + IntToStr(Own));
    if Resp.StatusCode <> 200 then
      raise Exception.CreateFmt('no update file (%d)', [Resp.StatusCode]);
    Text := Resp.ContentAsString(TEncoding.UTF8);
    // Signed by the vendor's relay, or nothing happens
    if not ParseUpdateFile(Text, Info, Why) then
      raise Exception.Create('update file refused: ' + Why);
    if Info.Build <= Own then
    begin
      ServiceLog(Format('Update: asked, but build %d is already in place', [Own]));
      Exit;
    end;
    if Info.Size > MaxExeSize then
      raise Exception.Create('update refused: too large');
    // Straight into the program folder: only administrators and SYSTEM can
    // write there, so nobody can swap the file between the check and the use
    Stream := TFileStream.Create(Dl, fmCreate);
    try
      Resp := Http.Get(UpdateExeUrl(Url, Info.Url), Stream);
    finally
      Stream.Free;
    end;
    if Resp.StatusCode <> 200 then
      raise Exception.CreateFmt('download failed (%d)', [Resp.StatusCode]);
    if TFile.GetSize(Dl) <> Info.Size then
      raise Exception.Create('download refused: wrong size');
    Sha := LowerCase(THashSHA2.GetHashStringFromFile(Dl));
    if Sha <> Info.Sha256 then
      raise Exception.Create('download refused: it is not the signed Reach.exe');
  finally
    Http.Free;
  end;
  // A customer's own Reach Out keeps its server and company name
  Config := ReadEmbeddedText(Exe);
  if Config <> '' then
  begin
    WriteEmbeddedExe(Dl, NewExe, Config);
    DeleteFile(Dl);
  end
  else
  begin
    DeleteFile(NewExe);
    if not RenameFile(Dl, NewExe) then
      raise Exception.Create(SysErrorMessage(GetLastError));
  end;
  // An older Reach.old.exe may still run (another user): pick a free name
  OldExe := ExeDir + 'Reach.old.exe';
  if FileExists(OldExe) and not DeleteFile(OldExe) then
    OldExe := ExeDir + Format('Reach.old%d.exe', [GetTickCount]);
  if not RenameFile(Exe, OldExe) then
    raise Exception.Create(SysErrorMessage(GetLastError));
  if not RenameFile(NewExe, Exe) then
  begin
    RenameFile(OldExe, Exe);  // put the running one back
    raise Exception.Create(SysErrorMessage(GetLastError));
  end;
  ServiceLog(Format('Update: build %d installed (was %d)', [Info.Build, Own]));
end;

procedure StartInstall;
begin
  GState := StateBusy;
  TThread.CreateAnonymousThread(
    procedure
    var
      Ok: Boolean;
    begin
      Ok := False;
      try
        InstallLatest;
        Ok := OwnBuildNumber > GRunningBuild;
      except
        on E: Exception do
        begin
          DeleteFile(ExeDir + 'Reach.dl.exe');
          DeleteFile(ExeDir + 'Reach.new.exe');
          ServiceLog('Update: could not install: ' + E.Message);
        end;
      end;
      if Ok then
        TInterlocked.Exchange(GState, StateInstalled)
      else
        TInterlocked.Exchange(GState, StateIdle);
    end).Start;
end;

function ServiceUpdateRestartNow: Boolean;
var
  Now64: UInt64;
  OnDisk: Integer;
begin
  Result := False;
  Now64 := TThread.GetTickCount64;
  case TInterlocked.CompareExchange(GState, StateIdle, StateIdle) of
    StateBusy:
      Exit;
    StateInstalled:
      begin
        TInterlocked.Exchange(GState, StateIdle);
        if StartRestartHelper then
        begin
          ServiceLog('Update: restarting the service on the new build');
          Exit(True);
        end;
        // No helper: the new build runs from the next start of Windows
        Exit;
      end;
  end;
  // The Reach Out window asks
  if (GRequest <> 0) and (WaitForSingleObject(GRequest, 0) = WAIT_OBJECT_0) then
  begin
    if GHaveAttempt and (Now64 - GLastAttempt < MinRequestGapMs) then
      ServiceLog('Update: asked again too soon; waiting')
    else
    begin
      GHaveAttempt := True;
      GLastAttempt := Now64;
      ServiceLog('Update: Reach Out asks to install a new build');
      StartInstall;
    end;
    Exit;
  end;
  // A newer Reach.exe put in place another way: run it
  if Now64 >= GNextDiskCheck then
  begin
    GNextDiskCheck := Now64 + DiskCheckEveryMs;
    OnDisk := OwnBuildNumber;
    if (GRunningBuild > 0) and (OnDisk > GRunningBuild) and StartRestartHelper then
    begin
      ServiceLog(Format('Update: Reach.exe build %d is on disk (running %d); ' +
        'restarting the service', [OnDisk, GRunningBuild]));
      Result := True;
    end;
  end;
end;

function RequestServiceUpdate: Boolean;
var
  H: THandle;
begin
  H := OpenEvent(EVENT_MODIFY_STATE, False, RequestEventName);
  Result := H <> 0;
  if Result then
  try
    Result := SetEvent(H);
  finally
    CloseHandle(H);
  end;
end;

function HandleServiceRestart: Boolean;
var
  SCM, Svc: SC_HANDLE;
  Args: LPCWSTR;
  Tries: Integer;
  Started: Boolean;
begin
  Result := FindCmdLineSwitch('restartservice', True);
  if not Result then
    Exit;
  Started := False;
  SCM := OpenSCManager(nil, nil, SC_MANAGER_CONNECT);
  if SCM = 0 then
  begin
    ServiceLog('Update: restart helper: OpenSCManager failed: ' +
      SysErrorMessage(GetLastError));
    ExitCode := 1;
    Exit;
  end;
  try
    Svc := OpenService(SCM, ServiceName, SERVICE_START);
    if Svc = 0 then
    begin
      ServiceLog('Update: restart helper: OpenService failed: ' +
        SysErrorMessage(GetLastError));
      ExitCode := 1;
      Exit;
    end;
    try
      // The old service may still be stopping: try for half a minute
      Args := nil;
      for Tries := 1 to 30 do
      begin
        if StartService(Svc, 0, Args) or
          (GetLastError = ERROR_SERVICE_ALREADY_RUNNING) then
        begin
          Started := True;
          Break;
        end;
        Sleep(1000);
      end;
    finally
      CloseServiceHandle(Svc);
    end;
  finally
    CloseServiceHandle(SCM);
  end;
  if Started then
    ServiceLog('Update: restart helper started the service again')
  else
  begin
    ServiceLog('Update: restart helper could not start the service: ' +
      SysErrorMessage(GetLastError));
    ExitCode := 1;
  end;
end;

end.
