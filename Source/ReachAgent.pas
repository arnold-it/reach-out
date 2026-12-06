unit ReachAgent;

{ The Reach agent is a local, privileged desktop broker. Reach.exe remains the
  only relay client and owns all IDs, metrics, sessions and customer consent.
  The agent has no relay connection and only serves a session-local pipe for
  screen capture and input after the existing Reach session was allowed. }

interface

/// Runs the local desktop broker. Returns when the console session changes.
procedure RunAgent;

implementation

uses
  Winapi.Windows, System.SysUtils, ReachAgentLaunch, ReachCapture;

procedure RunAgent;
var
  MySession, Console: DWORD;
  NextBrokerCheck: UInt64;
begin
  MySession := $FFFFFFFF;
  if not ProcessIdToSessionId(GetCurrentProcessId, MySession) then
  begin
    ServiceLog('Agent could not read its session id');
    Exit;
  end;
  ServiceLog(Format('Desktop broker started in session %d', [MySession]));
  StartPrivilegedDesktopAgent(MySession);
  NextBrokerCheck := GetTickCount64 + 5000;
  try
    repeat
      Sleep(1000);
      if GetTickCount64 >= NextBrokerCheck then
      begin
        NextBrokerCheck := GetTickCount64 + 5000;
        // Restart the local pipe worker if it exited after an OS or desktop
        // transition error. The supervising service only watches this process.
        StartPrivilegedDesktopAgent(MySession);
      end;
      Console := ActiveConsoleSession;
    until Console <> MySession;
  except
    on E: Exception do
      ServiceLog('Desktop broker error: ' + E.Message);
  end;
  StopPrivilegedDesktopAgent;
  ServiceLog(Format('Desktop broker in session %d exiting (console now %d)',
    [MySession, ActiveConsoleSession]));
end;

end.
