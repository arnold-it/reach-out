unit ReachHelperLink;

{ One extra outgoing help session, so a helper can assist several PCs at once
  (a Pro feature). Each link owns its own TReachClient (its own
  socket and one-time ID) and, once connected, its own TReachSession viewer
  window, independent of the main window's own connection. The main window
  keeps a list of links and frees each one when it finishes.

  This is additive: the main window's first/own connection is unchanged;
  links only add further simultaneous sessions. A later step puts these viewer
  windows together as tabs. }

interface

uses
  System.SysUtils, System.Classes, Vcl.ExtCtrls, ReachNet, ReachSession;

type
  TLinkEvent = procedure(Sender: TObject) of object;
  TLinkTextEvent = procedure(Sender: TObject; const AText: string) of object;

  THelperLink = class
  private
    FClient: TReachClient;
    FSession: TReachSession;
    FTarget: string;         // the 9-digit ID being helped
    FLicenseKey: string;
    FConnected: Boolean;
    FConnectSent: Boolean;
    FDone: Boolean;
    FSessionStart: TDateTime;  // when the session came up (for the report)
    FTimer: TTimer;
    FStarted: UInt64;
    FOnDone: TLinkEvent;
    FOnLog: TLinkTextEvent;
    FOnFailed: TLinkTextEvent;
    procedure ClientID(Sender: TObject);
    procedure ClientConnected(Sender: TObject);
    procedure ClientDisconnected(Sender: TObject);
    procedure ClientFailed(Sender: TObject; const AText: string);
    procedure ClientLog(Sender: TObject; const AText: string);
    procedure Tick(Sender: TObject);
    procedure Finish(const AReason: string);
  public
    constructor Create(const AHost: string; APort: Integer;
      const AKeyHex, ALicenseKey, ATarget: string);
    destructor Destroy; override;
    /// Call after assigning OnDone/OnFailed/OnLog: starts connecting, so a
    /// start-up failure is reported through OnFailed.
    procedure Go;
    property Target: string read FTarget;
    property Done: Boolean read FDone;
    /// Fired (queued, safe to free the link in it) when the session ends.
    property OnDone: TLinkEvent read FOnDone write FOnDone;
    property OnLog: TLinkTextEvent read FOnLog write FOnLog;
    /// Fired when the link could not connect (with the reason), before OnDone.
    property OnFailed: TLinkTextEvent read FOnFailed write FOnFailed;
  end;

implementation

uses
  ReachSessionReport;

const
  ConnectTimeoutMs = 45000;  // give up if no session within this long

constructor THelperLink.Create(const AHost: string; APort: Integer;
  const AKeyHex, ALicenseKey, ATarget: string);
begin
  inherited Create;
  FTarget := ATarget;
  FLicenseKey := ALicenseKey;
  FStarted := TThread.GetTickCount64;
  FClient := TReachClient.Create(AHost, APort, AKeyHex);
  FClient.OnID := ClientID;
  FClient.OnConnected := ClientConnected;
  FClient.OnDisconnected := ClientDisconnected;
  FClient.OnFailed := ClientFailed;
  FClient.OnLog := ClientLog;
  // Present the same license as the main window, so the relay authorises this
  // connection too (it counts as the same PC, so no extra seat is used)
  if (Trim(FLicenseKey) <> '') and not SameText(Trim(FLicenseKey), ReachFreeLicenseKey) then
    FClient.SetLicense(FLicenseKey);
  FTimer := TTimer.Create(nil);
  FTimer.Interval := 500;
  FTimer.OnTimer := Tick;
end;

procedure THelperLink.Go;
begin
  FStarted := TThread.GetTickCount64;
  FTimer.Enabled := True;
  try
    FClient.Start;
  except
    on E: Exception do
      Finish('Could not start: ' + E.Message);
  end;
end;

destructor THelperLink.Destroy;
begin
  FTimer.Free;
  FSession.Free;  // frees its viewer window; also detaches FClient.OnData
  if FClient <> nil then
  begin
    FClient.OnID := nil;
    FClient.OnConnected := nil;
    FClient.OnDisconnected := nil;
    FClient.OnFailed := nil;
    FClient.OnLog := nil;
    FClient.Free;
  end;
  inherited;
end;

procedure THelperLink.ClientID(Sender: TObject);
begin
  // Registered and licensed: start the connection to the target (once)
  if not FConnectSent and (FClient.State = rsRegistered) and FClient.Licensed and
    (FClient.MyID <> '0') then
  begin
    FConnectSent := True;
    FClient.ConnectTo(FTarget);
  end;
end;

procedure THelperLink.Tick(Sender: TObject);
begin
  // The ID event may arrive before the license is accepted; retry the connect
  // start here until it goes out
  if not FConnectSent and (FClient <> nil) and (FClient.State = rsRegistered) and
    FClient.Licensed and (FClient.MyID <> '0') then
  begin
    FConnectSent := True;
    FClient.ConnectTo(FTarget);
  end;
  // Give up if no session was established in time
  if not FConnected and not FDone and
    (TThread.GetTickCount64 - FStarted > ConnectTimeoutMs) then
    Finish('That PC did not answer. Check the ID and that it is online.');
end;

procedure THelperLink.ClientConnected(Sender: TObject);
begin
  FConnected := True;
  FSessionStart := Now;
  // A viewer session, like the main window makes for its own connection
  FreeAndNil(FSession);
  FSession := TReachSession.Create(FClient, True);
end;

procedure THelperLink.ClientDisconnected(Sender: TObject);
begin
  FreeAndNil(FSession);
  // This connection ends with the session, so the server's question for a
  // session report cannot reach it: ask with our own times (Corporate)
  if FConnected and (FSessionStart <> 0) then
    AskLocalReport(FTarget, FSessionStart, Now);
  FSessionStart := 0;
  Finish('');
end;

procedure THelperLink.ClientFailed(Sender: TObject; const AText: string);
begin
  Finish(AText);
end;

procedure THelperLink.ClientLog(Sender: TObject; const AText: string);
begin
  if Assigned(FOnLog) then
    FOnLog(Self, 'Help ' + FTarget + ': ' + AText);
end;

procedure THelperLink.Finish(const AReason: string);
var
  Reason: string;
begin
  if FDone then
    Exit;
  FDone := True;
  FTimer.Enabled := False;
  Reason := AReason;
  if (Reason <> '') and Assigned(FOnFailed) then
    FOnFailed(Self, Reason);
  // Free me from outside my own events
  TThread.ForceQueue(nil,
    procedure
    begin
      if Assigned(FOnDone) then
        FOnDone(Self);
    end);
end;

end.
