unit ReachSyncDialog;

{ "Sync with my other PCs": keeps the list of saved PCs (with their names) the
  same on all of the helper's own PCs. The window says how sync stands, turns
  it on or off, and pairs another PC:
  - Add another PC: shows a short code (XXXX-XXXX, valid 10 minutes);
  - Join with a code: on the other PC, type that code.
  The long sync code of older Reach Out versions still works (a link at the
  bottom). It also explains, in plain words, what sync does and when the
  server only syncs with a paid (Pro) license.

  All the work is done by TBookSync (ReachBook); this window only calls it and
  shows its state, which a timer reads twice a second, so nothing here ever
  waits on the network. }

interface

uses
  System.Classes, ReachBook;

/// Shows the sync window (modal). Afterwards ABook.StatusText tells the new state.
procedure ShowSyncDialog(AOwner: TComponent; ABook: TBookSync);

implementation

uses
  Winapi.Windows, System.SysUtils, System.UITypes, System.Math, Vcl.Graphics,
  Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs, Vcl.Clipbrd,
  ReachTheme;

const
  // Colours as in the other windows (TColor is $00BBGGRR)
  clrBack = $00FFFFFF;
  clrText = $0037291F;      // #1F2937
  clrMuted = $0080726B;     // #6B7280
  clrAccent = $00EB6325;    // #2563EB
  clrGreen = $004AA316;     // #16A34A
  clrRed = $002626DC;       // #DC2626
  clrAmber = $000677D9;     // #D97706
  clrGrey = $00AFA39C;      // #9CA3AF
  clrSoft = $00F6F1EE;      // #EEF1F6, the main window's background

type
  TSyncMode = (smNone, smAdd, smJoin);

  TSyncForm = class(TForm)
  private
    FBook: TBookSync;
    FMode: TSyncMode;
    FTimer: TTimer;
    FDot: TShape;
    FStatus: TLabel;
    FDetail: TLabel;
    FBtnOn: TButton;
    FBtnAdd: TButton;
    FBtnJoin: TButton;
    FBtnOff: TButton;
    // Add another PC
    FAddPanel: TPanel;
    FCode: TLabel;
    FCountdown: TLabel;
    FAddStatus: TLabel;
    FBtnCopy: TButton;
    FBtnNewCode: TButton;
    // Join with a code
    FJoinPanel: TPanel;
    FCodeEdit: TEdit;
    FBtnJoinGo: TButton;
    FJoinStatus: TLabel;
    FLongCode: TLabel;
    procedure TurnOnClick(Sender: TObject);
    procedure TurnOffClick(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure JoinClick(Sender: TObject);
    procedure JoinGoClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure LongCodeClick(Sender: TObject);
    procedure CodeEditKeyPress(Sender: TObject; var Key: Char);
    procedure TimerTick(Sender: TObject);
    procedure RefreshState;
    procedure PlaceButtons;
    procedure SetInk(ALabel: TLabel; AColor: TColor);
  public
    constructor CreateSync(AOwner: TComponent; ABook: TBookSync);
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

function NewButton(AParent: TWinControl; const ACaption: string; AWidth: Integer;
  AClick: TNotifyEvent): TButton;
begin
  Result := TButton.Create(AParent);
  Result.Parent := AParent;
  Result.Caption := ACaption;
  Result.SetBounds(0, 0, AWidth, 32);
  Result.OnClick := AClick;
end;

{ TSyncForm }

constructor TSyncForm.CreateSync(AOwner: TComponent; ABook: TBookSync);
var
  Card: TPanel;
  BtnClose: TButton;
begin
  inherited CreateNew(AOwner);
  FBook := ABook;
  Caption := 'Reach Out - Sync saved PCs';
  BorderStyle := bsDialog;
  BorderIcons := [biSystemMenu];
  if AOwner is TCustomForm then
    Position := poOwnerFormCenter
  else
    Position := poScreenCenter;
  Color := clrBack;
  Font.Name := 'Segoe UI';
  Font.Height := -13;
  ClientWidth := 560;
  ClientHeight := 600;

  NewLabel(Self, 'Sync with my other PCs', 24, 18, 512, 30, -21, clrText,
    'Segoe UI Semibold');
  NewLabel(Self, 'Keep your saved PCs, with their names, the same on all your own PCs.',
    24, 52, 512, 20, -12, clrMuted, 'Segoe UI');

  // How it stands now
  Card := NewPanel(Self, clrSoft);
  Card.SetBounds(24, 84, 512, 78);
  FDot := TShape.Create(Self);
  FDot.Parent := Card;
  FDot.Shape := stCircle;
  FDot.SetBounds(16, 17, 12, 12);
  FDot.Pen.Style := psClear;
  FDot.Brush.Color := clrGrey;
  FStatus := NewLabel(Card, '', 38, 12, 460, 22, -14, clrText, 'Segoe UI Semibold');
  FDetail := NewLabel(Card, '', 38, 36, 460, 38, -12, clrMuted, 'Segoe UI');

  // What can be done
  FBtnOn := NewButton(Self, 'Turn on sync', 150, TurnOnClick);
  FBtnAdd := NewButton(Self, 'Add another PC', 150, AddClick);
  FBtnJoin := NewButton(Self, 'Join with a code', 150, JoinClick);
  FBtnOff := NewButton(Self, 'Turn off', 110, TurnOffClick);

  // Add another PC: the code to type on the other PC
  FAddPanel := NewPanel(Self, clrBack);
  FAddPanel.SetBounds(24, 222, 512, 186);
  FAddPanel.Visible := False;
  NewLabel(FAddPanel, 'On your other PC, open Reach Out, click Saved PCs, then Sync ' +
    'with my other PCs..., then Join with a code, and type:', 0, 0, 512, 36, -13,
    clrText, 'Segoe UI');
  FCode := NewLabel(FAddPanel, '', 0, 42, 300, 52, -40, clrAccent, 'Segoe UI Semibold');
  FCode.WordWrap := False;
  FBtnCopy := NewButton(FAddPanel, 'Copy code', 110, CopyClick);
  FBtnCopy.SetBounds(312, 54, 96, 30);
  FBtnNewCode := NewButton(FAddPanel, 'New code', 96, AddClick);
  FBtnNewCode.SetBounds(416, 54, 96, 30);
  FCountdown := NewLabel(FAddPanel, '', 0, 100, 512, 20, -12, clrMuted, 'Segoe UI');
  FAddStatus := NewLabel(FAddPanel, '', 0, 124, 512, 56, -12, clrMuted, 'Segoe UI');

  // Join with a code
  FJoinPanel := NewPanel(Self, clrBack);
  FJoinPanel.SetBounds(24, 222, 512, 186);
  FJoinPanel.Visible := False;
  NewLabel(FJoinPanel, 'Type the code your other PC shows under Add another PC. ' +
    'The PCs saved on this PC are added to the shared list.', 0, 0, 512, 36, -13,
    clrText, 'Segoe UI');
  FCodeEdit := TEdit.Create(Self);
  FCodeEdit.Parent := FJoinPanel;
  FCodeEdit.SetBounds(0, 46, 220, 40);
  FCodeEdit.Font.Name := 'Segoe UI Semibold';
  FCodeEdit.Font.Height := -24;
  FCodeEdit.CharCase := ecUpperCase;
  FCodeEdit.MaxLength := 11;
  FCodeEdit.TextHint := 'ABCD-EFGH';
  FCodeEdit.OnKeyPress := CodeEditKeyPress;
  FBtnJoinGo := NewButton(FJoinPanel, 'Join', 96, JoinGoClick);
  FBtnJoinGo.SetBounds(232, 50, 96, 32);
  FJoinStatus := NewLabel(FJoinPanel, '', 0, 100, 512, 56, -12, clrMuted, 'Segoe UI');

  // What it does, in plain words
  NewLabel(Self, 'How it works', 24, 420, 512, 20, -13, clrText, 'Segoe UI Semibold');
  NewLabel(Self,
    '- PCs you save or rename on one PC show up on the others within a few minutes.' +
    sLineBreak + '- Forgetting a PC takes it off your other PCs too.' + sLineBreak +
    '- The list is encrypted on your PC before it is sent: the server only stores ' +
    'text it cannot read.' + sLineBreak +
    '- Some servers sync only with a paid (Pro) license; the list then simply stays ' +
    'on each PC.', 24, 442, 512, 100, -12, clrMuted, 'Segoe UI');

  // Bottom: the long code of older versions, and Close
  FLongCode := NewLabel(Self, 'Use a long sync code instead (older versions)...', 24,
    560, 330, 20, -12, clrAccent, 'Segoe UI');
  FLongCode.Font.Style := [fsUnderline];
  FLongCode.Cursor := crHandPoint;
  FLongCode.OnClick := LongCodeClick;
  BtnClose := TButton.Create(Self);
  BtnClose.Parent := Self;
  BtnClose.Caption := 'Close';
  BtnClose.Cancel := True;
  BtnClose.ModalResult := mrCancel;
  BtnClose.SetBounds(560 - 24 - 96, 552, 96, 32);

  FTimer := TTimer.Create(Self);
  FTimer.Interval := 500;
  FTimer.OnTimer := TimerTick;

  ThemeForm(Self);
  // An offer still running from before (the window was closed meanwhile)
  if (FBook <> nil) and (FBook.PairState in [bpOffering, bpOffered]) then
    FMode := smAdd;
  RefreshState;
end;

procedure TSyncForm.SetInk(ALabel: TLabel; AColor: TColor);
begin
  ALabel.Font.Color := ThemeInk(AColor);
end;

procedure TSyncForm.PlaceButtons;
var
  X: Integer;

  procedure Place(AButton: TButton);
  begin
    if not AButton.Visible then
      Exit;
    AButton.SetBounds(X, 176, AButton.Width, 32);
    Inc(X, AButton.Width + 8);
  end;

begin
  X := 24;
  Place(FBtnOn);
  Place(FBtnAdd);
  Place(FBtnJoin);
  Place(FBtnOff);
end;

procedure TSyncForm.RefreshState;
var
  IsOn: Boolean;
  Secs: Integer;
begin
  if FBook = nil then
    Exit;
  IsOn := FBook.IsOn;
  FStatus.Caption := FBook.StatusText;
  if not IsOn then
  begin
    FDot.Brush.Color := clrGrey;
    FDetail.Caption := 'Turn sync on to keep this list the same on your other PCs, or ' +
      'join the list of a PC that syncs already.';
    SetInk(FDetail, clrMuted);
  end
  else if FBook.Refused then
  begin
    FDot.Brush.Color := clrAmber;
    FDetail.Caption := 'This server keeps saved PCs in sync only with a paid (Pro) ' +
      'license. Your list stays on this PC and works as before.';
    SetInk(FDetail, clrAmber);
  end
  else if FBook.LastError <> '' then
  begin
    FDot.Brush.Color := clrAmber;
    FDetail.Caption := 'Reach Out keeps trying by itself. Your list on this PC is safe.';
    SetInk(FDetail, clrMuted);
  end
  else
  begin
    if FBook.LastSync > 0 then
      FDot.Brush.Color := clrGreen
    else
      FDot.Brush.Color := clrAccent;
    FDetail.Caption := 'Your list is encrypted on this PC before it goes to the server; ' +
      'the server cannot read it.';
    SetInk(FDetail, clrMuted);
  end;

  FBtnOn.Visible := not IsOn;
  FBtnAdd.Visible := IsOn;
  FBtnOff.Visible := IsOn;
  FBtnJoin.Visible := True;
  PlaceButtons;

  // Add another PC
  FAddPanel.Visible := FMode = smAdd;
  if FMode = smAdd then
  begin
    case FBook.PairState of
      bpOffering, bpOffered:
        begin
          FCode.Caption := FBook.PairCode;
          Secs := FBook.PairSecondsLeft;
          FCountdown.Caption := Format('Valid for another %d:%.2d minutes, for one PC.',
            [Secs div 60, Secs mod 60]);
          FBtnCopy.Enabled := FBook.PairCode <> '';
          FBtnNewCode.Visible := FBook.PairState = bpOffered;
          FAddStatus.Caption := FBook.PairMessage;
          if FBook.PairState = bpOffered then
            SetInk(FAddStatus, clrGreen)
          else
            SetInk(FAddStatus, clrMuted);
        end;
    else
      FCode.Caption := '----';
      FCountdown.Caption := '';
      FBtnCopy.Enabled := False;
      FBtnNewCode.Visible := True;
      FAddStatus.Caption := FBook.PairMessage;
      if FBook.PairState = bpFailed then
        SetInk(FAddStatus, clrRed)
      else
        SetInk(FAddStatus, clrMuted);
    end;
  end;

  // Join with a code
  FJoinPanel.Visible := FMode = smJoin;
  if FMode = smJoin then
  begin
    case FBook.PairState of
      bpJoining:
        begin
          FJoinStatus.Caption := FBook.PairMessage;
          SetInk(FJoinStatus, clrMuted);
          FBtnJoinGo.Enabled := False;
        end;
      bpJoined:
        begin
          FJoinStatus.Caption := FBook.PairMessage;
          SetInk(FJoinStatus, clrGreen);
          FBtnJoinGo.Enabled := True;
        end;
      bpFailed:
        begin
          FJoinStatus.Caption := FBook.PairMessage;
          SetInk(FJoinStatus, clrRed);
          FBtnJoinGo.Enabled := True;
        end;
    else
      FJoinStatus.Caption := '';
      FBtnJoinGo.Enabled := True;
    end;
  end;
end;

procedure TSyncForm.TimerTick(Sender: TObject);
begin
  RefreshState;
end;

procedure TSyncForm.TurnOnClick(Sender: TObject);
begin
  FBook.TurnOn;
  FMode := smNone;
  RefreshState;
end;

procedure TSyncForm.TurnOffClick(Sender: TObject);
begin
  if MessageDlg('Turn off sync on this PC?' + sLineBreak + sLineBreak +
    'Your saved PCs stay on this PC. Your other PCs keep syncing with each other.',
    mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes then
    Exit;
  FBook.TurnOff;
  FMode := smNone;
  RefreshState;
end;

procedure TSyncForm.AddClick(Sender: TObject);
var
  Code: string;
begin
  FMode := smAdd;
  Screen.Cursor := crHourGlass;  // making the key takes a moment
  try
    FBook.StartPairing(Code);    // the result (or why not) shows in RefreshState
  finally
    Screen.Cursor := crDefault;
  end;
  RefreshState;
end;

procedure TSyncForm.JoinClick(Sender: TObject);
begin
  if FBook.PairState in [bpOffering, bpOffered] then
    FBook.CancelPairing;  // this PC joins another one instead of offering
  FMode := smJoin;
  RefreshState;
  if FCodeEdit.CanFocus then
    FCodeEdit.SetFocus;
end;

procedure TSyncForm.JoinGoClick(Sender: TObject);
begin
  if NormalizePairCode(FCodeEdit.Text) = '' then
  begin
    FJoinStatus.Caption := 'Type the 8 letters and digits your other PC shows, like ' +
      'ABCD-EFGH.';
    SetInk(FJoinStatus, clrAmber);
    if FCodeEdit.CanFocus then
      FCodeEdit.SetFocus;
    Exit;
  end;
  Screen.Cursor := crHourGlass;
  try
    FBook.JoinWithCode(FCodeEdit.Text);
  finally
    Screen.Cursor := crDefault;
  end;
  RefreshState;
end;

procedure TSyncForm.CodeEditKeyPress(Sender: TObject; var Key: Char);
begin
  // Enter in the code box joins
  if Key = #13 then
  begin
    Key := #0;
    if FBtnJoinGo.Enabled then
      JoinGoClick(nil);
  end;
end;

procedure TSyncForm.CopyClick(Sender: TObject);
begin
  if FBook.PairCode = '' then
    Exit;
  try
    Clipboard.AsText := FBook.PairCode;
  except
    // the clipboard is busy: the code is on the screen anyway
  end;
end;

procedure TSyncForm.LongCodeClick(Sender: TObject);
var
  Code, Old, Fresh: string;
begin
  // The long sync code, as older versions copy it from PC to PC
  Old := FBook.Secret;
  Code := Old;
  Fresh := '';
  if Code = '' then
  begin
    // A new code, made here: TBookSync must know (it never had a book under
    // the old name, so it is never looked up there - that would show the
    // code to the server)
    Code := NewBookSecret;
    Fresh := Code;
  end;
  try
    Clipboard.AsText := Code;
  except
    // the clipboard is busy: the code is in the box below
  end;
  if not InputQuery('Long sync code', 'Sync code (already copied). Paste it into ' +
    'Reach Out on your other PCs, or paste the code of another PC here. Empty turns ' +
    'sync off:', Code) then
    Exit;
  Code := LowerCase(Trim(Code));
  if Code = '' then
  begin
    if Old <> '' then
      FBook.TurnOff;
  end
  else if not IsBookSecret(Code) then
    MessageDlg('That is not a sync code (64 letters and digits).', mtWarning, [mbOK], 0)
  else if Code <> LowerCase(Old) then
    FBook.UseSecret(Code, (Fresh <> '') and SameText(Code, Fresh));
  FMode := smNone;
  RefreshState;
end;

procedure ShowSyncDialog(AOwner: TComponent; ABook: TBookSync);
var
  Form: TSyncForm;
begin
  if ABook = nil then
  begin
    MessageDlg('Sync is not available right now.', mtInformation, [mbOK], 0);
    Exit;
  end;
  Form := TSyncForm.CreateSync(AOwner, ABook);
  try
    Form.ShowModal;
  finally
    Form.Free;
  end;
end;

end.
