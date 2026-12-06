unit ReachRecent;

{ The "Saved PCs" picker on the main window. One modern control replaces the
  old drop-down list with its Name, x and Sync buttons: it looks like a combo
  box; a click (or Enter, Space, Down, Alt+Down, F4) opens the list of saved
  PCs, each with its name and ID, a pencil to rename it and an x to forget it
  (after a question). The list's footer tells how syncing with the helper's
  other PCs stands, with a link to set it up.

  The list is a borderless pop-up window that never takes the focus, like the
  list of a real combo box: the keyboard stays on the picker, which steers the
  list (Up, Down, Page Up/Down, Home, End, Enter, Escape, F2 = rename,
  Del = forget, a letter jumps to the next name with it). It closes when the
  picker loses the focus, when another program is switched to and when the
  mouse is clicked anywhere else.

  The lines ("rawid=name") belong to the main window: Items is not owned and
  may change at any time (also while the list is open: call Refresh). After a
  rename or forget here, OnChanged asks the main window to save them.
  Day / night follows ReachTheme.GDark; the icons are characters of Windows'
  icon font (ReachButtons.IconFontName). }

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types,
  System.UITypes, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.AppEvnts;

type
  TRecentPickEvent = procedure(Sender: TObject; const ARawID: string) of object;

  TRecentPicker = class;

  /// The part of the pop-up list under the mouse.
  TRecentPart = (rpNone, rpRow, rpRename, rpForget, rpSync);

  /// The pop-up list; made and owned by TRecentPicker.
  TRecentPopup = class(TCustomControl)
  private
    FPicker: TRecentPicker;
    FIDs: TArray<string>;       // raw IDs in the order shown
    FTop: Integer;              // first row shown (scrolled)
    FSel: Integer;              // selected row (keyboard or mouse), -1 = none
    FHotPart: TRecentPart;      // under the mouse
    FHotRow: Integer;
    FDownPart: TRecentPart;     // where the mouse button went down
    FDownRow: Integer;
    FRounded: Boolean;          // Windows 11 rounds the corners and draws the border
    procedure WMMouseActivate(var Message: TWMMouseActivate); message WM_MOUSEACTIVATE;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure ClampTop;
    procedure EnsureVisible;
    function RowRect(ARow: Integer): TRect;
    function RenameRect(ARow: Integer): TRect;
    function ForgetRect(ARow: Integer): TRect;
    function FooterRect: TRect;
    procedure HitTest(X, Y: Integer; out APart: TRecentPart; out ARow: Integer);
  protected
    procedure CreateParams(var Params: TCreateParams); override;
    procedure CreateWnd; override;
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    /// Pixels at the picker's DPI.
    function S(AValue: Integer): Integer;
    /// Reads the IDs from the picker's Items again; keeps the selection.
    procedure Reload;
    function VisibleRows: Integer;
    function PreferredHeight: Integer;
    procedure MoveSel(ADelta: Integer);
    procedure SetSel(AIndex: Integer);
    procedure SelectID(const ARawID: string);
    procedure SelectByLetter(AKey: Char);
    procedure ScrollRows(ARows: Integer);
    function SelectedID: string;
    procedure ClearHot;
    procedure SetBorderColor(AColor: TColor);
  end;

  TRecentPicker = class(TCustomControl)
  private
    FItems: TStrings;           // not owned (the main window's FRecent)
    FSyncText: string;
    FPickedID: string;
    FAccent: TColor;
    FHover: Boolean;
    FPopup: TRecentPopup;
    FAppEvents: TApplicationEvents;
    FOnPick: TRecentPickEvent;
    FOnChanged: TNotifyEvent;
    FOnSync: TNotifyEvent;
    procedure SetItems(AValue: TStrings);
    procedure SetSyncText(const AValue: string);
    procedure SetPickedID(const AValue: string);
    procedure SetAccent(AValue: TColor);
    procedure AppMessage(var Msg: TMsg; var Handled: Boolean);
    procedure AppDeactivate(Sender: TObject);
    procedure PlacePopup;
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure CMEnabledChanged(var Message: TMessage); message CM_ENABLEDCHANGED;
    procedure CMParentColorChanged(var Message: TMessage); message CM_PARENTCOLORCHANGED;
    procedure CMStyleChanged(var Message: TMessage); message CM_STYLECHANGED;
    procedure CMWantSpecialKey(var Message: TCMWantSpecialKey); message CM_WANTSPECIALKEY;
    procedure WMGetDlgCode(var Message: TWMGetDlgCode); message WM_GETDLGCODE;
    procedure WMSetFocus(var Message: TWMSetFocus); message WM_SETFOCUS;
    procedure WMKillFocus(var Message: TWMKillFocus); message WM_KILLFOCUS;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure KeyPress(var Key: Char); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
      MousePos: TPoint): Boolean; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    /// Call after Items changed from outside (also while the list is open).
    procedure Refresh;
    procedure DropDown;
    procedure CloseUp;
    function DroppedDown: Boolean;
    /// Reading Items safely (nil and odd lines included).
    function ItemCount: Integer;
    function ItemID(AIndex: Integer): string;
    function ItemName(AIndex: Integer): string;
    function IndexOfID(const ARawID: string): Integer;
    function NameOf(const ARawID: string): string;
    /// What the list's buttons do (also used by the keyboard).
    procedure Pick(const ARawID: string);
    procedure RenameID(const ARawID: string);
    procedure ForgetID(const ARawID: string);
    procedure DoSync;
    /// The saved PCs, one "rawid=name" line each, newest first. Not owned:
    /// set it to nil before the list is freed.
    property Items: TStrings read FItems write SetItems;
    /// Shown in the list's footer, e.g. 'Sync is on (last 12:04)'.
    property SyncText: string read FSyncText write SetSyncText;
    /// The PC last picked ('' = none): shown on the closed picker.
    property PickedID: string read FPickedID write SetPickedID;
    /// The colour of links, focus and the PC icons (the brand's accent).
    property AccentColor: TColor read FAccent write SetAccent;
    /// A PC was chosen: fill in its ID.
    property OnPick: TRecentPickEvent read FOnPick write FOnPick;
    /// A PC was renamed or forgotten here: save Items.
    property OnChanged: TNotifyEvent read FOnChanged write FOnChanged;
    /// "Sync with my other PCs..." was clicked.
    property OnSync: TNotifyEvent read FOnSync write FOnSync;
  end;

implementation

uses
  System.Math, Vcl.Dialogs, Vcl.Themes, Winapi.Dwmapi, ReachTheme, ReachButtons,
  ReachNet, ReachDialog;

const
  clrDefaultAccent = $00EB6325;  // #2563EB
  // Icons (Segoe Fluent Icons / Segoe MDL2 Assets)
  icoPC = #$E7F4;
  icoDown = #$E70D;
  icoUp = #$E70E;
  icoEdit = #$E70F;
  icoForget = #$E711;
  icoSync = #$E895;
  // Pop-up layout at 96 DPI
  PadPx = 6;
  RowPx = 48;
  FooterPx = 58;
  IconBtnPx = 28;
  MaxRows = 7;
  MinPopupPx = 300;
  MaxNameChars = 80;

type
  TControlAccess = class(TControl);

  TPickerColors = record
    Back, Field, FieldHover, Border, Text, Muted, Hover, Select, IconHover,
    Danger, DangerSoft, Line, Link, Tile: TColor;
  end;

function Blend(A, B: TColor; AWeightA: Integer): TColor;
var
  CA, CB: Longint;
begin
  // AWeightA percent of A, the rest B
  CA := ColorToRGB(A);
  CB := ColorToRGB(B);
  Result := TColor(RGB(
    (GetRValue(CA) * AWeightA + GetRValue(CB) * (100 - AWeightA)) div 100,
    (GetGValue(CA) * AWeightA + GetGValue(CB) * (100 - AWeightA)) div 100,
    (GetBValue(CA) * AWeightA + GetBValue(CB) * (100 - AWeightA)) div 100));
end;

function PickerColors(AAccent: TColor): TPickerColors;
begin
  if GDark then
  begin
    Result.Back := $002B2B2B;
    Result.Field := $00383838;
    Result.FieldHover := $00424242;
    Result.Border := $00555555;
    Result.Text := $00F0F0F0;
    Result.Muted := $00A8A8A8;
    Result.Hover := $00363636;
    Result.Select := Blend(AAccent, $002B2B2B, 28);
    Result.IconHover := $00505050;
    Result.Danger := $007171F8;
    Result.DangerSoft := $002A2A4C;
    Result.Line := $00404040;
    Result.Link := Blend(AAccent, clWhite, 60);
    Result.Tile := Blend(AAccent, $002B2B2B, 22);
  end
  else
  begin
    Result.Back := clWhite;
    Result.Field := $00F8F4F1;
    Result.FieldHover := $00F2ECE7;
    Result.Border := $00DCD3CC;
    Result.Text := $0037291F;
    Result.Muted := $0080726B;
    Result.Hover := $00F7F3F0;
    Result.Select := Blend(AAccent, clWhite, 11);
    Result.IconHover := $00E9E2DC;
    Result.Danger := $002626DC;
    Result.DangerSoft := $00E2E2FE;
    Result.Line := $00EEE8E3;
    Result.Link := AAccent;
    Result.Tile := Blend(AAccent, clWhite, 12);
  end;
end;

/// The icon, or ASpare when Windows has no icon font.
function Glyph(const AIcon, ASpare: string): string;
begin
  if IconFontName <> '' then
    Result := AIcon
  else
    Result := ASpare;
end;

procedure FillRound(ACanvas: TCanvas; const R: TRect; ARadius: Integer;
  AFill, ABorder: TColor);
begin
  ACanvas.Brush.Style := bsSolid;
  ACanvas.Brush.Color := AFill;
  if ABorder = clNone then
    ACanvas.Pen.Color := AFill
  else
    ACanvas.Pen.Color := ABorder;
  ACanvas.Pen.Width := 1;
  ACanvas.RoundRect(R.Left, R.Top, R.Right, R.Bottom, ARadius, ARadius);
end;

procedure DrawGlyph(ACanvas: TCanvas; const R: TRect; const AGlyph: string;
  AColor: TColor; ASize: Integer);
var
  TextR: TRect;
begin
  if AGlyph = '' then
    Exit;
  ACanvas.Brush.Style := bsClear;
  if (IconFontName <> '') and (Ord(AGlyph[1]) >= $E000) then
    ACanvas.Font.Name := IconFontName
  else
    ACanvas.Font.Name := 'Segoe UI';
  ACanvas.Font.Height := -ASize;
  ACanvas.Font.Style := [];
  ACanvas.Font.Color := AColor;
  TextR := R;
  DrawText(ACanvas.Handle, PChar(AGlyph), -1, TextR,
    DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
end;

procedure DrawLine(ACanvas: TCanvas; const R: TRect; const AText, AFont: string;
  ASize: Integer; AColor: TColor; AStyle: TFontStyles; AFlags: Cardinal);
var
  TextR: TRect;
begin
  ACanvas.Brush.Style := bsClear;
  ACanvas.Font.Name := AFont;
  ACanvas.Font.Height := -ASize;
  ACanvas.Font.Style := AStyle;
  ACanvas.Font.Color := AColor;
  TextR := R;
  DrawText(ACanvas.Handle, PChar(AText), -1, TextR,
    AFlags or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
end;

function CleanPCName(const AText: string): string;
var
  I: Integer;
begin
  // '=' would break the saved "rawid=name" line
  Result := AText;
  for I := 1 to Length(Result) do
    if (Result[I] < ' ') or (Result[I] = '=') then
      Result[I] := ' ';
  Result := Trim(Result);
  if Length(Result) > MaxNameChars then
    Result := Trim(Copy(Result, 1, MaxNameChars));
end;

{ TRecentPopup }

constructor TRecentPopup.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  if AOwner is TRecentPicker then
    FPicker := TRecentPicker(AOwner);
  // Shown and hidden with Windows calls, never through Visible: VCL must not
  // show (and so activate) it by itself
  Visible := False;
  ControlStyle := ControlStyle + [csOpaque] - [csDoubleClicks];
  DoubleBuffered := True;
  FSel := -1;
  FHotRow := -1;
  FDownRow := -1;
  Width := MinPopupPx;
  Height := 100;
end;

procedure TRecentPopup.CreateParams(var Params: TCreateParams);
begin
  inherited CreateParams(Params);
  // A pop-up owned by the main window (Params.WndParent = ParentWindow) that
  // never becomes the active window and has no taskbar button
  Params.Style := WS_POPUP or WS_CLIPCHILDREN;
  Params.ExStyle := WS_EX_TOOLWINDOW or WS_EX_NOACTIVATE;
  Params.WindowClass.Style := Params.WindowClass.Style or CS_DROPSHADOW;
end;

procedure TRecentPopup.CreateWnd;
var
  Pref: DWORD;
begin
  inherited;
  // Windows 11: round corners like its own menus (Windows 10 says no: we
  // draw a square border then)
  FRounded := False;
  try
    Pref := DWMWCP_ROUND;
    FRounded := Succeeded(DwmSetWindowAttribute(Handle, DWMWA_WINDOW_CORNER_PREFERENCE,
      @Pref, SizeOf(Pref)));
  except
    FRounded := False;
  end;
end;

procedure TRecentPopup.SetBorderColor(AColor: TColor);
var
  Value: DWORD;
begin
  if not FRounded or not HandleAllocated then
    Exit;
  try
    Value := DWORD(ColorToRGB(AColor));
    DwmSetWindowAttribute(Handle, DWMWA_BORDER_COLOR, @Value, SizeOf(Value));
  except
    // an older Windows 11 build: its own border colour then
  end;
end;

procedure TRecentPopup.WMMouseActivate(var Message: TWMMouseActivate);
begin
  // A click in the list must not take the focus from the picker
  Message.Result := MA_NOACTIVATE;
end;

procedure TRecentPopup.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;  // Paint fills everything
end;

procedure TRecentPopup.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  ClearHot;
end;

procedure TRecentPopup.ClearHot;
begin
  if (FHotPart <> rpNone) or (FHotRow >= 0) then
  begin
    FHotPart := rpNone;
    FHotRow := -1;
    if HandleAllocated then
      Invalidate;
  end;
end;

function TRecentPopup.S(AValue: Integer): Integer;
var
  PPI: Integer;
begin
  PPI := 96;
  if FPicker <> nil then
    PPI := FPicker.CurrentPPI;
  if PPI < 96 then
    PPI := 96;
  Result := MulDiv(AValue, PPI, 96);
end;

function TRecentPopup.VisibleRows: Integer;
begin
  // At least one row: "No saved PCs yet" when the list is empty
  Result := Max(1, Min(Length(FIDs), MaxRows));
end;

function TRecentPopup.PreferredHeight: Integer;
begin
  Result := 2 * S(PadPx) + VisibleRows * S(RowPx) + S(FooterPx);
end;

procedure TRecentPopup.Reload;
var
  Keep, ID: string;
  I, N: Integer;
begin
  Keep := SelectedID;
  FIDs := nil;
  if FPicker <> nil then
  begin
    SetLength(FIDs, FPicker.ItemCount);
    N := 0;
    for I := 0 to FPicker.ItemCount - 1 do
    begin
      ID := FPicker.ItemID(I);
      if ID <> '' then
      begin
        FIDs[N] := ID;
        Inc(N);
      end;
    end;
    SetLength(FIDs, N);
  end;
  FSel := -1;
  if Keep <> '' then
    for I := 0 to High(FIDs) do
      if FIDs[I] = Keep then
      begin
        FSel := I;
        Break;
      end;
  FHotPart := rpNone;
  FHotRow := -1;
  ClampTop;
  EnsureVisible;
end;

procedure TRecentPopup.ClampTop;
begin
  FTop := EnsureRange(FTop, 0, Max(0, Length(FIDs) - VisibleRows));
end;

procedure TRecentPopup.EnsureVisible;
begin
  if FSel < 0 then
    Exit;
  if FSel < FTop then
    FTop := FSel
  else if FSel >= FTop + VisibleRows then
    FTop := FSel - VisibleRows + 1;
  ClampTop;
end;

function TRecentPopup.SelectedID: string;
begin
  if (FSel >= 0) and (FSel <= High(FIDs)) then
    Result := FIDs[FSel]
  else
    Result := '';
end;

procedure TRecentPopup.SetSel(AIndex: Integer);
begin
  if Length(FIDs) = 0 then
    Exit;
  FSel := EnsureRange(AIndex, 0, High(FIDs));
  EnsureVisible;
  if HandleAllocated then
    Invalidate;
end;

procedure TRecentPopup.MoveSel(ADelta: Integer);
begin
  if Length(FIDs) = 0 then
    Exit;
  if FSel < 0 then
  begin
    if ADelta >= 0 then
      SetSel(0)
    else
      SetSel(High(FIDs));
  end
  else
    SetSel(FSel + ADelta);
end;

procedure TRecentPopup.SelectID(const ARawID: string);
var
  I: Integer;
begin
  FSel := -1;
  for I := 0 to High(FIDs) do
    if FIDs[I] = ARawID then
    begin
      FSel := I;
      Break;
    end;
  EnsureVisible;
  if HandleAllocated then
    Invalidate;
end;

procedure TRecentPopup.SelectByLetter(AKey: Char);
var
  I, N, Start: Integer;
  Nm: string;
begin
  // The next PC (after the selected one) whose name starts with this letter
  N := Length(FIDs);
  if (N = 0) or (FPicker = nil) then
    Exit;
  Start := FSel;
  for I := 1 to N do
  begin
    Nm := FPicker.NameOf(FIDs[(Start + I + N) mod N]);
    if Nm = '' then
      Nm := FIDs[(Start + I + N) mod N];
    if (Nm <> '') and SameText(Nm[1], AKey) then
    begin
      SetSel((Start + I + N) mod N);
      Exit;
    end;
  end;
end;

procedure TRecentPopup.ScrollRows(ARows: Integer);
begin
  FTop := FTop + ARows;
  ClampTop;
  if HandleAllocated then
    Invalidate;
end;

function TRecentPopup.RowRect(ARow: Integer): TRect;
var
  Y: Integer;
begin
  Y := S(PadPx) + (ARow - FTop) * S(RowPx);
  Result := Rect(S(PadPx), Y, ClientWidth - S(PadPx), Y + S(RowPx));
end;

function TRecentPopup.ForgetRect(ARow: Integer): TRect;
var
  R: TRect;
  X, Y: Integer;
begin
  R := RowRect(ARow);
  X := R.Right - S(8) - S(IconBtnPx);
  Y := R.Top + (R.Height - S(IconBtnPx)) div 2;
  Result := Rect(X, Y, X + S(IconBtnPx), Y + S(IconBtnPx));
end;

function TRecentPopup.RenameRect(ARow: Integer): TRect;
begin
  Result := ForgetRect(ARow);
  OffsetRect(Result, -(S(IconBtnPx) + S(2)), 0);
end;

function TRecentPopup.FooterRect: TRect;
begin
  Result := Rect(0, ClientHeight - S(FooterPx), ClientWidth, ClientHeight);
end;

procedure TRecentPopup.HitTest(X, Y: Integer; out APart: TRecentPart; out ARow: Integer);
var
  P: TPoint;
  I: Integer;
begin
  APart := rpNone;
  ARow := -1;
  P := Point(X, Y);
  if FooterRect.Contains(P) then
  begin
    APart := rpSync;
    Exit;
  end;
  for I := FTop to Min(High(FIDs), FTop + VisibleRows - 1) do
    if RowRect(I).Contains(P) then
    begin
      ARow := I;
      if ForgetRect(I).Contains(P) then
        APart := rpForget
      else if RenameRect(I).Contains(P) then
        APart := rpRename
      else
        APart := rpRow;
      Exit;
    end;
end;

procedure TRecentPopup.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Part: TRecentPart;
  Row: Integer;
begin
  inherited;
  HitTest(X, Y, Part, Row);
  if Part in [rpRename, rpForget, rpSync] then
    Cursor := crHandPoint
  else
    Cursor := crDefault;
  if (Part <> FHotPart) or (Row <> FHotRow) then
  begin
    FHotPart := Part;
    FHotRow := Row;
    // Like a menu: the row under the mouse is the selected one
    if Row >= 0 then
      FSel := Row;
    Invalidate;
  end;
end;

procedure TRecentPopup.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button = mbLeft then
    HitTest(X, Y, FDownPart, FDownRow)
  else
  begin
    FDownPart := rpNone;
    FDownRow := -1;
  end;
end;

procedure TRecentPopup.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  Part: TRecentPart;
  Row: Integer;
  ID: string;
begin
  inherited;
  if (Button <> mbLeft) or (FPicker = nil) then
    Exit;
  HitTest(X, Y, Part, Row);
  // Only when released where it was pressed (dragging away cancels)
  if (Part = rpNone) or (Part <> FDownPart) or (Row <> FDownRow) then
    Exit;
  FDownPart := rpNone;
  FDownRow := -1;
  ID := '';
  if (Row >= 0) and (Row <= High(FIDs)) then
    ID := FIDs[Row];
  case Part of
    rpRow:
      if ID <> '' then
        FPicker.Pick(ID);
    rpRename:
      if ID <> '' then
        FPicker.RenameID(ID);
    rpForget:
      if ID <> '' then
        FPicker.ForgetID(ID);
    rpSync:
      FPicker.DoSync;
  end;
end;

function TRecentPopup.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
begin
  ScrollRows(-Sign(WheelDelta));
  Result := True;
end;

procedure TRecentPopup.Paint;
var
  C: TPickerColors;
  R, Row, Tile, TextR, IconR: TRect;
  I, Last, ListTop, ListH, ThumbH, ThumbTop: Integer;
  ID, Nm, Main, Sub: string;
  Ink: TColor;
  SyncHot: Boolean;
begin
  if FPicker = nil then
    Exit;
  C := PickerColors(FPicker.AccentColor);
  R := ClientRect;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := C.Back;
  Canvas.FillRect(R);
  if not FRounded then
  begin
    // Windows 10: our own thin border
    Canvas.Brush.Style := bsClear;
    Canvas.Pen.Color := C.Border;
    Canvas.Rectangle(R);
  end;

  if Length(FIDs) = 0 then
  begin
    Row := RowRect(0);
    TextR := Rect(Row.Left + S(12), Row.Top + S(6), Row.Right - S(12), Row.Top + S(26));
    DrawLine(Canvas, TextR, 'No saved PCs yet', 'Segoe UI Semibold', S(13), C.Text, [],
      DT_LEFT);
    TextR := Rect(Row.Left + S(12), Row.Top + S(25), Row.Right - S(12), Row.Top + S(43));
    DrawLine(Canvas, TextR, 'The PCs you help are added here by themselves.',
      'Segoe UI', S(12), C.Muted, [], DT_LEFT);
  end
  else
  begin
    Last := Min(High(FIDs), FTop + VisibleRows - 1);
    for I := FTop to Last do
    begin
      Row := RowRect(I);
      ID := FIDs[I];
      Nm := FPicker.NameOf(ID);
      if I = FSel then
        FillRound(Canvas, Row, S(10), C.Select, clNone);
      // The PC last picked: a small bar in the accent colour
      if ID = FPicker.PickedID then
        FillRound(Canvas, Rect(Row.Left + S(2), Row.Top + S(14), Row.Left + S(5),
          Row.Bottom - S(14)), S(3), C.Link, clNone);
      // Icon tile
      Tile := Rect(Row.Left + S(10), Row.Top + (Row.Height - S(32)) div 2,
        Row.Left + S(42), Row.Top + (Row.Height - S(32)) div 2 + S(32));
      FillRound(Canvas, Tile, S(10), C.Tile, clNone);
      if IconFontName <> '' then
        DrawGlyph(Canvas, Tile, icoPC, C.Link, S(16))
      else
        DrawGlyph(Canvas, Tile, 'PC', C.Link, S(11));
      // Name (or the ID when it has none) and the ID below it
      if Nm <> '' then
      begin
        Main := Nm;
        Sub := FormatReachID(ID);
      end
      else
      begin
        Main := FormatReachID(ID);
        Sub := 'No name yet';
      end;
      TextR := Rect(Tile.Right + S(12), Row.Top + S(5), RenameRect(I).Left - S(6),
        Row.Top + S(26));
      DrawLine(Canvas, TextR, Main, 'Segoe UI Semibold', S(13), C.Text, [], DT_LEFT);
      TextR := Rect(Tile.Right + S(12), Row.Top + S(25), RenameRect(I).Left - S(6),
        Row.Top + S(43));
      DrawLine(Canvas, TextR, Sub, 'Segoe UI', S(12), C.Muted, [], DT_LEFT);
      // Rename and forget
      IconR := RenameRect(I);
      if (FHotRow = I) and (FHotPart = rpRename) then
        FillRound(Canvas, IconR, S(8), C.IconHover, clNone);
      if I = FSel then
        Ink := C.Text
      else
        Ink := C.Muted;
      DrawGlyph(Canvas, IconR, Glyph(icoEdit, '...'), Ink, S(14));
      IconR := ForgetRect(I);
      if (FHotRow = I) and (FHotPart = rpForget) then
      begin
        FillRound(Canvas, IconR, S(8), C.DangerSoft, clNone);
        Ink := C.Danger;
      end;
      DrawGlyph(Canvas, IconR, Glyph(icoForget, 'x'), Ink, S(12));
    end;
    // Scroll bar when not all PCs fit
    if Length(FIDs) > VisibleRows then
    begin
      ListTop := S(PadPx) + S(4);
      ListH := VisibleRows * S(RowPx) - S(8);
      ThumbH := Max(S(24), ListH * VisibleRows div Length(FIDs));
      ThumbTop := ListTop + (ListH - ThumbH) * FTop div (Length(FIDs) - VisibleRows);
      FillRound(Canvas, Rect(ClientWidth - S(5), ThumbTop, ClientWidth - S(2),
        ThumbTop + ThumbH), S(3), C.Border, clNone);
    end;
  end;

  // Footer: how sync stands, and the way to set it up
  R := FooterRect;
  SyncHot := FHotPart = rpSync;
  if SyncHot then
  begin
    Canvas.Brush.Style := bsSolid;
    Canvas.Brush.Color := C.Hover;
    Canvas.FillRect(Rect(R.Left + 1, R.Top + 1, R.Right - 1, R.Bottom - 1));
  end;
  Canvas.Pen.Color := C.Line;
  Canvas.MoveTo(R.Left + S(10), R.Top);
  Canvas.LineTo(R.Right - S(10), R.Top);
  IconR := Rect(R.Left + S(14), R.Top, R.Left + S(36), R.Bottom);
  DrawGlyph(Canvas, IconR, Glyph(icoSync, ''), C.Link, S(16));
  if FPicker.SyncText <> '' then
  begin
    TextR := Rect(R.Left + S(44), R.Top + S(8), R.Right - S(12), R.Top + S(27));
    DrawLine(Canvas, TextR, FPicker.SyncText, 'Segoe UI', S(12), C.Muted, [], DT_LEFT);
    TextR := Rect(R.Left + S(44), R.Top + S(28), R.Right - S(12), R.Top + S(49));
  end
  else
    TextR := Rect(R.Left + S(44), R.Top, R.Right - S(12), R.Bottom);
  if SyncHot then
    DrawLine(Canvas, TextR, 'Sync with my other PCs...', 'Segoe UI Semibold', S(12),
      C.Link, [fsUnderline], DT_LEFT)
  else
    DrawLine(Canvas, TextR, 'Sync with my other PCs...', 'Segoe UI Semibold', S(12),
      C.Link, [], DT_LEFT);
  Canvas.Brush.Style := bsSolid;
end;

{ TRecentPicker }

constructor TRecentPicker.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque] - [csDoubleClicks, csAcceptsControls];
  DoubleBuffered := True;
  TabStop := True;
  Width := 308;
  Height := 32;
  Cursor := crHandPoint;
  FAccent := clrDefaultAccent;
  Hint := 'Your saved PCs: pick one to fill in its ID, rename it or forget it';
  FPopup := TRecentPopup.Create(Self);
  FAppEvents := TApplicationEvents.Create(Self);
  FAppEvents.OnMessage := AppMessage;
  FAppEvents.OnDeactivate := AppDeactivate;
end;

destructor TRecentPicker.Destroy;
begin
  if FAppEvents <> nil then
  begin
    FAppEvents.OnMessage := nil;
    FAppEvents.OnDeactivate := nil;
  end;
  FItems := nil;
  inherited;
end;

function TRecentPicker.ItemCount: Integer;
begin
  // While the window is being destroyed its list may be freed already
  if (FItems = nil) or (csDestroying in ComponentState) then
    Result := 0
  else
    Result := FItems.Count;
end;

function TRecentPicker.ItemID(AIndex: Integer): string;
begin
  Result := '';
  if (AIndex < 0) or (AIndex >= ItemCount) then
    Exit;
  Result := Trim(FItems.Names[AIndex]);
  if (Result = '') and (Pos('=', FItems[AIndex]) = 0) then
    Result := Trim(FItems[AIndex]);  // a line with just an ID
end;

function TRecentPicker.ItemName(AIndex: Integer): string;
begin
  Result := '';
  if (AIndex < 0) or (AIndex >= ItemCount) then
    Exit;
  if Pos('=', FItems[AIndex]) > 0 then
    Result := Trim(FItems.ValueFromIndex[AIndex]);
end;

function TRecentPicker.IndexOfID(const ARawID: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  if ARawID = '' then
    Exit;
  for I := 0 to ItemCount - 1 do
    if ItemID(I) = ARawID then
      Exit(I);
end;

function TRecentPicker.NameOf(const ARawID: string): string;
begin
  Result := ItemName(IndexOfID(ARawID));
end;

procedure TRecentPicker.SetItems(AValue: TStrings);
begin
  FItems := AValue;
  Refresh;
end;

procedure TRecentPicker.SetSyncText(const AValue: string);
begin
  if FSyncText <> AValue then
  begin
    FSyncText := AValue;
    if DroppedDown then
      FPopup.Invalidate;
  end;
end;

procedure TRecentPicker.SetPickedID(const AValue: string);
begin
  if FPickedID <> AValue then
  begin
    FPickedID := AValue;
    Invalidate;
  end;
end;

procedure TRecentPicker.SetAccent(AValue: TColor);
begin
  if FAccent <> AValue then
  begin
    FAccent := AValue;
    Invalidate;
    if DroppedDown then
      FPopup.Invalidate;
  end;
end;

procedure TRecentPicker.Refresh;
begin
  // The picked PC may have been forgotten (here or on another PC)
  if (FPickedID <> '') and (IndexOfID(FPickedID) < 0) then
    FPickedID := '';
  Invalidate;
  if DroppedDown then
  begin
    FPopup.Reload;
    PlacePopup;
    FPopup.Invalidate;
  end;
end;

function TRecentPicker.DroppedDown: Boolean;
begin
  Result := (FPopup <> nil) and FPopup.HandleAllocated and
    IsWindowVisible(FPopup.Handle);
end;

procedure TRecentPicker.PlacePopup;
var
  P: TPoint;
  W, H, Gap: Integer;
  Work: TRect;
begin
  // Below the picker, as wide as it is (at least 300 px); above it when there
  // is no room below; always on the picker's screen
  Gap := FPopup.S(4);
  W := Max(Width, FPopup.S(MinPopupPx));
  H := FPopup.PreferredHeight;
  Work := Screen.MonitorFromWindow(Handle).WorkareaRect;
  if H > Work.Height then
    H := Work.Height;
  P := ClientToScreen(Point(0, Height + Gap));
  if P.Y + H > Work.Bottom then
    P.Y := ClientToScreen(Point(0, 0)).Y - Gap - H;
  if P.Y < Work.Top then
    P.Y := Work.Top;
  if P.X + W > Work.Right then
    P.X := Work.Right - W;
  if P.X < Work.Left then
    P.X := Work.Left;
  FPopup.SetBounds(P.X, P.Y, W, H);
  if FPopup.HandleAllocated then
    SetWindowPos(FPopup.Handle, HWND_TOP, P.X, P.Y, W, H, SWP_NOACTIVATE);
end;

procedure TRecentPicker.DropDown;
var
  Form: TCustomForm;
begin
  if DroppedDown or (csDestroying in ComponentState) or not HandleAllocated or
     not Enabled then
    Exit;
  Form := GetParentForm(Self);
  if (Form = nil) or not Form.HandleAllocated then
    Exit;
  if CanFocus and not Focused then
    SetFocus;
  // Owned by the main window, so it stays above it. A new day / night style
  // makes the main window anew: then the list needs a new owner too.
  if FPopup.ParentWindow <> Form.Handle then
  begin
    FPopup.ParentWindow := 0;
    FPopup.ParentWindow := Form.Handle;
  end;
  FPopup.Reload;
  FPopup.SelectID(FPickedID);
  PlacePopup;
  FPopup.HandleNeeded;
  FPopup.SetBorderColor(PickerColors(FAccent).Border);
  SetWindowPos(FPopup.Handle, HWND_TOP, FPopup.Left, FPopup.Top, FPopup.Width,
    FPopup.Height, SWP_NOACTIVATE or SWP_SHOWWINDOW);
  FPopup.Invalidate;
  Invalidate;
end;

procedure TRecentPicker.CloseUp;
begin
  if not DroppedDown then
    Exit;
  ShowWindow(FPopup.Handle, SW_HIDE);
  FPopup.ClearHot;
  Invalidate;
end;

procedure TRecentPicker.Pick(const ARawID: string);
begin
  CloseUp;
  if IndexOfID(ARawID) < 0 then
    Exit;  // gone meanwhile
  FPickedID := ARawID;
  Invalidate;
  if Assigned(FOnPick) then
    FOnPick(Self, ARawID);
end;

procedure TRecentPicker.RenameID(const ARawID: string);
var
  I: Integer;
  Nm: string;
begin
  CloseUp;
  I := IndexOfID(ARawID);
  if I < 0 then
    Exit;
  Nm := ItemName(I);
  if not InputQuery('Rename saved PC', 'A name for ' + FormatReachID(ARawID) + ':', Nm) then
    Exit;
  Nm := CleanPCName(Nm);
  // The list may have changed while the box was open (synced from another PC)
  I := IndexOfID(ARawID);
  if (I < 0) or (FItems = nil) then
    Exit;
  if ItemName(I) = Nm then
    Exit;
  FItems[I] := ARawID + '=' + Nm;
  Invalidate;
  if Assigned(FOnChanged) then
    FOnChanged(Self);
end;

procedure TRecentPicker.ForgetID(const ARawID: string);
var
  I: Integer;
  Who: string;
begin
  CloseUp;
  I := IndexOfID(ARawID);
  if I < 0 then
    Exit;
  if ItemName(I) <> '' then
    Who := ItemName(I) + ' (' + FormatReachID(ARawID) + ')'
  else
    Who := FormatReachID(ARawID);
  if ReachMessageDlg('Forget ' + Who + '?' + sLineBreak + sLineBreak +
    'It is taken off your saved PCs. When sync is on, also on your other PCs. ' +
    'You can still connect to it by typing its ID.', mtConfirmation, [mbYes, mbNo], 0,
    mbNo) <> mrYes then
    Exit;
  I := IndexOfID(ARawID);
  if (I < 0) or (FItems = nil) then
    Exit;
  FItems.Delete(I);
  if FPickedID = ARawID then
    FPickedID := '';
  Invalidate;
  if Assigned(FOnChanged) then
    FOnChanged(Self);
end;

procedure TRecentPicker.DoSync;
begin
  CloseUp;
  if Assigned(FOnSync) then
    FOnSync(Self);
end;

procedure TRecentPicker.AppMessage(var Msg: TMsg; var Handled: Boolean);
begin
  // A click anywhere but in the list or on the picker closes the list (the
  // click itself still does what it does)
  if not DroppedDown then
    Exit;
  case Msg.message of
    WM_LBUTTONDOWN, WM_RBUTTONDOWN, WM_MBUTTONDOWN,
    WM_NCLBUTTONDOWN, WM_NCRBUTTONDOWN, WM_NCMBUTTONDOWN:
      if (Msg.hwnd <> FPopup.Handle) and (Msg.hwnd <> Handle) then
        CloseUp;
  end;
end;

procedure TRecentPicker.AppDeactivate(Sender: TObject);
begin
  CloseUp;
end;

procedure TRecentPicker.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHover := True;
  Invalidate;
end;

procedure TRecentPicker.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHover := False;
  Invalidate;
end;

procedure TRecentPicker.CMEnabledChanged(var Message: TMessage);
begin
  inherited;
  if not Enabled then
    CloseUp;
  Invalidate;
end;

procedure TRecentPicker.CMParentColorChanged(var Message: TMessage);
begin
  // The card behind changed colour: day / night was switched (ThemeForm)
  inherited;
  Invalidate;
end;

procedure TRecentPicker.CMStyleChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TRecentPicker.CMWantSpecialKey(var Message: TCMWantSpecialKey);
begin
  // While the list is open, Enter and Escape are for the list, not the window
  if DroppedDown and ((Message.CharCode = VK_RETURN) or (Message.CharCode = VK_ESCAPE)) then
    Message.Result := 1
  else
    inherited;
end;

procedure TRecentPicker.WMGetDlgCode(var Message: TWMGetDlgCode);
begin
  inherited;
  Message.Result := Message.Result or DLGC_WANTARROWS;
end;

procedure TRecentPicker.WMSetFocus(var Message: TWMSetFocus);
begin
  inherited;
  Invalidate;
end;

procedure TRecentPicker.WMKillFocus(var Message: TWMKillFocus);
begin
  inherited;
  if not (csDestroying in ComponentState) then
  begin
    CloseUp;
    Invalidate;
  end;
end;

procedure TRecentPicker.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if Button <> mbLeft then
    Exit;
  if DroppedDown then
    CloseUp
  else
    DropDown;
end;

procedure TRecentPicker.KeyDown(var Key: Word; Shift: TShiftState);
var
  ID: string;
begin
  inherited;
  if Key = 0 then
    Exit;
  if DroppedDown then
  begin
    ID := FPopup.SelectedID;
    case Key of
      VK_UP:
        if ssAlt in Shift then
          CloseUp
        else
          FPopup.MoveSel(-1);
      VK_DOWN:
        if ssAlt in Shift then
          CloseUp
        else
          FPopup.MoveSel(1);
      VK_PRIOR:
        FPopup.MoveSel(-FPopup.VisibleRows);
      VK_NEXT:
        FPopup.MoveSel(FPopup.VisibleRows);
      VK_HOME:
        FPopup.SetSel(0);
      VK_END:
        FPopup.SetSel(MaxInt);
      VK_RETURN:
        if ID <> '' then
          Pick(ID)
        else
          CloseUp;
      VK_ESCAPE, VK_F4:
        CloseUp;
      VK_F2:
        if ID <> '' then
          RenameID(ID);
      VK_DELETE:
        if ID <> '' then
          ForgetID(ID);
    else
      Exit;
    end;
    Key := 0;
  end
  else if (Key = VK_F4) or (Key = VK_SPACE) or (Key = VK_RETURN) or (Key = VK_DOWN) or
     ((Key = VK_UP) and (ssAlt in Shift)) then
  begin
    DropDown;
    Key := 0;
  end;
end;

procedure TRecentPicker.KeyPress(var Key: Char);
begin
  inherited;
  if DroppedDown and (Key > ' ') then
  begin
    FPopup.SelectByLetter(Key);
    Key := #0;
  end
  else if Key = ' ' then
    Key := #0;  // Space opened the list (KeyDown); no beep
end;

function TRecentPicker.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
begin
  if DroppedDown then
  begin
    FPopup.ScrollRows(-Sign(WheelDelta));
    Result := True;
  end
  else
    Result := inherited DoMouseWheel(Shift, WheelDelta, MousePos);
end;

procedure TRecentPicker.Paint;
var
  C: TPickerColors;
  R, TextR, PillR: TRect;
  Back, Fill, Border, Ink: TColor;
  X, I, W: Integer;
  Main, Sub, CountText: string;

  function Px(AValue: Integer): Integer;
  begin
    Result := MulDiv(AValue, Max(96, CurrentPPI), 96);
  end;

begin
  C := PickerColors(FAccent);
  R := ClientRect;
  // The corners show the card behind
  Back := C.Back;
  if Parent <> nil then
  begin
    Back := TControlAccess(Parent).Color;
    if Back < 0 then
      Back := StyleServices.GetSystemColor(Back);
  end;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := Back;
  Canvas.FillRect(R);

  if FHover and Enabled then
    Fill := C.FieldHover
  else
    Fill := C.Field;
  if Enabled and (Focused or DroppedDown) then
    Border := C.Link
  else
    Border := C.Border;
  FillRound(Canvas, R, Px(10), Fill, Border);
  if Enabled and (Focused or DroppedDown) then
  begin
    // A second line inside: the focus ring
    Canvas.Brush.Style := bsClear;
    Canvas.Pen.Color := Border;
    Canvas.RoundRect(R.Left + 1, R.Top + 1, R.Right - 1, R.Bottom - 1, Px(8), Px(8));
  end;
  if Enabled then
    Ink := C.Text
  else
    Ink := C.Muted;

  // Icon
  X := Px(10);
  if IconFontName <> '' then
  begin
    DrawGlyph(Canvas, Rect(X, 0, X + Px(18), Height), icoPC, C.Muted, Px(15));
    Inc(X, Px(18) + Px(8));
  end;

  // The PC picked, or "Saved PCs" with how many there are
  TextR := Rect(X, 0, Width - Px(34), Height);
  I := IndexOfID(FPickedID);
  if I >= 0 then
  begin
    Main := ItemName(I);
    Sub := FormatReachID(FPickedID);
    if Main = '' then
    begin
      Main := Sub;
      Sub := '';
    end;
    DrawLine(Canvas, TextR, Main, 'Segoe UI Semibold', Px(13), Ink, [], DT_LEFT);
    if Sub <> '' then
    begin
      W := Canvas.TextWidth(Main) + Px(8);
      if TextR.Left + W + Px(40) < TextR.Right then
        DrawLine(Canvas, Rect(TextR.Left + W, 0, TextR.Right, Height), Sub, 'Segoe UI',
          Px(12), C.Muted, [], DT_LEFT);
    end;
  end
  else
  begin
    DrawLine(Canvas, TextR, 'Saved PCs', 'Segoe UI', Px(13), Ink, [], DT_LEFT);
    if ItemCount > 0 then
    begin
      W := Canvas.TextWidth('Saved PCs') + Px(8);
      CountText := IntToStr(ItemCount);
      Canvas.Font.Name := 'Segoe UI Semibold';
      Canvas.Font.Height := -Px(11);
      PillR := Rect(TextR.Left + W, (Height - Px(18)) div 2,
        TextR.Left + W + Canvas.TextWidth(CountText) + Px(12), (Height - Px(18)) div 2 + Px(18));
      if PillR.Right < TextR.Right then
      begin
        FillRound(Canvas, PillR, Px(18), C.Line, clNone);
        DrawLine(Canvas, PillR, CountText, 'Segoe UI Semibold', Px(11), C.Muted, [],
          DT_CENTER);
      end;
    end;
  end;

  // Chevron
  if DroppedDown then
    DrawGlyph(Canvas, Rect(Width - Px(30), 0, Width - Px(8), Height),
      Glyph(icoUp, '^'), C.Muted, Px(11))
  else
    DrawGlyph(Canvas, Rect(Width - Px(30), 0, Width - Px(8), Height),
      Glyph(icoDown, 'v'), C.Muted, Px(11));
  Canvas.Brush.Style := bsSolid;
end;

end.
