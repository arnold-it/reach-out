unit ReachDialog;

{ A WinUI-style message dialog inside the window that asks: a title, the text,
  and the buttons in a footer (the main one in the accent colour), while the
  window behind it is dimmed. It replaces Vcl.Dialogs.MessageDlg in Reach
  Out's own windows and takes and returns the same: ReachMessageDlg(Msg,
  DlgType, Buttons, HelpCtx[, DefaultButton]) gives mrYes, mrNo, mrOK, ...

  The title: when the text starts with a short question or sentence that has
  more text after it ("Restart now? Unsaved work is lost."), that first part
  is the title; otherwise a title for the kind of message.

  With no window of Reach Out on the screen (minimized, in the tray) it falls
  back to MessageDlg, so a question is never shown off-screen. }

interface

uses
  System.UITypes, Vcl.Dialogs;

/// Same parameters and results as Vcl.Dialogs.MessageDlg.
function ReachMessageDlg(const Msg: string; DlgType: TMsgDlgType;
  Buttons: TMsgDlgButtons; HelpCtx: Longint): Integer; overload;
function ReachMessageDlg(const Msg: string; DlgType: TMsgDlgType;
  Buttons: TMsgDlgButtons; HelpCtx: Longint; DefaultButton: TMsgDlgBtn): Integer; overload;

implementation

uses
  Winapi.Windows, Winapi.Messages, Winapi.DwmApi, System.SysUtils, System.Classes,
  System.Types, System.Math, Vcl.Graphics, Vcl.Controls, Vcl.Forms, ReachTheme,
  ReachUi;

const
  DWMWA_WINDOW_CORNER_PREFERENCE_ = 33;
  DWMWCP_ROUND_ = 2;

type
  TScrimForm = class(TForm)
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;

  TDialogForm = class(TForm)
  private
    FTitle: string;
    FText: string;
    FFooterH: Integer;
    FTextRect: TRect;
    FTitleRect: TRect;
    FCancelResult: Integer;
    FDefaultResult: Integer;
    FHost: TControl;  // sizes follow its DPI
    FWantRect: TRect; // where it goes, in screen pixels
    procedure DialogShow(Sender: TObject);
    procedure ButtonClick(Sender: TObject);
    procedure DialogPaint(Sender: TObject);
    procedure DialogKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
  end;

function DialogColor: TColor;
begin
  if GDark then
    Result := $00302B2B   // #2B2B30
  else
    Result := $00FBF9F9;  // #F9F9FB
end;

function FooterColor: TColor;
begin
  if GDark then
    Result := $00242020   // #202024
  else
    Result := $00F5F2F1;  // #F1F2F5
end;

function StrokeColor: TColor;
begin
  if GDark then
    Result := $00474747
  else
    Result := $00DCDCDC;
end;

/// "Restart now? Unsaved work is lost." -> title "Restart now?", text the rest.
procedure SplitTitle(const AMsg: string; ADlgType: TMsgDlgType; out ATitle, AText: string);
var
  I, Cut: Integer;
begin
  Cut := 0;
  for I := 1 to Min(Length(AMsg), 70) do
    if CharInSet(AMsg[I], ['?', ':']) or ((AMsg[I] = '.') and (I < Length(AMsg)) and
      CharInSet(AMsg[I + 1], [' ', #13, #10])) or CharInSet(AMsg[I], [#13, #10]) then
    begin
      Cut := I;
      Break;
    end;
  if (Cut > 0) and (Cut < Length(AMsg)) and (Trim(Copy(AMsg, Cut + 1, MaxInt)) <> '') and
    not CharInSet(AMsg[Cut], [#13, #10, ':']) then
  begin
    ATitle := Trim(Copy(AMsg, 1, Cut));
    if (ATitle <> '') and (ATitle[Length(ATitle)] = '.') then
      SetLength(ATitle, Length(ATitle) - 1);
    AText := Trim(Copy(AMsg, Cut + 1, MaxInt));
    Exit;
  end;
  AText := AMsg;
  case ADlgType of
    mtWarning: ATitle := 'Please note';
    mtError: ATitle := 'Something went wrong';
    mtConfirmation: ATitle := 'Please confirm';
  else
    ATitle := Application.Title;
  end;
  if ATitle = '' then
    ATitle := 'Reach Out';
end;

function ButtonCaption(ABtn: TMsgDlgBtn): string;
begin
  case ABtn of
    TMsgDlgBtn.mbYes: Result := 'Yes';
    TMsgDlgBtn.mbNo: Result := 'No';
    TMsgDlgBtn.mbOK: Result := 'OK';
    TMsgDlgBtn.mbCancel: Result := 'Cancel';
    TMsgDlgBtn.mbAbort: Result := 'Abort';
    TMsgDlgBtn.mbRetry: Result := 'Retry';
    TMsgDlgBtn.mbIgnore: Result := 'Ignore';
    TMsgDlgBtn.mbAll: Result := 'All';
    TMsgDlgBtn.mbNoToAll: Result := 'No to all';
    TMsgDlgBtn.mbYesToAll: Result := 'Yes to all';
    TMsgDlgBtn.mbHelp: Result := 'Help';
    TMsgDlgBtn.mbClose: Result := 'Close';
  else
    Result := 'OK';
  end;
end;

function ButtonResult(ABtn: TMsgDlgBtn): Integer;
begin
  case ABtn of
    TMsgDlgBtn.mbYes: Result := mrYes;
    TMsgDlgBtn.mbNo: Result := mrNo;
    TMsgDlgBtn.mbOK: Result := mrOk;
    TMsgDlgBtn.mbCancel: Result := mrCancel;
    TMsgDlgBtn.mbAbort: Result := mrAbort;
    TMsgDlgBtn.mbRetry: Result := mrRetry;
    TMsgDlgBtn.mbIgnore: Result := mrIgnore;
    TMsgDlgBtn.mbAll: Result := mrAll;
    TMsgDlgBtn.mbNoToAll: Result := mrNoToAll;
    TMsgDlgBtn.mbYesToAll: Result := mrYesToAll;
    TMsgDlgBtn.mbHelp: Result := mrHelp;
    TMsgDlgBtn.mbClose: Result := mrClose;
  else
    Result := mrOk;
  end;
end;

/// The window the dialog belongs over: the active one of Reach Out, else the
/// main window; nil when none is on the screen.
function HostForm: TCustomForm;
begin
  Result := Screen.ActiveCustomForm;
  // a popup (the Saved PCs list, a bubble) is not a window to dim: the
  // window it belongs to is (its popup parent, else the main window)
  if (Result is TForm) and (TForm(Result).BorderStyle in [bsNone, bsToolWindow,
    bsSizeToolWin]) and (Result.Parent = nil) then
  begin
    if TForm(Result).PopupParent <> nil then
      Result := TForm(Result).PopupParent
    else
      Result := Application.MainForm;
  end;
  if (Result = nil) or not Result.Visible or (Result.Parent <> nil) then
    Result := Application.MainForm;
  // a viewer in a tab: its main window
  if (Result <> nil) and (Result.Parent <> nil) then
    Result := GetParentForm(Result, True);
  if (Result = nil) or not Result.HandleAllocated or not IsWindowVisible(Result.Handle) or
    IsIconic(Result.Handle) then
    Result := nil;
end;

{ TScrimForm }

procedure TScrimForm.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := WS_POPUP;
  Params.ExStyle := Params.ExStyle or WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE;
end;

{ TDialogForm }

procedure TDialogForm.CreateParams(var Params: TCreateParams);
begin
  inherited;
  Params.Style := WS_POPUP or WS_CLIPCHILDREN;
  Params.ExStyle := Params.ExStyle or WS_EX_TOOLWINDOW;
  // Windows' own drop shadow, for a borderless popup
  Params.WindowClass.style := Params.WindowClass.style or CS_DROPSHADOW;
end;

procedure TDialogForm.DialogShow(Sender: TObject);
begin
  // in screen pixels, after the VCL had its say about scaling
  SetWindowPos(Handle, HWND_TOP, FWantRect.Left, FWantRect.Top, FWantRect.Width,
    FWantRect.Height, SWP_NOACTIVATE);
end;

procedure TDialogForm.ButtonClick(Sender: TObject);
begin
  ModalResult := TComponent(Sender).Tag;
end;

procedure TDialogForm.DialogKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_ESCAPE:
      if FCancelResult <> mrNone then
      begin
        ModalResult := FCancelResult;
        Key := 0;
      end;
    VK_RETURN:
      begin
        ModalResult := FDefaultResult;
        Key := 0;
      end;
  end;
end;

procedure TDialogForm.DialogPaint(Sender: TObject);
var
  R: TRect;
begin
  R := ClientRect;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := DialogColor;
  Canvas.FillRect(Rect(0, 0, R.Right, R.Bottom - FFooterH));
  Canvas.Brush.Color := FooterColor;
  Canvas.FillRect(Rect(0, R.Bottom - FFooterH, R.Right, R.Bottom));
  Canvas.Pen.Color := StrokeColor;
  Canvas.MoveTo(0, R.Bottom - FFooterH);
  Canvas.LineTo(R.Right, R.Bottom - FFooterH);
  // a hairline round it (Windows 11 rounds it and draws its own border)
  if TOSVersion.Build < 22000 then
  begin
    Canvas.Brush.Style := bsClear;
    Canvas.Rectangle(R);
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := 'Segoe UI Semibold';
  Canvas.Font.Height := -UiScale(FHost, 20);
  Canvas.Font.Style := [];
  Canvas.Font.Color := UiTextColor;
  DrawText(Canvas.Handle, PChar(FTitle), -1, FTitleRect, DT_LEFT or DT_WORDBREAK or
    DT_NOPREFIX);
  Canvas.Font.Name := 'Segoe UI';
  Canvas.Font.Height := -UiScale(FHost, 14);
  Canvas.Font.Color := UiTextColor;
  DrawText(Canvas.Handle, PChar(FText), -1, FTextRect, DT_LEFT or DT_WORDBREAK or
    DT_NOPREFIX);
  Canvas.Brush.Style := bsSolid;
end;

function ReachMessageDlg(const Msg: string; DlgType: TMsgDlgType;
  Buttons: TMsgDlgButtons; HelpCtx: Longint): Integer;
const
  Order: array[0..11] of TMsgDlgBtn = (TMsgDlgBtn.mbYes, TMsgDlgBtn.mbOK,
    TMsgDlgBtn.mbRetry, TMsgDlgBtn.mbYesToAll, TMsgDlgBtn.mbAll, TMsgDlgBtn.mbNo,
    TMsgDlgBtn.mbNoToAll, TMsgDlgBtn.mbAbort, TMsgDlgBtn.mbIgnore, TMsgDlgBtn.mbCancel,
    TMsgDlgBtn.mbClose, TMsgDlgBtn.mbHelp);
var
  B: TMsgDlgBtn;
  Default: TMsgDlgBtn;
begin
  // MessageDlg's default button: the first of OK, Yes, ... that is there
  Default := TMsgDlgBtn.mbOK;
  for B in Order do
    if B in Buttons then
    begin
      Default := B;
      Break;
    end;
  Result := ReachMessageDlg(Msg, DlgType, Buttons, HelpCtx, Default);
end;

function ReachMessageDlg(const Msg: string; DlgType: TMsgDlgType;
  Buttons: TMsgDlgButtons; HelpCtx: Longint; DefaultButton: TMsgDlgBtn): Integer;
const
  Order: array[0..11] of TMsgDlgBtn = (TMsgDlgBtn.mbYes, TMsgDlgBtn.mbOK,
    TMsgDlgBtn.mbRetry, TMsgDlgBtn.mbYesToAll, TMsgDlgBtn.mbAll, TMsgDlgBtn.mbNo,
    TMsgDlgBtn.mbNoToAll, TMsgDlgBtn.mbAbort, TMsgDlgBtn.mbIgnore, TMsgDlgBtn.mbCancel,
    TMsgDlgBtn.mbClose, TMsgDlgBtn.mbHelp);
var
  Host: TCustomForm;
  Scrim: TScrimForm;
  Dlg: TDialogForm;
  Shown: TArray<TMsgDlgBtn>;
  B: TMsgDlgBtn;
  Btn: TUiButton;
  HostRect: TRect;
  Pad, W, H, TitleH, TextH, BtnW, BtnH, Gap, I, X: Integer;
  V: Integer;
  Measure: TBitmap;
  R: TRect;
begin
  Host := HostForm;
  if Host = nil then
    Exit(MessageDlg(Msg, DlgType, Buttons, HelpCtx, DefaultButton));
  Shown := nil;
  for B in Order do
    if (B in Buttons) and (B <> TMsgDlgBtn.mbHelp) then
      Shown := Shown + [B];
  if Shown = nil then
    Shown := [TMsgDlgBtn.mbOK];
  if not (DefaultButton in Buttons) then
    DefaultButton := Shown[0];

  // The window behind is dimmed while the dialog is open
  Winapi.Windows.GetClientRect(Host.Handle, HostRect);
  HostRect.TopLeft := Host.ClientToScreen(HostRect.TopLeft);
  HostRect.BottomRight := Host.ClientToScreen(HostRect.BottomRight);
  Scrim := TScrimForm.CreateNew(nil);
  Dlg := TDialogForm.CreateNew(nil);
  try
    // no VCL DPI scaling: sizes are worked out here, in the host's pixels
    Scrim.Scaled := False;
    Scrim.BorderStyle := bsNone;
    Scrim.Color := clBlack;
    Scrim.AlphaBlend := True;
    if GDark then
      Scrim.AlphaBlendValue := 128
    else
      Scrim.AlphaBlendValue := 77;
    Scrim.PopupMode := pmExplicit;
    Scrim.PopupParent := Host;
    Scrim.BoundsRect := HostRect;
    Scrim.Enabled := False;

    Dlg.Scaled := False;
    Dlg.Position := poDesigned;
    Dlg.OnShow := Dlg.DialogShow;
    Dlg.BorderStyle := bsNone;
    Dlg.PopupMode := pmExplicit;
    Dlg.PopupParent := Host;
    Dlg.KeyPreview := True;
    Dlg.OnKeyDown := Dlg.DialogKeyDown;
    Dlg.OnPaint := Dlg.DialogPaint;
    Dlg.Color := FooterColor;  // behind the buttons; the top part is painted
    Dlg.StyleElements := [];
    Dlg.FHost := Host;
    SplitTitle(Msg, DlgType, Dlg.FTitle, Dlg.FText);
    Dlg.FCancelResult := mrNone;
    if TMsgDlgBtn.mbCancel in Buttons then
      Dlg.FCancelResult := mrCancel
    else if TMsgDlgBtn.mbNo in Buttons then
      Dlg.FCancelResult := mrNo
    else if TMsgDlgBtn.mbClose in Buttons then
      Dlg.FCancelResult := mrClose
    else if Buttons * [TMsgDlgBtn.mbOK] = Buttons then
      Dlg.FCancelResult := mrOk;
    Dlg.FDefaultResult := ButtonResult(DefaultButton);

    // Measure: WinUI ContentDialog, 24 px padding, at most ~460 px wide
    Pad := UiScale(Host, 24);
    W := Min(UiScale(Host, 460), Max(UiScale(Host, 320), HostRect.Width - 2 * Pad));
    Measure := TBitmap.Create;
    try
      Measure.Canvas.Font.Name := 'Segoe UI Semibold';
      Measure.Canvas.Font.Height := -UiScale(Host, 20);
      R := Rect(0, 0, W - 2 * Pad, 0);
      DrawText(Measure.Canvas.Handle, PChar(Dlg.FTitle), -1, R, DT_CALCRECT or
        DT_WORDBREAK or DT_NOPREFIX);
      TitleH := R.Height;
      Measure.Canvas.Font.Name := 'Segoe UI';
      Measure.Canvas.Font.Height := -UiScale(Host, 14);
      R := Rect(0, 0, W - 2 * Pad, 0);
      DrawText(Measure.Canvas.Handle, PChar(Dlg.FText), -1, R, DT_CALCRECT or
        DT_WORDBREAK or DT_NOPREFIX);
      TextH := R.Height;
    finally
      Measure.Free;
    end;
    BtnH := UiScale(Host, 32);
    Dlg.FFooterH := BtnH + 2 * Pad;
    Dlg.FTitleRect := Rect(Pad, Pad, W - Pad, Pad + TitleH);
    Dlg.FTextRect := Rect(Pad, Pad + TitleH + UiScale(Host, 12), W - Pad,
      Pad + TitleH + UiScale(Host, 12) + TextH);
    H := Dlg.FTextRect.Bottom + Pad + Dlg.FFooterH;
    Dlg.FWantRect := Bounds(HostRect.Left + (HostRect.Width - W) div 2,
      HostRect.Top + (HostRect.Height - H) div 2, W, H);
    Dlg.BoundsRect := Dlg.FWantRect;

    // The buttons: equal widths over the footer, the main one in the accent
    Gap := UiScale(Host, 8);
    BtnW := (W - 2 * Pad - Gap * (Length(Shown) - 1)) div Length(Shown);
    X := Pad;
    for I := 0 to High(Shown) do
    begin
      Btn := TUiButton.Create(Dlg);
      Btn.Parent := Dlg;
      Btn.Caption := ButtonCaption(Shown[I]);
      Btn.Tag := ButtonResult(Shown[I]);
      if Shown[I] = DefaultButton then
        Btn.Kind := ubPrimary
      else
        Btn.Kind := ubSecondary;
      Btn.OnClick := Dlg.ButtonClick;
      Btn.SetBounds(X, H - Pad - BtnH, BtnW, BtnH);
      Inc(X, BtnW + Gap);
    end;

    Scrim.HandleNeeded;
    // shown the VCL way (a window shown behind its back is hidden again),
    // then put over the window in screen pixels
    Scrim.Visible := True;
    SetWindowPos(Scrim.Handle, HWND_TOP, HostRect.Left, HostRect.Top, HostRect.Width,
      HostRect.Height, SWP_NOACTIVATE);
    Dlg.HandleNeeded;
    V := DWMWCP_ROUND_;
    DwmSetWindowAttribute(Dlg.Handle, DWMWA_WINDOW_CORNER_PREFERENCE_, @V, SizeOf(V));
    Result := Dlg.ShowModal;
    if Result = mrNone then
      Result := mrCancel;
  finally
    Dlg.Free;
    Scrim.Free;
  end;
end;

end.
