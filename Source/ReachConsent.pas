unit ReachConsent;

{ Windows the person being helped sees, plus the helper's license dialog.
  All are built in code, so they have no .dfm.

  - AskConsent: View only / Allow control / Deny, with the helper's name and
    the check number; no answer within 30 seconds counts as Deny, and Enter
    and Escape both mean Deny, so a stray key press never grants access.
  - TStopBar: always-on-top bar during a session with Pause and Stop. It
    starts in the middle of the screen; drag it anywhere, drag an edge to
    resize it.
  - AskLicense: the helper's license key (blank = the built-in free license). }

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.UITypes, Vcl.Graphics,
  Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls;

type
  TConsentAnswer = (caDeny, caViewOnly, caControl);

var
  /// The company name and logo (a file) of the Reach Out server, shown in the
  /// question to the person being helped; set by the main window.
  GBrandName: string;
  GBrandLogo: string;

type

  TStopBar = class(TForm)
  private
    FText: TLabel;
    FPause: TPanel;
    FStop: TPanel;
    FPaused: Boolean;
    FOnStop: TNotifyEvent;
    FOnPause: TNotifyEvent;
    procedure PauseClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure BarResize(Sender: TObject);
    /// Keep the bar visible when the main window (the app) is minimized
    procedure WMShowWindow(var Message: TWMShowWindow); message WM_SHOWWINDOW;
    /// Edges resize the bar, everywhere else drags it
    procedure WMNCHitTest(var Message: TWMNCHitTest); message WM_NCHITTEST;
    /// Double-clicking the bar must not maximise it
    procedure WMNCLButtonDblClk(var Message: TWMNCLButtonDblClk);
      message WM_NCLBUTTONDBLCLK;
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  public
    constructor CreateBar(const AText: string);
    procedure SetText(const AText: string);
    property Paused: Boolean read FPaused;
    /// The person clicked Stop.
    property OnStop: TNotifyEvent read FOnStop write FOnStop;
    /// Pause was switched on or off; read Paused.
    property OnPause: TNotifyEvent read FOnPause write FOnPause;
  end;

/// Asks the person at this PC whether the helper may see or control it.
function AskConsent(const AHelper, AAddress, ACheckNumber: string;
  APicture: TGraphic = nil): TConsentAnswer;

/// Asks the helper for a license key. Pre-fills AKey; leaving it blank means
/// the built-in free license. False when cancelled.
function AskLicense(var AKey: string): Boolean;

/// True when this Reach runs with administrator rights. Only then can the
/// helper's mouse and keyboard reach admin windows (Windows blocks input
/// from a normal program into elevated ones).
function IsProcessElevated: Boolean;

implementation

uses
  System.Math, System.Types, ReachTheme;

const
  // Light palette, same as the main window (TColor is $00BBGGRR)
  clrBack = $00FFFFFF;
  clrText = $0037291F;      // #1F2937
  clrMuted = $0080726B;     // #6B7280
  clrAccent = $00EB6325;    // #2563EB
  clrGreen = $004AA316;     // #16A34A
  clrRed = $002626DC;       // #DC2626
  clrAmber = $000677D9;     // #D97706
  clrSoft = $00F0EBE5;      // #E5EBF0
  ConsentSeconds = 30;

type
  TConsentForm = class(TForm)
  private
    FAnswer: TConsentAnswer;
    FLeft: Integer;
    FCountdown: TLabel;
    FTimer: TTimer;
    procedure Tick(Sender: TObject);
    procedure ButtonClick(Sender: TObject);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    function AddButton(const ACaption: string; AColor: TColor; ALeft: Integer;
      ATag: Integer): TPanel;
  public
    constructor CreateConsent(const AHelper, AAddress, ACheckNumber: string;
      APicture: TGraphic);
    property Answer: TConsentAnswer read FAnswer;
  end;

function NewLabel(AOwner: TWinControl; const ACaption: string; ALeft, ATop,
  AWidth: Integer; AHeight: Integer; AColor: TColor; const AFont: string): TLabel;
begin
  Result := TLabel.Create(AOwner);
  Result.Parent := AOwner;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.Transparent := True;
  Result.SetBounds(ALeft, ATop, AWidth, 20);
  Result.Font.Name := AFont;
  Result.Font.Height := AHeight;
  Result.Font.Color := AColor;
  Result.Caption := ACaption;
  Result.Height := Abs(AHeight) * 3 + 6;  // room for two lines
end;

{ TConsentForm }

constructor TConsentForm.CreateConsent(const AHelper, AAddress, ACheckNumber: string;
  APicture: TGraphic);
var
  Who: string;
  Lbl: TLabel;
  Img: TImage;
  TextW: Integer;
begin
  inherited CreateNew(nil);
  FAnswer := caDeny;
  FLeft := ConsentSeconds + 1;  // the first Tick below counts it down
  Caption := 'Reach Out - someone wants to help you';
  BorderStyle := bsDialog;
  BorderIcons := [];
  FormStyle := fsStayOnTop;
  Position := poScreenCenter;
  Color := clrBack;
  ClientWidth := 520;
  ClientHeight := 300;
  Font.Name := 'Segoe UI';
  Font.Height := -13;
  KeyPreview := True;

  if AHelper <> '' then
    Who := AHelper + ' (helper)'
  else
    Who := 'A helper';
  // The helper's profile picture, top right, so the person sees who it is
  TextW := 472;
  if (APicture <> nil) and not APicture.Empty then
  begin
    Img := TImage.Create(Self);
    Img.Parent := Self;
    Img.SetBounds(424, 16, 72, 72);
    Img.Proportional := True;
    Img.Stretch := True;
    Img.Center := True;
    Img.Picture.Assign(APicture);
    TextW := 388;
  end;
  NewLabel(Self, Who + ' wants to see your screen', 24, 20, TextW, -20, clrText,
    'Segoe UI Semibold');
  NewLabel(Self, 'Connecting from ' + AAddress, 24, 58, TextW, -12, clrMuted, 'Segoe UI');

  NewLabel(Self, 'CHECK NUMBER', 24, 92, 200, -11, clrMuted, 'Segoe UI Semibold');
  Lbl := NewLabel(Self, ACheckNumber, 24, 106, 220, -30, clrAccent, 'Segoe UI Semibold');
  Lbl.Height := 44;
  NewLabel(Self, 'Ask your helper to read out the number on their screen. Only ' +
    'allow access if it is exactly the same.', 250, 100, 246, -12, clrText, 'Segoe UI');

  AddButton('Deny', clrRed, 24, Ord(caDeny));
  AddButton('View only', clrAccent, 190, Ord(caViewOnly));
  AddButton('Allow control', clrGreen, 356, Ord(caControl));

  FCountdown := NewLabel(Self, '', 24, 262, 472, -12, clrMuted, 'Segoe UI');
  // The company behind this Reach Out server, so the person sees who helps
  if (GBrandName <> '') or ((GBrandLogo <> '') and FileExists(GBrandLogo)) then
  begin
    ClientHeight := 352;
    if GBrandName <> '' then
      Caption := GBrandName + ' - someone wants to help you';
    Lbl := NewLabel(Self, '', 24, 304, 472, -12, clrMuted, 'Segoe UI');
    if GBrandName <> '' then
      Lbl.Caption := 'Remote support by ' + GBrandName;
    if (GBrandLogo <> '') and FileExists(GBrandLogo) then
    begin
      Img := TImage.Create(Self);
      Img.Parent := Self;
      Img.SetBounds(24, 296, 40, 40);
      Img.Proportional := True;
      Img.Stretch := True;
      Img.Center := True;
      try
        Img.Picture.LoadFromFile(GBrandLogo);
        Lbl.Left := 74;
      except
        Img.Free;
      end;
    end;
    Lbl.Top := 308;
  end;
  FTimer := TTimer.Create(Self);
  FTimer.Interval := 1000;
  FTimer.OnTimer := Tick;
  Tick(nil);
  OnKeyDown := FormKeyDown;
  ThemeForm(Self);
end;

function TConsentForm.AddButton(const ACaption: string; AColor: TColor;
  ALeft: Integer; ATag: Integer): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := Self;
  Result.SetBounds(ALeft, 196, 140, 48);
  Result.BevelOuter := bvNone;
  Result.ParentBackground := False;
  Result.Color := AColor;
  Result.Caption := ACaption;
  Result.Font.Name := 'Segoe UI Semibold';
  Result.Font.Height := -15;
  Result.Font.Color := clWhite;
  Result.Cursor := crHandPoint;
  Result.Tag := ATag;
  Result.OnClick := ButtonClick;
end;

procedure TConsentForm.ButtonClick(Sender: TObject);
begin
  FAnswer := TConsentAnswer((Sender as TPanel).Tag);
  FTimer.Enabled := False;
  ModalResult := mrOk;
end;

procedure TConsentForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  // Enter and Escape never grant access
  if (Key = VK_RETURN) or (Key = VK_ESCAPE) then
  begin
    Key := 0;
    FAnswer := caDeny;
    FTimer.Enabled := False;
    ModalResult := mrCancel;
  end;
end;

procedure TConsentForm.Tick(Sender: TObject);
begin
  Dec(FLeft);
  if FLeft <= 0 then
  begin
    FAnswer := caDeny;
    FTimer.Enabled := False;
    ModalResult := mrCancel;
    Exit;
  end;
  FCountdown.Caption := Format('No answer in %d seconds counts as Deny. Enter and ' +
    'Escape also mean Deny.', [FLeft]);
end;

function AskConsent(const AHelper, AAddress, ACheckNumber: string;
  APicture: TGraphic): TConsentAnswer;
var
  Form: TConsentForm;
begin
  Form := TConsentForm.CreateConsent(AHelper, AAddress, ACheckNumber, APicture);
  try
    Form.ShowModal;
    Result := Form.Answer;
  finally
    Form.Free;
  end;
end;

{ TStopBar }

constructor TStopBar.CreateBar(const AText: string);
var
  Work: TRect;
begin
  inherited CreateNew(nil);
  BorderStyle := bsNone;
  FormStyle := fsStayOnTop;
  Color := clrRed;
  Width := 560;
  Height := 44;
  Constraints.MinWidth := 380;
  Constraints.MinHeight := 36;
  Font.Name := 'Segoe UI';
  Font.Height := -13;
  // Middle of the main screen; the person can drag it anywhere from there
  Work := Screen.PrimaryMonitor.WorkareaRect;
  Left := Work.Left + (Work.Width - Width) div 2;
  Top := Work.Top + (Work.Height - Height) div 2;

  FText := TLabel.Create(Self);
  FText.Parent := Self;
  FText.AutoSize := False;
  FText.Transparent := True;
  FText.WordWrap := True;
  FText.Layout := tlCenter;
  FText.Font.Color := clWhite;
  FText.Font.Name := 'Segoe UI Semibold';
  FText.Font.Height := -13;
  FText.Caption := AText;

  FPause := TPanel.Create(Self);
  FPause.Parent := Self;
  FPause.SetBounds(352, 8, 96, 28);
  FPause.BevelOuter := bvNone;
  FPause.ParentBackground := False;
  FPause.Color := clrSoft;
  FPause.Font.Color := clrText;
  FPause.Font.Name := 'Segoe UI Semibold';
  FPause.Caption := 'Pause';
  FPause.Cursor := crHandPoint;
  FPause.OnClick := PauseClick;

  FStop := TPanel.Create(Self);
  FStop.Parent := Self;
  FStop.SetBounds(456, 8, 96, 28);
  FStop.BevelOuter := bvNone;
  FStop.ParentBackground := False;
  FStop.Color := clWhite;
  FStop.Font.Color := clrRed;
  FStop.Font.Name := 'Segoe UI Semibold';
  FStop.Caption := 'Stop';
  FStop.Cursor := crHandPoint;
  FStop.OnClick := StopClick;

  OnResize := BarResize;
  BarResize(nil);
  ThemeForm(Self);  // keeps its red and its buttons out of the VCL style
end;

procedure TStopBar.BarResize(Sender: TObject);
const
  Gap = 8;
  ButtonW = 96;
  ButtonH = 28;
var
  Y: Integer;
begin
  // Buttons stay at the right, vertically centred; the text takes the rest
  Y := (ClientHeight - ButtonH) div 2;
  FStop.SetBounds(ClientWidth - Gap - ButtonW, Y, ButtonW, ButtonH);
  FPause.SetBounds(FStop.Left - Gap - ButtonW, Y, ButtonW, ButtonH);
  FText.SetBounds(14, 4, Max(FPause.Left - 14 - Gap, 20), Max(ClientHeight - 8, 10));
end;

procedure TStopBar.WMNCHitTest(var Message: TWMNCHitTest);
const
  Grip = 6;  // pixels along each edge that resize
var
  P: TPoint;
  L, R, T, B: Boolean;
begin
  inherited;
  if Message.Result <> HTCLIENT then
    Exit;
  P := ScreenToClient(Point(Message.XPos, Message.YPos));
  L := P.X < Grip;
  R := P.X >= ClientWidth - Grip;
  T := P.Y < Grip;
  B := P.Y >= ClientHeight - Grip;
  if T and L then
    Message.Result := HTTOPLEFT
  else if T and R then
    Message.Result := HTTOPRIGHT
  else if B and L then
    Message.Result := HTBOTTOMLEFT
  else if B and R then
    Message.Result := HTBOTTOMRIGHT
  else if L then
    Message.Result := HTLEFT
  else if R then
    Message.Result := HTRIGHT
  else if T then
    Message.Result := HTTOP
  else if B then
    Message.Result := HTBOTTOM
  else
    Message.Result := HTCAPTION;  // drag the bar by any free spot
end;

procedure TStopBar.WMNCLButtonDblClk(var Message: TWMNCLButtonDblClk);
begin
  Message.Result := 0;
end;

procedure TStopBar.CreateParams(var Params: TCreateParams);
begin
  inherited;
  // A tool window: no taskbar button. WS_EX_NOACTIVATE means it never takes the
  // focus, so it cannot get into a focus/z-order fight with an elevated window
  // (an admin Command Prompt). That fight could hang the app when the person
  // opened an admin window during a session. Clicks on Pause/Stop still work.
  Params.ExStyle := Params.ExStyle or WS_EX_TOOLWINDOW or WS_EX_TOPMOST or
    WS_EX_NOACTIVATE;
end;

procedure TStopBar.WMShowWindow(var Message: TWMShowWindow);
begin
  // When the main Reach window minimizes, Windows tells its owned windows to hide
  // (SW_PARENTCLOSING). The Stop bar must stay up for the whole session, so
  // ignore that one case; everything else behaves normally. (Reparenting the bar
  // to the desktop did this too but could freeze the app on minimize.)
  if (not Message.Show) and (Message.Status = SW_PARENTCLOSING) then
    Exit;
  inherited;
end;

procedure TStopBar.SetText(const AText: string);
begin
  FText.Caption := AText;
end;

procedure TStopBar.PauseClick(Sender: TObject);
begin
  FPaused := not FPaused;
  if FPaused then
  begin
    FPause.Caption := 'Resume';
    Color := clrAmber;
  end
  else
  begin
    FPause.Caption := 'Pause';
    Color := clrRed;
  end;
  if Assigned(FOnPause) then
    FOnPause(Self);
end;

procedure TStopBar.StopClick(Sender: TObject);
begin
  if Assigned(FOnStop) then
    FOnStop(Self);
end;

function IsProcessElevated: Boolean;
var
  Token: THandle;
  Elevation: DWORD;
  Len: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_QUERY, Token) then
    Exit;
  try
    Elevation := 0;
    if GetTokenInformation(Token, TokenElevation, @Elevation, SizeOf(Elevation), Len) then
      Result := Elevation <> 0;
  finally
    CloseHandle(Token);
  end;
end;

{ License }

function AskLicense(var AKey: string): Boolean;
var
  Dlg: TForm;
  KeyEdit: TEdit;
  OK, Cancel: TButton;
begin
  Result := False;
  Dlg := TForm.CreateNew(nil);
  try
    Dlg.Caption := 'Reach Out license';
    Dlg.BorderStyle := bsDialog;
    Dlg.Position := poScreenCenter;
    Dlg.Color := clrBack;
    Dlg.Font.Name := 'Segoe UI';
    Dlg.Font.Height := -13;
    Dlg.ClientWidth := 380;
    Dlg.ClientHeight := 210;

    NewLabel(Dlg, 'Reach Out works for free out of the box. Leave this blank to use ' +
      'the built-in free license.', 20, 12, 340, -12, clrMuted, 'Segoe UI');
    NewLabel(Dlg, 'Paste a license key to unlock a paid plan:', 20, 58, 340, -12,
      clrText, 'Segoe UI');
    KeyEdit := TEdit.Create(Dlg);
    KeyEdit.Parent := Dlg;
    KeyEdit.SetBounds(20, 80, 340, 25);
    KeyEdit.Text := AKey;
    NewLabel(Dlg, 'A paid key looks like REACH1-XXXXX-XXXXX-... The server checks ' +
      'it; if it is not accepted, Reach Out keeps using the free license.',
      20, 114, 340, -12, clrMuted, 'Segoe UI');

    OK := TButton.Create(Dlg);
    OK.Parent := Dlg;
    OK.Caption := 'Apply';
    OK.Default := True;
    OK.ModalResult := mrOk;
    OK.SetBounds(190, 168, 82, 28);
    Cancel := TButton.Create(Dlg);
    Cancel.Parent := Dlg;
    Cancel.Caption := 'Cancel';
    Cancel.Cancel := True;
    Cancel.ModalResult := mrCancel;
    Cancel.SetBounds(278, 168, 82, 28);

    Dlg.ActiveControl := KeyEdit;
    ThemeForm(Dlg);
    if Dlg.ShowModal = mrOk then
    begin
      AKey := Trim(KeyEdit.Text);
      Result := True;
    end;
  finally
    Dlg.Free;
  end;
end;

end.
