unit ReachFeedback;

{ Help > Request a feature: a short message to the makers of Reach Out (an
  idea, a problem, praise or anything else), with an e-mail address only if
  the person wants an answer. Nothing else goes with it: not this PC's ID,
  not its name, nothing from the screen. The relay e-mails it on and does not
  add the sender's ID or IP address either. Where it goes is up to the relay:
  Reach Out's own server sends it to the makers, a company's own Reach Out
  server to the address its administrator set (by default the people who run
  that server), so the window says which of the two it is.

  The message travels over Reach Out's encrypted connection to the relay, in
  parts that each fit in one datagram:
    FEEDBACK <msgid> <part> <total> <base64>
  (msgid 8 hex digits, at most 8 parts of 800 base64 characters; the joined
  base64 is UTF-8 text: kind, reply address, Reach Out build, then the
  message). The relay answers FEEDBACK OK <msgid> once the e-mail is sent, or
  ERR FEEDBACK_<reason>. Parts are sent again after 6 and 15 seconds when no
  answer came; without an answer in 30 seconds the person is told.

  Nothing here waits on the network: the main window passes every server
  answer to HandleFeedbackReply first, which handles the feedback answers
  after the network event has finished. }

interface

uses
  System.Classes, ReachNet;

/// Shows the feedback window (modal). AClient sends the message; ABuild is
/// Reach Out's build number, sent along so a problem can be placed.
procedure AskFeedback(AOwner: TComponent; AClient: TReachClient; const ABuild: string);

/// The main window calls this first with every answer from the server (its
/// OnRegister handler). True = it was an answer to feedback and is handled.
function HandleFeedbackReply(const AText: string): Boolean;

implementation

uses
  Winapi.Windows, System.SysUtils, System.UITypes, System.Math, System.NetEncoding,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs,
  ReachCrypto, ReachTheme, ReachUi;

const
  MaxMessageChars = 4000;
  MaxEmailChars = 254;
  ChunkChars = 800;
  MaxChunks = 8;
  AnswerTimeoutMs = 30000;
  FirstResendMs = 6000;
  SecondResendMs = 15000;
  // Colours as in the other windows (TColor is $00BBGGRR)
  clrBack = $00FFFFFF;
  clrText = $0037291F;      // #1F2937
  clrMuted = $0080726B;     // #6B7280
  clrAccent = $00EB6325;    // #2563EB
  clrGreen = $004AA316;     // #16A34A
  clrRed = $002626DC;       // #DC2626
  clrAmber = $000677D9;     // #D97706
  clrSoft = $00F6F1EE;      // #EEF1F6, the main window's background
  KindCaptions: array[0..3] of string = ('Idea', 'Problem', 'Praise', 'Other');
  KindHints: array[0..3] of string = ('An idea or a wish for Reach Out',
    'Something that does not work as it should', 'Something you like',
    'Anything else');
  KindCodes: array[0..3] of string = ('idea', 'problem', 'praise', 'other');
  // Reach Out's own server: feedback there goes to the makers
  MakersDomain = 'arnoldit.nl';

type
  TFeedbackForm = class(TForm)
  private
    FClient: TReachClient;
    FBuild: string;
    FKind: Integer;
    FKindSwitch: TUiSegmented;  // Idea | Problem | Praise | Other
    FBody: TPanel;
    FDone: TPanel;
    FMessage: TMemo;
    FCounter: TLabel;
    FEmail: TEdit;
    FStatus: TLabel;
    FSend: TButton;
    FClose: TButton;
    procedure KindChange(Sender: TObject);
    procedure MessageChange(Sender: TObject);
    procedure SendClick(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure SetStatus(const AText: string; AColor: TColor);
  public
    constructor CreateFeedback(AOwner: TComponent; AClient: TReachClient;
      const ABuild: string);
    destructor Destroy; override;
    /// The relay sent the e-mail.
    procedure Delivered;
    /// It did not; AReason says why in plain words.
    procedure NotDelivered(const AReason: string);
  end;

  /// Sends one message and waits for its answer. Lives as long as the program,
  /// so an answer that comes after the window was closed is still shown.
  TFeedbackSender = class
  private
    FTimer: TTimer;
    FClient: TReachClient;      // not owned
    FMsgID: string;             // '' = nothing waiting
    FParts: TArray<string>;
    FStarted: UInt64;
    FResends: Integer;
    procedure TimerTick(Sender: TObject);
    procedure SendAll;
  public
    constructor Create;
    destructor Destroy; override;
    function Start(AClient: TReachClient; const APayload: string;
      out AError: string): Boolean;
    procedure Finish(AOK: Boolean; const AReason: string);
    function Busy: Boolean;
    property MsgID: string read FMsgID;
  end;

var
  GForm: TFeedbackForm;      // the open window, nil when none
  GSender: TFeedbackSender;  // made on first use, freed at the end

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

function LooksLikeEmail(const AText: string): Boolean;
var
  At, Dot, I: Integer;
begin
  // A plain check: something@something.something, no spaces or brackets
  Result := False;
  if (Length(AText) < 5) or (Length(AText) > MaxEmailChars) then
    Exit;
  for I := 1 to Length(AText) do
    if (AText[I] <= ' ') or CharInSet(AText[I], ['<', '>', '(', ')', ',', ';', ':',
      '\', '"', '[', ']']) then
      Exit;
  At := Pos('@', AText);
  if (At < 2) or (Pos('@', AText, At + 1) > 0) then
    Exit;
  Dot := LastDelimiter('.', AText);
  Result := (Dot > At + 1) and (Dot < Length(AText));
end;

/// True on Reach Out's own server, where feedback goes to the makers of Reach
/// Out; elsewhere (a company's own Reach Out server) it goes where that
/// server's administrator set it.
function OnMakersServer(AClient: TReachClient): Boolean;
var
  Host: string;
begin
  Result := False;
  if AClient = nil then
    Exit;
  Host := LowerCase(Trim(AClient.RelayHost));
  Result := (Host = MakersDomain) or Host.EndsWith('.' + MakersDomain);
end;

function ReasonText(const ACode: string): string;
begin
  if ACode = 'FEEDBACK_RATE' then
    Result := 'You have sent several messages in the last hour. Please try again later.'
  else if ACode = 'FEEDBACK_SIZE' then
    Result := 'The message is too long for the server. Please make it shorter.'
  else if ACode = 'FEEDBACK_MAIL' then
    Result := 'This Reach Out server cannot send e-mail yet, so the message could not ' +
      'be delivered. Its administrator can set up e-mail in the Reach Out Relay Manager.'
  else
    Result := 'The server could not deliver the message (' + ACode + ').';
end;

{ TFeedbackSender }

constructor TFeedbackSender.Create;
begin
  inherited Create;
  FTimer := TTimer.Create(nil);
  FTimer.Enabled := False;
  FTimer.Interval := 500;
  FTimer.OnTimer := TimerTick;
end;

destructor TFeedbackSender.Destroy;
begin
  FTimer.Free;
  inherited;
end;

function TFeedbackSender.Busy: Boolean;
begin
  Result := FMsgID <> '';
end;

function TFeedbackSender.Start(AClient: TReachClient; const APayload: string;
  out AError: string): Boolean;
var
  B64: TBase64Encoding;
  Text: string;
  N, I: Integer;
begin
  Result := False;
  AError := '';
  if Busy then
  begin
    AError := 'The last message is still on its way. Please wait a moment.';
    Exit;
  end;
  if (AClient = nil) or not AClient.RelaySecure then
  begin
    AError := 'Reach Out is not connected to the server right now. Try again in a ' +
      'moment.';
    Exit;
  end;
  // One unbroken base64 string (the default encoder breaks lines)
  B64 := TBase64Encoding.Create(0);
  try
    Text := B64.EncodeBytesToString(TEncoding.UTF8.GetBytes(APayload));
  finally
    B64.Free;
  end;
  N := (Length(Text) + ChunkChars - 1) div ChunkChars;
  if (N < 1) or (N > MaxChunks) then
  begin
    AError := 'The message is too long to send. Please make it a little shorter.';
    Exit;
  end;
  SetLength(FParts, N);
  for I := 0 to N - 1 do
    FParts[I] := Copy(Text, I * ChunkChars + 1, ChunkChars);
  FClient := AClient;
  FMsgID := LowerCase(BytesToHex(RandomBytes(4)));
  FStarted := TThread.GetTickCount64;
  FResends := 0;
  SendAll;
  FTimer.Enabled := True;
  Result := True;
end;

procedure TFeedbackSender.SendAll;
var
  I: Integer;
begin
  if (FClient = nil) or (FMsgID = '') then
    Exit;
  for I := 0 to High(FParts) do
    FClient.SendBookCommand(Format('FEEDBACK %s %d %d %s',
      [FMsgID, I, Length(FParts), FParts[I]]));
end;

procedure TFeedbackSender.TimerTick(Sender: TObject);
var
  Elapsed: UInt64;
begin
  if (FMsgID = '') or Application.Terminated then
  begin
    // Nothing waiting, or Reach Out is closing (the client may be gone)
    FTimer.Enabled := False;
    if Application.Terminated then
    begin
      FMsgID := '';
      FClient := nil;
    end;
    Exit;
  end;
  Elapsed := TThread.GetTickCount64 - FStarted;
  if Elapsed >= AnswerTimeoutMs then
  begin
    Finish(False, 'The server did not answer within 30 seconds, so the message may ' +
      'not have arrived. Please try again later.');
    Exit;
  end;
  // Parts can get lost on the way: send them again (the relay puts them
  // together by msgid, a part that arrives twice does no harm)
  if ((FResends = 0) and (Elapsed >= FirstResendMs)) or
     ((FResends = 1) and (Elapsed >= SecondResendMs)) then
  begin
    Inc(FResends);
    if (FClient <> nil) and FClient.RelaySecure then
      SendAll;
  end;
end;

procedure TFeedbackSender.Finish(AOK: Boolean; const AReason: string);
var
  WasWaiting: Boolean;
begin
  FTimer.Enabled := False;
  WasWaiting := FMsgID <> '';
  FMsgID := '';
  FParts := nil;
  FClient := nil;
  if not WasWaiting or Application.Terminated then
    Exit;
  if GForm <> nil then
  begin
    if AOK then
      GForm.Delivered
    else
      GForm.NotDelivered(AReason);
  end
  else if AOK then
    MessageDlg('Thank you, your message has been delivered.', mtInformation, [mbOK], 0)
  else
    MessageDlg('Your message could not be delivered.' + sLineBreak + sLineBreak +
      AReason, mtWarning, [mbOK], 0);
end;

{ TFeedbackForm }

constructor TFeedbackForm.CreateFeedback(AOwner: TComponent; AClient: TReachClient;
  const ABuild: string);
var
  Footer, Note: TPanel;
  Lbl: TLabel;
  I, Y: Integer;
  Makers: Boolean;
  Readers, Intro, Thanks: string;
begin
  inherited CreateNew(AOwner);
  FClient := AClient;
  FBuild := ABuild;
  FKind := 0;
  // Who reads it, in plain words (see OnMakersServer)
  Makers := OnMakersServer(AClient);
  if Makers then
    Readers := 'the people who make Reach Out'
  else
    Readers := 'the people who run this Reach Out server';
  Intro := 'An idea, a problem, praise or anything else: it goes straight to ' +
    Readers + ', and every message is read.';
  Thanks := 'Your message has been delivered to ' + Readers + '. If you left your ' +
    'e-mail address, you may get an answer there.';
  Caption := 'Reach Out - Request a feature';
  ShowHint := True;  // each kind of message says what it is for
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  if AOwner is TCustomForm then
    Position := poOwnerFormCenter
  else
    Position := poScreenCenter;
  Color := clrBack;
  Font.Name := 'Segoe UI';
  Font.Height := -13;
  ClientWidth := 540;
  ClientHeight := 600;
  KeyPreview := True;
  OnKeyDown := FormKeyDown;

  // Bottom: what is going on, and the buttons
  Footer := NewPanel(Self, clrBack);
  Footer.Align := alBottom;
  Footer.Height := 64;
  FStatus := NewLabel(Footer, '', 24, 10, 280, 44, -12, clrMuted, 'Segoe UI');
  FClose := TButton.Create(Self);
  FClose.Parent := Footer;
  FClose.Caption := 'Cancel';
  FClose.Cancel := True;
  FClose.ModalResult := mrCancel;
  FClose.SetBounds(540 - 24 - 96, 16, 96, 32);
  FSend := TButton.Create(Self);
  FSend.Parent := Footer;
  FSend.Caption := 'Send';
  FSend.Default := True;
  FSend.OnClick := SendClick;
  FSend.SetBounds(FClose.Left - 8 - 110, 16, 110, 32);

  // The form itself
  FBody := NewPanel(Self, clrBack);
  FBody.Align := alClient;
  NewLabel(FBody, 'Tell us what you think', 24, 18, 492, 30, -21, clrText,
    'Segoe UI Semibold');
  NewLabel(FBody, Intro, 24, 50, 492, 36, -12, clrMuted, 'Segoe UI');

  // The kind of message: one row of choices, as the main window's day /
  // night switch (Left and Right choose from the keyboard)
  NewLabel(FBody, 'What is it about?', 24, 96, 300, 18, -12, clrText, 'Segoe UI Semibold');
  FKindSwitch := TUiSegmented.Create(Self);
  FKindSwitch.Parent := FBody;
  FKindSwitch.SetBounds(24, 118, 440, 36);
  for I := 0 to High(KindCaptions) do
    FKindSwitch.AddItem('', '', KindCaptions[I], KindHints[I], clNone);
  FKindSwitch.ItemIndex := 0;
  FKindSwitch.OnChange := KindChange;

  Y := 170;
  NewLabel(FBody, 'Your message', 24, Y, 300, 18, -12, clrText, 'Segoe UI Semibold');
  FCounter := NewLabel(FBody, '', 316, Y, 200, 18, -12, clrMuted, 'Segoe UI');
  FCounter.Alignment := taRightJustify;
  FMessage := TMemo.Create(Self);
  FMessage.Parent := FBody;
  FMessage.SetBounds(24, Y + 22, 492, 160);
  FMessage.ScrollBars := ssVertical;
  FMessage.WordWrap := True;
  FMessage.MaxLength := MaxMessageChars;
  FMessage.OnChange := MessageChange;

  Y := Y + 196;
  NewLabel(FBody, 'Your e-mail address (optional)', 24, Y, 492, 18, -12, clrText,
    'Segoe UI Semibold');
  NewLabel(FBody, 'Only if you would like an answer. Leave it empty to stay anonymous.',
    24, Y + 19, 492, 18, -12, clrMuted, 'Segoe UI');
  FEmail := TEdit.Create(Self);
  FEmail.Parent := FBody;
  FEmail.SetBounds(24, Y + 42, 492, 27);
  FEmail.MaxLength := MaxEmailChars;

  // What is and is not sent, in plain words
  Note := NewPanel(FBody, clrSoft);
  Note.SetBounds(24, Y + 82, 492, 70);
  Lbl := NewLabel(Note, 'Sent with your message: what it is about, your text, the ' +
    'e-mail address if you fill it in, and the Reach Out build number. Not sent: your ' +
    'Reach Out ID, the name of this PC, your IP address or anything from your screen.',
    12, 8, 468, 56, -12, clrMuted, 'Segoe UI');
  Lbl.Transparent := True;

  // Shown once the message is delivered
  FDone := NewPanel(Self, clrBack);
  FDone.Align := alClient;
  FDone.Visible := False;
  Lbl := NewLabel(FDone, 'Thank you!', 24, 150, 492, 40, -28, clrGreen,
    'Segoe UI Semibold');
  Lbl.Alignment := taCenter;
  Lbl := NewLabel(FDone, Thanks, 54, 200, 432, 60, -13, clrText, 'Segoe UI');
  Lbl.Alignment := taCenter;

  ThemeForm(Self);
  MessageChange(nil);
  ActiveControl := FMessage;
end;

destructor TFeedbackForm.Destroy;
begin
  if GForm = Self then
    GForm := nil;
  inherited;
end;

procedure TFeedbackForm.KindChange(Sender: TObject);
begin
  FKind := EnsureRange(FKindSwitch.ItemIndex, 0, High(KindCodes));
end;

procedure TFeedbackForm.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  // Ctrl+Enter sends from anywhere
  if (Key = VK_RETURN) and (ssCtrl in Shift) and FSend.Visible and FSend.Enabled then
  begin
    Key := 0;
    SendClick(nil);
  end;
end;

procedure TFeedbackForm.MessageChange(Sender: TObject);
var
  N: Integer;
begin
  N := Length(FMessage.Text);
  FCounter.Caption := Format('%d / %d', [N, MaxMessageChars]);
  if N > MaxMessageChars - 200 then
    FCounter.Font.Color := ThemeInk(clrAmber)
  else
    FCounter.Font.Color := ThemeInk(clrMuted);
end;

procedure TFeedbackForm.SetStatus(const AText: string; AColor: TColor);
begin
  FStatus.Caption := AText;
  FStatus.Font.Color := ThemeInk(AColor);
end;

procedure TFeedbackForm.SendClick(Sender: TObject);
var
  Msg, Mail, Payload, Err: string;
begin
  if (GSender <> nil) and GSender.Busy then
  begin
    SetStatus('Still sending the last message...', clrMuted);
    Exit;
  end;
  // One line break style, no blank ends
  Msg := StringReplace(FMessage.Text, #13#10, #10, [rfReplaceAll]);
  Msg := Trim(StringReplace(Msg, #13, #10, [rfReplaceAll]));
  if Length(Msg) < 3 then
  begin
    SetStatus('Please write a few words first.', clrAmber);
    if FMessage.CanFocus then
      FMessage.SetFocus;
    Exit;
  end;
  if Length(Msg) > MaxMessageChars then
    Msg := Copy(Msg, 1, MaxMessageChars);
  Mail := Trim(FEmail.Text);
  if (Mail <> '') and not LooksLikeEmail(Mail) then
  begin
    SetStatus('That e-mail address does not look right. Leave it empty to stay ' +
      'anonymous.', clrAmber);
    if FEmail.CanFocus then
      FEmail.SetFocus;
    Exit;
  end;
  // Line 1 kind, line 2 reply address, line 3 build, then the message
  Payload := KindCodes[FKind] + #10 + Mail + #10 + FBuild + #10 + Msg;
  if GSender = nil then
    GSender := TFeedbackSender.Create;
  if not GSender.Start(FClient, Payload, Err) then
  begin
    SetStatus(Err, clrRed);
    Exit;
  end;
  FSend.Enabled := False;
  SetStatus('Sending...', clrMuted);
end;

procedure TFeedbackForm.Delivered;
begin
  FBody.Visible := False;
  FDone.Visible := True;
  FSend.Visible := False;
  FClose.Caption := 'Close';
  FClose.Default := True;
  SetStatus('', clrMuted);
  if FClose.CanFocus then
    FClose.SetFocus;
end;

procedure TFeedbackForm.NotDelivered(const AReason: string);
begin
  FSend.Enabled := True;
  SetStatus(AReason, clrRed);
end;

{ Entry points }

procedure AskFeedback(AOwner: TComponent; AClient: TReachClient; const ABuild: string);
var
  Form: TFeedbackForm;
begin
  if GForm <> nil then
  begin
    GForm.BringToFront;
    Exit;
  end;
  Form := TFeedbackForm.CreateFeedback(AOwner, AClient, ABuild);
  try
    GForm := Form;
    Form.ShowModal;
  finally
    GForm := nil;
    Form.Free;
  end;
end;

function HandleFeedbackReply(const AText: string): Boolean;
var
  P: TArray<string>;
  OK: Boolean;
  Reason, ID: string;
begin
  P := AText.Split([' ']);
  Result := (Length(P) >= 1) and ((P[0] = 'FEEDBACK') or
    ((P[0] = 'ERR') and (Length(P) >= 2) and P[1].StartsWith('FEEDBACK')));
  if not Result then
    Exit;
  if (GSender = nil) or not GSender.Busy then
    Exit;  // nothing waiting: an answer to an earlier message
  if P[0] = 'FEEDBACK' then
  begin
    // FEEDBACK OK <msgid>
    if (Length(P) < 3) or (P[1] <> 'OK') or not SameText(P[2], GSender.MsgID) then
      Exit;
    OK := True;
    Reason := '';
  end
  else
  begin
    // ERR FEEDBACK_<reason> (no msgid: one message is sent at a time)
    OK := False;
    Reason := ReasonText(P[1]);
  end;
  ID := GSender.MsgID;
  // Not from inside the network event: show it once that has finished
  TThread.ForceQueue(nil,
    procedure
    begin
      if (GSender <> nil) and GSender.Busy and SameText(GSender.MsgID, ID) then
        GSender.Finish(OK, Reason);
    end);
end;

initialization

finalization
  FreeAndNil(GSender);

end.
