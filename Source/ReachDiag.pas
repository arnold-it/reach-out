unit ReachDiag;

{ Help > Test the connection: finds out where a connection stops and writes
  a report the user can copy and send to their helper or the vendor.

  It checks, one after the other, on a thread of its own:
  - this PC: Reach Out build, Windows, local addresses;
  - the server's name lookup;
  - the server over UDP (its main port): a real handshake (RELAY_HELLO), so
    the answer also shows the server's key;
  - the server over the TCP fallback port, the same way;
  - this network's NAT, with two public STUN servers: when they see this PC
    on different ports, direct links between PCs rarely work and sessions go
    through the server (relay fallback);
  - the web site that updates come from;
  - how the main window is connected now, and how the last link to another
    PC went.
  Nothing is sent but these test packets; the report holds no keys. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls;

type
  /// What the test needs to know about this Reach Out.
  TDiagSetup = record
    Host: string;            // the server's name
    UdpPort: Word;
    TcpPorts: TArray<Word>;  // the TCP fallback ports, in order (none = no fallback)
    KeyHex: string;          // the pinned server key ('' = none yet)
    Build: string;
    UpdateUrl: string;       // where updates come from ('' = skip)
    State: string;           // the main window's connection, in words
  end;

/// Shows the test window and starts the test at once.
procedure ShowConnectionTest(AOwner: TComponent; const ASetup: TDiagSetup);

implementation

uses
  System.Net.HttpClient,
  System.UITypes, Vcl.Clipbrd, Vcl.Dialogs, IdGlobal, IdStack, IdUDPClient, IdTCPClient,
  IdIOHandler, ReachCrypto, ReachNet, ReachTheme;

type
  TDiagForm = class;

  TDiagThread = class(TThread)
  private
    FForm: TDiagForm;
    FSetup: TDiagSetup;
    FRelayIP: string;
    procedure Line(const AText: string);
    procedure StepLocal;
    procedure StepLookup;
    procedure StepUdp;
    procedure StepTcp;
    procedure StepTcpPort(APort: Word);
    procedure StepNat;
    procedure StepWeb;
    procedure StepState;
    function CheckWelcome(const AData: TBytes; const AStart: UInt64): string;
  protected
    procedure Execute; override;
  public
    constructor Create(AForm: TDiagForm; const ASetup: TDiagSetup);
  end;

  TDiagForm = class(TForm)
  private
    FMemo: TMemo;
    FRunBtn, FCopyBtn: TButton;
    FSetup: TDiagSetup;
    FThread: TDiagThread;
    procedure RunClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure Done;
  public
    constructor CreateDiag(AOwner: TComponent; const ASetup: TDiagSetup);
    destructor Destroy; override;
    procedure Run;
  end;

const
  StunServers: array[0..1] of string = ('stun.l.google.com:19302',
    'stun.cloudflare.com:3478');
  WaitMs = 3000;

function Ticks: UInt64;
begin
  Result := TThread.GetTickCount64;
end;

{ TDiagThread }

constructor TDiagThread.Create(AForm: TDiagForm; const ASetup: TDiagSetup);
begin
  FForm := AForm;
  FSetup := ASetup;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TDiagThread.Line(const AText: string);
var
  S: string;
begin
  S := AText;
  // Tied to this thread: what is still queued is dropped when it is freed
  Queue(
    procedure
    begin
      if not Terminated then
        FForm.FMemo.Lines.Add(S);
    end);
end;

procedure TDiagThread.Execute;
begin
  Line('Reach Out connection test, ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));
  Line('');
  try
    StepLocal;
    if not Terminated then StepLookup;
    if not Terminated then StepUdp;
    if not Terminated then StepTcp;
    if not Terminated then StepNat;
    if not Terminated then StepWeb;
    if not Terminated then StepState;
  except
    on E: Exception do
      Line('The test stopped: ' + E.Message);
  end;
  Line('');
  Line('End of the test.');
  Queue(
    procedure
    begin
      if not Terminated then
        FForm.Done;
    end);
end;

procedure TDiagThread.StepLocal;
var
  List: TIdStackLocalAddressList;
  I: Integer;
  S: string;
begin
  Line('[This PC]');
  Line('Reach Out build ' + FSetup.Build + ', ' + TOSVersion.ToString);
  S := '';
  TIdStack.IncUsage;
  try
    List := TIdStackLocalAddressList.Create;
    try
      GStack.GetLocalAddressList(List);
      for I := 0 to List.Count - 1 do
        if List[I].IPVersion = Id_IPv4 then
        begin
          if S <> '' then
            S := S + ', ';
          S := S + List[I].IPAddress;
        end;
    finally
      List.Free;
    end;
  finally
    TIdStack.DecUsage;
  end;
  if S = '' then
    S := 'none (no network?)';
  Line('Local addresses: ' + S);
  Line('');
end;

procedure TDiagThread.StepLookup;
var
  Start: UInt64;
begin
  Line('[Name lookup]');
  Start := Ticks;
  TIdStack.IncUsage;
  try
    try
      FRelayIP := GStack.ResolveHost(FSetup.Host, Id_IPv4);
      Line(Format('OK: %s is %s (%d ms)', [FSetup.Host, FRelayIP, Ticks - Start]));
    except
      on E: Exception do
      begin
        FRelayIP := '';
        Line(Format('FAILED: %s cannot be found (%s). Check the internet ' +
          'connection, or the server name in Settings > Network.', [FSetup.Host,
          E.Message]));
      end;
    end;
  finally
    TIdStack.DecUsage;
  end;
  Line('');
end;

function TDiagThread.CheckWelcome(const AData: TBytes; const AStart: UInt64): string;
var
  Key, Pinned: TBytes;
begin
  if (Length(AData) <> RelayWelcomeSize) or (AData[0] <> PKT_RELAY_WELCOME) then
    Exit(Format('an answer came back, but not from a Reach Out server (%d bytes)',
      [Length(AData)]));
  Key := Copy(AData, 2 + EccPublicSize, EccPublicSize);
  Result := Format('OK: the server answered in %d ms, server key %s',
    [Ticks - AStart, KeyFingerprint(Key)]);
  Pinned := HexToBytes(Trim(FSetup.KeyHex));
  if Length(Pinned) = EccPublicSize then
  begin
    if SameBytes(Pinned, Key) then
      Result := Result + ' (the one this Reach Out trusts)'
    else
      Result := Result + ' - DIFFERENT from the key this Reach Out trusts (' +
        KeyFingerprint(Pinned) + '): Reach Out will not use this server';
  end;
end;

function NewHello: TBytes;
var
  Ecdh: TEcdhKey;
begin
  Ecdh := TEcdhKey.Create;
  try
    Result := ConcatBytes([TBytes.Create(PKT_RELAY_HELLO, ProtocolVersion),
      Ecdh.PublicKey, RandomBytes(16)]);
  finally
    Ecdh.Free;
  end;
end;

procedure TDiagThread.StepUdp;
var
  Udp: TIdUDPClient;
  Buf: TIdBytes;
  N, Try_: Integer;
  PeerIP: string;
  PeerPort: Word;
  Start: UInt64;
  Answer: string;
begin
  Line(Format('[Server over UDP %d]', [FSetup.UdpPort]));
  if FRelayIP = '' then
  begin
    Line('Skipped: the name was not found.');
    Line('');
    Exit;
  end;
  Answer := '';
  Udp := TIdUDPClient.Create(nil);
  try
    Udp.IPVersion := Id_IPv4;
    Udp.Active := True;
    for Try_ := 1 to 3 do
    begin
      Start := Ticks;
      Udp.SendBuffer(FRelayIP, FSetup.UdpPort, TIdBytes(NewHello));
      SetLength(Buf, 2048);
      N := Udp.ReceiveBuffer(Buf, PeerIP, PeerPort, WaitMs);
      if N > 0 then
      begin
        Answer := CheckWelcome(Copy(TBytes(Buf), 0, N), Start);
        Break;
      end;
      if Terminated then
        Exit;
    end;
  finally
    Udp.Free;
  end;
  if Answer <> '' then
    Line(Answer)
  else
    Line(Format('NO ANSWER after 3 tries. UDP %d is blocked on this network (some ' +
      'phone hotspots, hotels and company networks do this), or the server is down. ' +
      'Reach Out then uses the TCP fallback below.', [FSetup.UdpPort]));
  Line('');
end;

procedure TDiagThread.StepTcp;
var
  P: Word;
begin
  if Length(FSetup.TcpPorts) = 0 then
  begin
    Line('[Server over the TCP fallback]');
    Line('Skipped: this Reach Out has no TCP fallback port.');
    Line('');
    Exit;
  end;
  // Each fallback port, in the order Reach Out tries them
  for P in FSetup.TcpPorts do
    if not Terminated then
      StepTcpPort(P);
end;

procedure TDiagThread.StepTcpPort(APort: Word);
var
  Tcp: TIdTCPClient;
  Hello, Frame: TBytes;
  Buf: TIdBytes;
  Len: Integer;
  Start: UInt64;
begin
  Line(Format('[Server over the TCP fallback, port %d]', [APort]));
  if FRelayIP = '' then
  begin
    Line('Skipped: the name was not found.');
    Line('');
    Exit;
  end;
  Tcp := TIdTCPClient.Create(nil);
  try
    Tcp.Host := FRelayIP;
    Tcp.Port := APort;
    Tcp.ConnectTimeout := 5000;
    Tcp.ReadTimeout := 5000;
    Start := Ticks;
    try
      Tcp.Connect;
    except
      on E: Exception do
      begin
        Line(Format('FAILED to connect (%s). TCP %d is closed on the server, its ' +
          'firewall or yours.', [E.Message, APort]));
        Line('');
        Exit;
      end;
    end;
    Line(Format('Connected in %d ms', [Ticks - Start]));
    try
      Hello := NewHello;
      SetLength(Frame, Length(Hello) + 2);
      Frame[0] := Byte(Length(Hello) shr 8);
      Frame[1] := Byte(Length(Hello));
      Move(Hello[0], Frame[2], Length(Hello));
      Start := Ticks;
      Tcp.IOHandler.Write(TIdBytes(Frame));
      SetLength(Buf, 0);
      Tcp.IOHandler.ReadBytes(Buf, 2, False);
      Len := (Buf[0] shl 8) or Buf[1];
      if (Len = 0) or (Len > 4096) then
        Line('An answer came back, but not from a Reach Out server: another program ' +
          '(a web server?) uses this port on the server.')
      else
      begin
        SetLength(Buf, 0);
        Tcp.IOHandler.ReadBytes(Buf, Len, False);
        Line(CheckWelcome(TBytes(Buf), Start));
      end;
    except
      on E: Exception do
        Line(Format('Connected, but no Reach Out answer (%s). Another program (a ' +
          'web server?) may use TCP %d on the server, or a proxy on this network ' +
          'is in between.', [E.Message, APort]));
    end;
    try
      Tcp.Disconnect;
    except
    end;
  finally
    Tcp.Free;
  end;
  Line('');
end;

/// One STUN binding request (RFC 5389) from AUdp to AServer ("host:port");
/// AMapped = the address that server sees, '' when it did not answer.
function StunAsk(AUdp: TIdUDPClient; const AServer: string; out AMapped: string): Boolean;
var
  Host: string;
  Port: Word;
  Req, Resp: TIdBytes;
  Tid: TBytes;
  N, P, AttrType, AttrLen, Try_: Integer;
  PeerIP: string;
  PeerPort: Word;
  MPort: Word;
  A: array[0..3] of Byte;
  I: Integer;
  Xor_: Boolean;
begin
  AMapped := '';
  Result := False;
  Host := Copy(AServer, 1, Pos(':', AServer) - 1);
  Port := StrToIntDef(Copy(AServer, Pos(':', AServer) + 1, 10), 3478);
  Tid := RandomBytes(12);
  SetLength(Req, 20);
  Req[0] := $00; Req[1] := $01;  // Binding Request
  Req[2] := 0; Req[3] := 0;      // no attributes
  Req[4] := $21; Req[5] := $12; Req[6] := $A4; Req[7] := $42;  // magic cookie
  Move(Tid[0], Req[8], 12);
  for Try_ := 1 to 2 do
  begin
    try
      AUdp.SendBuffer(Host, Port, Req);
    except
      Exit;  // name not found
    end;
    SetLength(Resp, 1024);
    N := AUdp.ReceiveBuffer(Resp, PeerIP, PeerPort, 2000);
    if N < 20 then
      Continue;
    if (Resp[0] <> $01) or (Resp[1] <> $01) or not CompareMem(@Resp[8], @Tid[0], 12) then
      Continue;
    P := 20;
    while P + 4 <= N do
    begin
      AttrType := (Resp[P] shl 8) or Resp[P + 1];
      AttrLen := (Resp[P + 2] shl 8) or Resp[P + 3];
      if P + 4 + AttrLen > N then
        Break;
      Xor_ := AttrType = $0020;
      if ((AttrType = $0001) or Xor_) and (AttrLen >= 8) and (Resp[P + 5] = $01) then
      begin
        MPort := (Resp[P + 6] shl 8) or Resp[P + 7];
        for I := 0 to 3 do
          A[I] := Resp[P + 8 + I];
        if Xor_ then
        begin
          MPort := MPort xor $2112;
          A[0] := A[0] xor $21;
          A[1] := A[1] xor $12;
          A[2] := A[2] xor $A4;
          A[3] := A[3] xor $42;
        end;
        AMapped := Format('%d.%d.%d.%d:%d', [A[0], A[1], A[2], A[3], MPort]);
        if Xor_ then
          Break;  // the XOR one is preferred
      end;
      Inc(P, 4 + ((AttrLen + 3) and not 3));
    end;
    Result := AMapped <> '';
    if Result then
      Exit;
  end;
end;

procedure TDiagThread.StepNat;
var
  Udp: TIdUDPClient;
  Seen: array[0..1] of string;
  I, Answered: Integer;
  PortA, PortB: string;
begin
  Line('[This network''s NAT (two public STUN servers)]');
  Answered := 0;
  Udp := TIdUDPClient.Create(nil);
  try
    Udp.IPVersion := Id_IPv4;
    Udp.Active := True;
    for I := 0 to 1 do
    begin
      if StunAsk(Udp, StunServers[I], Seen[I]) then
      begin
        Inc(Answered);
        Line(Format('%s sees this PC as %s', [StunServers[I], Seen[I]]));
      end
      else
        Line(StunServers[I] + ': no answer');
      if Terminated then
        Exit;
    end;
  finally
    Udp.Free;
  end;
  if Answered = 2 then
  begin
    PortA := Copy(Seen[0], Pos(':', Seen[0]) + 1, 10);
    PortB := Copy(Seen[1], Pos(':', Seen[1]) + 1, 10);
    if Seen[0] = Seen[1] then
      Line('Result: an easy NAT (the same public address and port for both). Direct ' +
        'links to other PCs normally work from here.')
    else if PortA <> PortB then
      Line('Result: a SYMMETRIC NAT (a new public port for every destination). Direct ' +
        'links to other PCs rarely work from here; sessions then go through the ' +
        'server (relay fallback), which needs an up-to-date server.')
    else
      Line('Result: two different public addresses (several internet connections?). ' +
        'Direct links may fail; sessions then go through the server.');
  end
  else if Answered = 0 then
    Line('Result: unknown. UDP to the internet is blocked here, or STUN is: sessions ' +
      'from this network go through the server over TCP.')
  else
    Line('Result: unknown (only one server answered).');
  Line('');
end;

procedure TDiagThread.StepWeb;
var
  Http: THTTPClient;
  Resp: IHTTPResponse;
  Start: UInt64;
begin
  if FSetup.UpdateUrl = '' then
    Exit;
  Line('[Web site for updates]');
  Http := THTTPClient.Create;
  try
    Http.ConnectionTimeout := 5000;
    Http.ResponseTimeout := 5000;
    Start := Ticks;
    try
      Resp := Http.Head(FSetup.UpdateUrl);
      Line(Format('%s: HTTP %d in %d ms', [FSetup.UpdateUrl, Resp.StatusCode,
        Ticks - Start]));
    except
      on E: Exception do
        Line(FSetup.UpdateUrl + ': FAILED (' + E.Message + ')');
    end;
  finally
    Http.Free;
  end;
  Line('');
end;

procedure TDiagThread.StepState;
begin
  Line('[Reach Out right now]');
  Line(FSetup.State);
  if GLastLinkInfo <> '' then
    Line('Last link to another PC: ' + GLastLinkInfo)
  else
    Line('Last link to another PC: none since Reach Out started.');
end;

{ TDiagForm }

procedure ShowConnectionTest(AOwner: TComponent; const ASetup: TDiagSetup);
var
  F: TDiagForm;
begin
  F := TDiagForm.CreateDiag(AOwner, ASetup);
  F.Show;
  F.Run;
end;

constructor TDiagForm.CreateDiag(AOwner: TComponent; const ASetup: TDiagSetup);
var
  Bar: TPanel;
  Intro: TLabel;
  B: TButton;
begin
  inherited CreateNew(AOwner);
  FSetup := ASetup;
  Caption := 'Test the connection';
  Width := 900;
  Height := 760;
  Constraints.MinWidth := 600;
  Constraints.MinHeight := 400;
  Position := poOwnerFormCenter;
  OnClose := FormClose;
  Intro := TLabel.Create(Self);
  Intro.Parent := Self;
  // A fixed height: a word-wrapping label that sizes itself takes its height
  // from its width at creation (tiny), and left the report only a sliver
  Intro.AutoSize := False;
  Intro.Height := 40;
  Intro.Align := alTop;
  Intro.AlignWithMargins := True;
  Intro.Margins.SetBounds(12, 10, 12, 4);
  Intro.WordWrap := True;
  Intro.Caption := 'Reach Out checks, step by step, how this PC reaches the server ' +
    'and the internet. When a connection to another PC does not work, run this on ' +
    'both PCs and send both reports (Copy report) to your helper or to the vendor.';
  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alBottom;
  Bar.Height := 46;
  Bar.BevelOuter := bvNone;
  FRunBtn := TButton.Create(Self);
  FRunBtn.Parent := Bar;
  FRunBtn.SetBounds(12, 8, 120, 30);
  FRunBtn.Caption := 'Test again';
  FRunBtn.OnClick := RunClick;
  FCopyBtn := TButton.Create(Self);
  FCopyBtn.Parent := Bar;
  FCopyBtn.SetBounds(140, 8, 120, 30);
  FCopyBtn.Caption := 'Copy report';
  FCopyBtn.OnClick := CopyClick;
  B := TButton.Create(Self);
  B.Parent := Bar;
  B.SetBounds(268, 8, 100, 30);
  B.Caption := 'Close';
  B.Cancel := True;
  B.OnClick := CloseClick;
  FMemo := TMemo.Create(Self);
  FMemo.Parent := Self;
  FMemo.Align := alClient;
  FMemo.AlignWithMargins := True;
  FMemo.Margins.SetBounds(12, 4, 12, 4);
  FMemo.ReadOnly := True;
  FMemo.ScrollBars := ssVertical;
  FMemo.Font.Name := 'Consolas';
  FMemo.Font.Height := -13;
  ThemeForm(Self);
end;

destructor TDiagForm.Destroy;
begin
  if FThread <> nil then
  begin
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  inherited;
end;

procedure TDiagForm.Run;
begin
  if FThread <> nil then
  begin
    if not FThread.Finished then
      Exit;  // still testing
    FreeAndNil(FThread);
  end;
  FMemo.Lines.Clear;
  FRunBtn.Enabled := False;
  FThread := TDiagThread.Create(Self, FSetup);
end;

procedure TDiagForm.Done;
begin
  FRunBtn.Enabled := True;
end;

procedure TDiagForm.RunClick(Sender: TObject);
begin
  Run;
end;

procedure TDiagForm.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := FMemo.Lines.Text;
  MessageDlg('The report is on the clipboard. Paste it in an e-mail or chat.',
    mtInformation, [mbOK], 0);
end;

procedure TDiagForm.CloseClick(Sender: TObject);
begin
  Close;
end;

procedure TDiagForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caFree;
end;

end.
