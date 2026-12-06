unit ReachSessionReport;

{ Session reports (Corporate: a company's own Reach Out server). When a help
  session ends, the server asks the helper for a short report:

    REPORTASK <ref> <started> <ended> <seconds> <helped ID>

  (times in Unix seconds, UTC, as the server measured them). Reach Out then
  shows a small window with what is known already (date, start, end, how long,
  the PC helped and its name from the address book, the helper's own name) and
  asks for the customer, a contact person, whether to bill it, how many
  minutes, and what was done. Save sends it to the server; Skip sends nothing
  (the session is in the server's support log anyway).

  The report travels like feedback, in parts that each fit in one datagram:

    REPORT <msgid> <part> <total> <base64>

  (msgid 8 hex digits, at most 8 parts of 800 characters; the joined base64 is
  UTF-8 text, see BuildPayload). The server answers REPORT OK <msgid> once it is
  stored, or ERR REPORT_<reason>. A report that cannot be delivered now (no
  connection, the server busy) waits in PendingReports.txt next to the user's
  Reach.ini and goes out later by itself, also after a restart.

  Extra sessions of a Pro helper (ReachHelperLink) end with their own
  connection, so the server's question cannot reach them: those call
  AskLocalReport with Reach Out's own times, once this server is known to want
  reports.

  Nothing here waits on the network: the main window passes every server
  answer to HandleSessionReportMessage first. }

interface

uses
  System.SysUtils, System.Classes, Vcl.Forms, ReachNet;

type
  TReportLog = reference to procedure(const AText: string);
  TReportNameOf = reference to function(const ARawID: string): string;
  TReportHelperName = reference to function: string;

/// Once, after the main connection exists. AUserIni is the user's Reach.ini
/// (PendingReports.txt goes next to it).
procedure InitSessionReports(AOwner: TCustomForm; AClient: TReachClient;
  const AUserIni: string; const ALog: TReportLog; const ANameOf: TReportNameOf;
  const AHelperName: TReportHelperName);

/// Before the main connection goes away (Reach Out closing).
procedure DoneSessionReports;

/// The main window calls this first with every answer from the server. True =
/// it was about session reports and is handled.
function HandleSessionReportMessage(const AText: string): Boolean;

/// An extra session of this helper ended (ReachHelperLink): ask for a report
/// with Reach Out's own times, when this server wants reports.
procedure AskLocalReport(const AHelpedID: string; AStarted, AEnded: TDateTime);

implementation

uses
  Winapi.Windows, System.UITypes, System.Math, System.DateUtils, System.NetEncoding,
  System.IniFiles, System.Generics.Collections, Vcl.Graphics, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs, ReachCrypto, ReachTheme;

const
  ChunkChars = 800;
  MaxChunks = 8;
  MaxField = 200;
  MaxText = 4000;
  FirstResendMs = 6000;
  SecondResendMs = 15000;
  AnswerTimeoutMs = 30000;
  RetryMs = 60000;          // after a timeout or a busy server
  BillStep = 15;            // billable minutes are rounded up to this
  PendingFile = 'PendingReports.txt';
  // Colours as in the other windows (TColor is $00BBGGRR)
  clrBack = $00FFFFFF;
  clrText = $0037291F;      // #1F2937
  clrMuted = $0080726B;     // #6B7280
  clrRed = $002626DC;       // #DC2626
  clrAmber = $000677D9;     // #D97706
  clrSoft = $00F6F1EE;      // #EEF1F6, the main window's background

type
  /// What the server (or Reach Out itself) knows about a finished session.
  TReportAsk = record
    Ref: string;              // the server's reference, '-' = asked locally
    Started, Ended: TDateTime;  // local time
    Seconds: Integer;
    HelpedID: string;         // raw digits
  end;

  TReportForm = class(TForm)
  private
    FAsk: TReportAsk;
    FHelper, FCustomer, FContact, FPcName, FMinutes: TEdit;
    FBillable: TCheckBox;
    FText: TMemo;
    FStatus: TLabel;
    procedure SaveClick(Sender: TObject);
    procedure SkipClick(Sender: TObject);
    procedure BillableClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  public
    constructor CreateReport(AOwner: TComponent; const AAsk: TReportAsk;
      const AHelperName, APcName: string);
  end;

  TQueued = record
    MsgID: string;
    Payload: string;          // the whole base64 text
  end;

  /// Sends the waiting reports one at a time, keeps them on disk until the
  /// server has them.
  TReportQueue = class
  private
    FTimer: TTimer;
    FItems: TList<TQueued>;
    FFile: string;
    FSending: Boolean;        // the first item is on its way
    FSentAt: UInt64;
    FResends: Integer;
    FNextTry: UInt64;
    procedure Load;
    procedure Save;
    procedure Tick(Sender: TObject);
    procedure SendFirst;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    procedure Add(const APayload: string);
    procedure Answered(AOK: Boolean; const AMsgID, AError: string);
    function CurrentID: string;
  end;

var
  GOwner: TCustomForm;
  GClient: TReachClient;     // not owned
  GUserIni: string;
  GLog: TReportLog;
  GNameOf: TReportNameOf;
  GHelperName: TReportHelperName;
  GQueue: TReportQueue;
  GAsks: TList<TReportAsk>;  // waiting to be shown, oldest first
  GForm: TReportForm;        // the open window, nil when none
  GWanted: Boolean;          // this server asks for reports (REPORTASK seen)

procedure Log(const AText: string);
begin
  if Assigned(GLog) then
    GLog('Session report: ' + AText);
end;

function NewLabel(AParent: TWinControl; const ACaption: string; ALeft, ATop,
  AWidth, AHeight, AFontHeight: Integer; AColor: TColor; const AFont: string): TLabel;
begin
  Result := TLabel.Create(AParent);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.Transparent := True;
  Result.ShowAccelChar := False;
  Result.SetBounds(ALeft, ATop, AWidth, AHeight);
  Result.Font.Name := AFont;
  Result.Font.Height := AFontHeight;
  Result.Font.Color := AColor;
  Result.Caption := ACaption;
end;

function NewPanel(AParent: TWinControl; AColor: TColor): TPanel;
begin
  Result := TPanel.Create(AParent);
  Result.Parent := AParent;
  Result.BevelOuter := bvNone;
  Result.ParentBackground := False;
  Result.Color := AColor;
  Result.ShowCaption := False;
end;

function NewEdit(AParent: TWinControl; ALeft, ATop, AWidth: Integer;
  const AText: string): TEdit;
begin
  Result := TEdit.Create(AParent);
  Result.Parent := AParent;
  Result.SetBounds(ALeft, ATop, AWidth, 27);
  Result.MaxLength := MaxField;
  Result.Text := AText;
end;

function GroupID(const ARaw: string): string;
begin
  if Length(ARaw) = 9 then
    Result := Copy(ARaw, 1, 3) + ' ' + Copy(ARaw, 4, 3) + ' ' + Copy(ARaw, 7, 3)
  else
    Result := ARaw;
end;

function OneLine(const S: string): string;
begin
  Result := Trim(StringReplace(StringReplace(S, #13, ' ', [rfReplaceAll]), #10, ' ',
    [rfReplaceAll]));
  if Length(Result) > MaxField then
    Result := Copy(Result, 1, MaxField);
end;

function RoundedMinutes(ASeconds: Integer): Integer;
var
  M: Integer;
begin
  // Up to the next quarter of an hour; at least one quarter
  M := (ASeconds + 59) div 60;
  Result := Max(BillStep, ((M + BillStep - 1) div BillStep) * BillStep);
end;

function DurationText(ASeconds: Integer): string;
begin
  if ASeconds >= 3600 then
    Result := Format('%d h %.2d min', [ASeconds div 3600, (ASeconds div 60) mod 60])
  else
    Result := Format('%d min', [Max(1, (ASeconds + 59) div 60)]);
end;

{ TReportQueue }

constructor TReportQueue.Create(const AFileName: string);
begin
  inherited Create;
  FFile := AFileName;
  FItems := TList<TQueued>.Create;
  Load;
  FTimer := TTimer.Create(nil);
  FTimer.Interval := 1000;
  FTimer.OnTimer := Tick;
  FTimer.Enabled := True;
end;

destructor TReportQueue.Destroy;
begin
  FTimer.Free;
  FItems.Free;
  inherited;
end;

procedure TReportQueue.Load;
var
  L: TStringList;
  I: Integer;
  F: TArray<string>;
  Q: TQueued;
begin
  if not FileExists(FFile) then
    Exit;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(FFile, TEncoding.UTF8);
    except
      L.Clear;
    end;
    for I := 0 to L.Count - 1 do
    begin
      F := L[I].Split([#9]);
      if (Length(F) = 2) and (Length(F[0]) = 8) and (F[1] <> '') then
      begin
        Q.MsgID := F[0];
        Q.Payload := F[1];
        FItems.Add(Q);
      end;
    end;
  finally
    L.Free;
  end;
  if FItems.Count > 0 then
    Log(Format('%d report(s) still to send', [FItems.Count]));
end;

procedure TReportQueue.Save;
var
  L: TStringList;
  Q: TQueued;
begin
  L := TStringList.Create;
  try
    for Q in FItems do
      L.Add(Q.MsgID + #9 + Q.Payload);
    try
      if L.Count = 0 then
      begin
        if FileExists(FFile) then
          System.SysUtils.DeleteFile(FFile);
      end
      else
        L.SaveToFile(FFile, TEncoding.UTF8);
    except
      // not writable now: it is still in memory and goes out this run
    end;
  finally
    L.Free;
  end;
end;

procedure TReportQueue.Add(const APayload: string);
var
  Q: TQueued;
begin
  Q.MsgID := LowerCase(BytesToHex(RandomBytes(4)));
  Q.Payload := APayload;
  FItems.Add(Q);
  Save;
  FNextTry := 0;  // now
end;

function TReportQueue.CurrentID: string;
begin
  if FSending and (FItems.Count > 0) then
    Result := FItems[0].MsgID
  else
    Result := '';
end;

procedure TReportQueue.SendFirst;
var
  Q: TQueued;
  N, I: Integer;
begin
  if (GClient = nil) or (FItems.Count = 0) then
    Exit;
  Q := FItems[0];
  N := (Length(Q.Payload) + ChunkChars - 1) div ChunkChars;
  for I := 0 to N - 1 do
    GClient.SendBookCommand(Format('REPORT %s %d %d %s', [Q.MsgID, I, N,
      Copy(Q.Payload, I * ChunkChars + 1, ChunkChars)]));
end;

procedure TReportQueue.Tick(Sender: TObject);
var
  Now64, Elapsed: UInt64;
begin
  if Application.Terminated or (FItems.Count = 0) or (GClient = nil) then
    Exit;
  Now64 := TThread.GetTickCount64;
  if FSending then
  begin
    Elapsed := Now64 - FSentAt;
    if Elapsed >= AnswerTimeoutMs then
    begin
      // No answer: keep it and try again later
      FSending := False;
      FNextTry := Now64 + RetryMs;
    end
    else if ((FResends = 0) and (Elapsed >= FirstResendMs)) or
      ((FResends = 1) and (Elapsed >= SecondResendMs)) then
    begin
      Inc(FResends);
      if GClient.RelaySecure then
        SendFirst;
    end;
    Exit;
  end;
  if Now64 < FNextTry then
    Exit;
  // Only over a secure, licensed connection with an ID
  if not GClient.RelaySecure or not GClient.Licensed or (GClient.MyID = '') or
    (GClient.MyID = '0') then
    Exit;
  FSending := True;
  FSentAt := Now64;
  FResends := 0;
  SendFirst;
end;

procedure TReportQueue.Answered(AOK: Boolean; const AMsgID, AError: string);
begin
  if not FSending or (FItems.Count = 0) then
    Exit;
  if AOK then
  begin
    if not SameText(FItems[0].MsgID, AMsgID) then
      Exit;
    FItems.Delete(0);
    Save;
    FSending := False;
    FNextTry := 0;
    Log('stored on the server');
    Exit;
  end;
  FSending := False;
  if (AError = 'REPORT_RATE') or (AError = 'REPORT_NOT_READY') then
    FNextTry := TThread.GetTickCount64 + RetryMs  // later
  else
  begin
    // The server does not take it (no reports there, too large, malformed):
    // sending it again would not help
    Log('not accepted by the server (' + AError + '); dropped');
    FItems.Delete(0);
    Save;
    FNextTry := 0;
  end;
end;

{ TReportForm }

constructor TReportForm.CreateReport(AOwner: TComponent; const AAsk: TReportAsk;
  const AHelperName, APcName: string);
var
  Body, Footer, Info: TPanel;
  Lbl: TLabel;
  B: TButton;
  Y: Integer;
  When: string;
begin
  inherited CreateNew(AOwner);
  FAsk := AAsk;
  Caption := 'Reach Out - Session report';
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  if AOwner is TCustomForm then
  begin
    Position := poOwnerFormCenter;
    PopupParent := TCustomForm(AOwner);
  end
  else
    Position := poScreenCenter;
  Color := clrBack;
  Font.Name := 'Segoe UI';
  Font.Height := -13;
  ClientWidth := 560;
  ClientHeight := 620;
  KeyPreview := True;
  OnKeyDown := FormKeyDown;
  OnClose := FormClose;

  Footer := NewPanel(Self, clrBack);
  Footer.Align := alBottom;
  Footer.Height := 64;
  FStatus := NewLabel(Footer, '', 24, 12, 300, 40, -12, clrMuted, 'Segoe UI');
  B := TButton.Create(Self);
  B.Parent := Footer;
  B.Caption := 'Skip';
  B.Cancel := True;
  B.OnClick := SkipClick;
  B.SetBounds(560 - 24 - 96, 16, 96, 32);
  B := TButton.Create(Self);
  B.Parent := Footer;
  B.Caption := 'Save';
  B.Default := True;
  B.OnClick := SaveClick;
  B.SetBounds(560 - 24 - 96 - 8 - 110, 16, 110, 32);

  Body := NewPanel(Self, clrBack);
  Body.Align := alClient;
  NewLabel(Body, 'Session report', 24, 18, 512, 30, -21, clrText, 'Segoe UI Semibold');
  NewLabel(Body, 'What did you do, and for whom? It is saved on your company''s ' +
    'Reach Out server, for the usage report and the invoice.', 24, 50, 512, 36, -12,
    clrMuted, 'Segoe UI');

  // What is known already
  Info := NewPanel(Body, clrSoft);
  Info.SetBounds(24, 94, 512, 64);
  When := FormatDateTime('dddd d mmmm yyyy', FAsk.Started) + ', ' +
    FormatDateTime('hh:nn', FAsk.Started) + ' - ' + FormatDateTime('hh:nn', FAsk.Ended) +
    ' (' + DurationText(FAsk.Seconds) + ')';
  Lbl := NewLabel(Info, When, 14, 10, 484, 20, -13, clrText, 'Segoe UI Semibold');
  Lbl.Transparent := True;
  Lbl := NewLabel(Info, 'PC helped: ' + GroupID(FAsk.HelpedID), 14, 34, 484, 20, -12,
    clrMuted, 'Segoe UI');
  Lbl.Transparent := True;

  Y := 172;
  NewLabel(Body, 'Helper', 24, Y, 250, 18, -12, clrText, 'Segoe UI Semibold');
  NewLabel(Body, 'PC name', 286, Y, 250, 18, -12, clrText, 'Segoe UI Semibold');
  FHelper := NewEdit(Body, 24, Y + 20, 250, AHelperName);
  FPcName := NewEdit(Body, 286, Y + 20, 250, APcName);
  Inc(Y, 58);
  NewLabel(Body, 'Customer / company', 24, Y, 250, 18, -12, clrText, 'Segoe UI Semibold');
  NewLabel(Body, 'Contact person', 286, Y, 250, 18, -12, clrText, 'Segoe UI Semibold');
  FCustomer := NewEdit(Body, 24, Y + 20, 250, '');
  FContact := NewEdit(Body, 286, Y + 20, 250, '');
  Inc(Y, 62);
  FBillable := TCheckBox.Create(Self);
  FBillable.Parent := Body;
  FBillable.Caption := 'Bill this session';
  FBillable.SetBounds(24, Y + 4, 200, 20);
  FBillable.Checked := True;
  FBillable.OnClick := BillableClick;
  NewLabel(Body, 'Minutes to bill', 286, Y + 6, 110, 18, -12, clrText, 'Segoe UI');
  FMinutes := NewEdit(Body, 396, Y + 1, 70, IntToStr(RoundedMinutes(FAsk.Seconds)));
  FMinutes.NumbersOnly := True;
  FMinutes.MaxLength := 5;
  Inc(Y, 40);
  NewLabel(Body, 'What was done', 24, Y, 512, 18, -12, clrText, 'Segoe UI Semibold');
  FText := TMemo.Create(Self);
  FText.Parent := Body;
  FText.SetBounds(24, Y + 22, 512, 156);
  FText.ScrollBars := ssVertical;
  FText.WordWrap := True;
  FText.MaxLength := MaxText;

  ThemeForm(Self);
  if APcName = '' then
    ActiveControl := FPcName
  else
    ActiveControl := FCustomer;
end;

procedure TReportForm.BillableClick(Sender: TObject);
begin
  FMinutes.Enabled := FBillable.Checked;
end;

procedure TReportForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Ctrl+Enter saves from anywhere (Enter in the description is a new line)
  if (Key = VK_RETURN) and (ssCtrl in Shift) then
  begin
    Key := 0;
    SaveClick(nil);
  end;
end;

/// The report as the server reads it: base64 of UTF-8 lines (LF):
///   R1, server ref or -, started, ended (Unix seconds, UTC), seconds,
///   helped ID, PC name, helper name, customer, contact, billable 0/1,
///   minutes to bill, then the description (may span lines)
function BuildPayload(const AAsk: TReportAsk; const APcName, AHelper, ACustomer,
  AContact: string; ABillable: Boolean; AMinutes: Integer; const AText: string): string;
var
  Text: string;
  B64: TBase64Encoding;
begin
  Text := string.Join(#10, ['R1', AAsk.Ref, IntToStr(DateTimeToUnix(AAsk.Started, False)),
    IntToStr(DateTimeToUnix(AAsk.Ended, False)), IntToStr(AAsk.Seconds), AAsk.HelpedID,
    OneLine(APcName), OneLine(AHelper), OneLine(ACustomer), OneLine(AContact),
    IntToStr(Ord(ABillable)), IntToStr(AMinutes),
    StringReplace(StringReplace(Copy(Trim(AText), 1, MaxText), #13#10, #10,
    [rfReplaceAll]), #13, #10, [rfReplaceAll])]);
  // One unbroken base64 string (the default encoder breaks lines)
  B64 := TBase64Encoding.Create(0);
  try
    Result := B64.EncodeBytesToString(TEncoding.UTF8.GetBytes(Text));
  finally
    B64.Free;
  end;
end;

procedure TReportForm.SaveClick(Sender: TObject);
var
  Payload: string;
  Minutes: Integer;
begin
  if (Trim(FCustomer.Text) = '') and (Trim(FText.Text) = '') then
  begin
    FStatus.Caption := 'Fill in at least the customer or what was done (or click Skip).';
    FStatus.Font.Color := ThemeInk(clrAmber);
    if FCustomer.CanFocus then
      FCustomer.SetFocus;
    Exit;
  end;
  Minutes := EnsureRange(StrToIntDef(Trim(FMinutes.Text), 0), 0, 99999);
  Payload := BuildPayload(FAsk, FPcName.Text, FHelper.Text, FCustomer.Text,
    FContact.Text, FBillable.Checked, Minutes, FText.Text);
  if (Length(Payload) + ChunkChars - 1) div ChunkChars > MaxChunks then
  begin
    FStatus.Caption := 'The description is too long for the server. Please make it ' +
      'a little shorter.';
    FStatus.Font.Color := ThemeInk(clrRed);
    Exit;
  end;
  if GQueue <> nil then
    GQueue.Add(Payload);
  Log('saved for ' + GroupID(FAsk.HelpedID));
  Close;
end;

procedure TReportForm.SkipClick(Sender: TObject);
begin
  Log('skipped for ' + GroupID(FAsk.HelpedID));
  Close;
end;

procedure ShowNextAsk; forward;

procedure TReportForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  Action := caFree;
  if GForm = Self then
    GForm := nil;
  // The next session waiting for its report, if any
  TThread.ForceQueue(nil,
    procedure
    begin
      ShowNextAsk;
    end);
end;

{ Entry points }

procedure ShowNextAsk;
var
  Ask: TReportAsk;
  Helper, PcName: string;
begin
  if (GForm <> nil) or (GAsks = nil) or (GAsks.Count = 0) or Application.Terminated then
    Exit;
  Ask := GAsks[0];
  GAsks.Delete(0);
  Helper := '';
  if Assigned(GHelperName) then
    Helper := GHelperName();
  PcName := '';
  if Assigned(GNameOf) then
    PcName := GNameOf(Ask.HelpedID);
  GForm := TReportForm.CreateReport(GOwner, Ask, Helper, PcName);
  GForm.Show;
end;

procedure QueueAsk(const AAsk: TReportAsk);
begin
  if GAsks = nil then
    Exit;
  // The same session asked twice (a lost answer): once is enough
  if (AAsk.Ref <> '-') and (GForm <> nil) and SameText(GForm.FAsk.Ref, AAsk.Ref) then
    Exit;
  GAsks.Add(AAsk);
  ShowNextAsk;
end;

procedure RememberWanted;
var
  Ini: TIniFile;
begin
  if GWanted or (GUserIni = '') then
    Exit;
  GWanted := True;
  try
    Ini := TIniFile.Create(GUserIni);
    try
      Ini.WriteInteger('Reports', 'Wanted', 1);
    finally
      Ini.Free;
    end;
  except
  end;
end;

procedure InitSessionReports(AOwner: TCustomForm; AClient: TReachClient;
  const AUserIni: string; const ALog: TReportLog; const ANameOf: TReportNameOf;
  const AHelperName: TReportHelperName);
var
  Ini: TIniFile;
begin
  GOwner := AOwner;
  GClient := AClient;
  GUserIni := AUserIni;
  GLog := ALog;
  GNameOf := ANameOf;
  GHelperName := AHelperName;
  if GAsks = nil then
    GAsks := TList<TReportAsk>.Create;
  try
    Ini := TIniFile.Create(AUserIni);
    try
      GWanted := Ini.ReadInteger('Reports', 'Wanted', 0) = 1;
    finally
      Ini.Free;
    end;
  except
    GWanted := False;
  end;
  if GQueue = nil then
    GQueue := TReportQueue.Create(IncludeTrailingPathDelimiter(
      ExtractFilePath(AUserIni)) + PendingFile);
end;

procedure DoneSessionReports;
begin
  GClient := nil;
  FreeAndNil(GQueue);
end;

procedure AskLocalReport(const AHelpedID: string; AStarted, AEnded: TDateTime);
var
  Ask: TReportAsk;
begin
  if not GWanted or (AHelpedID = '') then
    Exit;
  Ask.Ref := '-';
  Ask.Started := AStarted;
  Ask.Ended := AEnded;
  Ask.Seconds := Max(0, SecondsBetween(AEnded, AStarted));
  Ask.HelpedID := AHelpedID;
  if Ask.Seconds < 30 then
    Exit;  // as the server: a few seconds are not worth a report
  QueueAsk(Ask);
end;

function HandleSessionReportMessage(const AText: string): Boolean;
var
  P: TArray<string>;
  Ask: TReportAsk;
  T1, T2: Int64;
  MsgID, Code: string;
begin
  P := AText.Split([' ']);
  Result := (Length(P) >= 1) and ((P[0] = 'REPORTASK') or (P[0] = 'REPORT') or
    ((P[0] = 'ERR') and (Length(P) >= 2) and P[1].StartsWith('REPORT_')));
  if not Result then
    Exit;
  if P[0] = 'REPORTASK' then
  begin
    // REPORTASK <ref> <started> <ended> <seconds> <helped ID>
    if Length(P) < 6 then
      Exit;
    T1 := StrToInt64Def(P[2], 0);
    T2 := StrToInt64Def(P[3], 0);
    if (T1 <= 0) or (T2 < T1) then
      Exit;
    Ask.Ref := P[1];
    Ask.Started := UnixToDateTime(T1, False);
    Ask.Ended := UnixToDateTime(T2, False);
    Ask.Seconds := StrToIntDef(P[4], Integer(T2 - T1));
    Ask.HelpedID := P[5];
    // Not from inside the network event: show it once that has finished
    TThread.ForceQueue(nil,
      procedure
      begin
        RememberWanted;
        QueueAsk(Ask);
      end);
  end
  else if P[0] = 'REPORT' then
  begin
    // REPORT OK <msgid>
    if (Length(P) < 3) or (P[1] <> 'OK') then
      Exit;
    MsgID := P[2];
    TThread.ForceQueue(nil,
      procedure
      begin
        if GQueue <> nil then
          GQueue.Answered(True, MsgID, '');
      end);
  end
  else
  begin
    // ERR REPORT_<reason> (one report is sent at a time)
    Code := P[1];
    TThread.ForceQueue(nil,
      procedure
      begin
        if GQueue <> nil then
          GQueue.Answered(False, GQueue.CurrentID, Code);
      end);
  end;
end;

initialization

finalization
  FreeAndNil(GQueue);
  FreeAndNil(GAsks);

end.
