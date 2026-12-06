unit ReachChrome;

{ The Windows 11 look of Reach Out's own windows (the main window and a
  helped PC's window of its own): no classic caption bar, but one title bar
  of about 44 pixels drawn by Reach itself, with the app's mark, the title or
  the tabs of the helped PCs, the Options and Help menus and the Windows 11
  caption buttons (minimize, maximize, close).

  - TChromeTitleBar is that bar (a child window at the top of the form).
  - TWindowChrome hooks the form's messages: it takes the caption out of the
    frame (WM_NCCALCSIZE) but keeps the sizeable border, so resizing, Snap,
    Aero Shake and the shadow keep working; it tells Windows where the drag
    area and the maximize button are (WM_NCHITTEST: HTCAPTION, HTMAXBUTTON,
    so Windows 11 Snap Layouts open over our maximize button), and it shows
    the window menu on a right-click or Alt+Space.

  Windows 11 22H2 and later: Mica behind the title bar (DWMWA_SYSTEMBACKDROP_
  TYPE), rounded corners (DWMWA_WINDOW_CORNER_PREFERENCE) and a dark frame at
  night (DWMWA_USE_IMMERSIVE_DARK_MODE). Every call is checked at run time:
  on Windows 10 (or when a call fails) the bar is painted in the flat page
  colour instead, and the window still has its own title bar.

  The bar paints through a buffered paint with real alpha (DrawThemeTextEx
  with DTT_COMPOSITED, GDI+ for shapes), because GDI alone would leave the
  text see-through on Mica.

  WS_SYSMENU is taken off the window while the chrome is on: with it, the
  Desktop Window Manager would draw its own caption buttons over ours. The
  window menu is still there (right-click the title bar, Alt+Space), and the
  taskbar still minimizes and restores the window. }

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Menus;

type
  /// What lies under a point of the title bar.
  TChromeHit = (chNone, chMenu, chTab, chTabClose, chMin, chMax, chClose);

  /// One tab in the title bar (a helped PC, or Reach Out itself).
  TChromeTab = record
    Caption: string;
    Glyph: string;     // an icon font character before the caption ('' = none)
    Dot: TColor;       // a status dot before the caption (clNone = none)
    Closable: Boolean; // an x to close it
  end;

  TChromeIndexEvent = procedure(Sender: TObject; AIndex: Integer) of object;
  /// AIndex: which menu or tab; APos: where a menu should open (screen).
  TChromePopupEvent = procedure(Sender: TObject; AIndex: Integer;
    const APos: TPoint) of object;

  TChromeTitleBar = class(TCustomControl)
  private
    FTitle: string;
    FMenus: TArray<string>;       // the menus shown now
    FPlainMenus: TArray<string>;  // from SetMenus (without a MainMenu)
    // With a TMainMenu: its visible top items are the menus (FMenus follows)
    FMainMenu: TMainMenu;
    FMenuItems: TArray<TMenuItem>;  // the top item behind each of FMenus
    FMenusVisible: Boolean;         // False: no menus at all (being helped)
    FTabs: TArray<TChromeTab>;
    FActiveTab: Integer;
    FActiveTabColor: TColor;  // fill of the chosen tab: the colour below it
    FMica: Boolean;           // the background stays see-through (Mica)
    FWindowActive: Boolean;
    FShowCaptionButtons: Boolean;
    // Where everything is (Layout), in this control's coordinates
    FTileRect, FTitleRect, FMinRect, FMaxRect, FCloseRect: TRect;
    FMenuRects, FTabRects, FTabCloseRects: TArray<TRect>;
    FHotHit: TChromeHit;
    FHotIndex: Integer;
    FDownHit: TChromeHit;
    FDownIndex: Integer;
    FMaxHot, FMaxDown: Boolean;  // set by TWindowChrome (the button is non-client)
    FOpenMenu: Integer;          // menu shown right now (lit), -1 = none
    FIgnoreMenu: Integer;        // its button was clicked to close it again
    FOnMenu: TChromePopupEvent;
    FOnTabClick: TChromeIndexEvent;
    FOnTabClose: TChromeIndexEvent;
    FOnTabMenu: TChromePopupEvent;
    procedure Layout;
    function S(AValue: Integer): Integer;
    procedure SetTitle(const AValue: string);
    procedure SetActiveTab(AValue: Integer);
    procedure SetMica(AValue: Boolean);
    procedure SetWindowActive(AValue: Boolean);
    procedure SetActiveTabColor(AValue: TColor);
    procedure SetMainMenu(AValue: TMainMenu);
    procedure SetMenusVisible(AValue: Boolean);
    procedure PopupItem(AItem: TMenuItem; const APos: TPoint);
    procedure SetHot(AHit: TChromeHit; AIndex: Integer);
    procedure PaintTo(ADC: HDC);
    procedure WMPaint(var Message: TWMPaint); message WM_PAINT;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMNCHitTest(var Message: TWMNCHitTest); message WM_NCHITTEST;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
  protected
    procedure Resize; override;
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    /// What is at P (this control's coordinates); AIndex for a menu or tab.
    function HitAt(const P: TPoint; out AIndex: Integer): TChromeHit;
    /// The menus after the title (captions may carry an & for Alt+letter).
    procedure SetMenus(const ACaptions: array of string);
    /// Shows MainMenu's visible top items again after items were added,
    /// removed, renamed, hidden or shown.
    procedure RefreshMenus;
    /// The menu whose caption has Alt+AKey (&O for Options), -1 = none.
    function MenuIndexOfKey(AKey: Char): Integer;
    /// The tabs; none = the title is shown instead.
    procedure SetTabs(const ATabs: TArray<TChromeTab>);
    function TabCount: Integer;
    /// Opens menu AIndex as if it was clicked (Alt+O, Alt+H).
    procedure OpenMenu(AIndex: Integer);
    /// The maximize button's look, from the form's non-client messages.
    procedure SetMaxState(AHot, ADown: Boolean);
    /// The height this bar should have (44 pixels at 96 DPI).
    function PreferredHeight: Integer;
    property MaxRect: TRect read FMaxRect;
    property Title: string read FTitle write SetTitle;
    property ActiveTab: Integer read FActiveTab write SetActiveTab;
    property ActiveTabColor: TColor read FActiveTabColor write SetActiveTabColor;
    property Mica: Boolean read FMica write SetMica;
    property WindowActive: Boolean read FWindowActive write SetWindowActive;
    property ShowCaptionButtons: Boolean read FShowCaptionButtons write FShowCaptionButtons;
    /// The menus in the bar: the visible top items of this menu, each opening
    /// its own items under it (the form's Menu stays nil: no classic menu bar).
    /// A top item's OnClick runs just before its items open.
    property MainMenu: TMainMenu read FMainMenu write SetMainMenu;
    /// False hides all the menus (and MenuIndexOfKey finds none).
    property MenusVisible: Boolean read FMenusVisible write SetMenusVisible;
    /// A menu was clicked: show it at APos (only without MainMenu).
    property OnMenu: TChromePopupEvent read FOnMenu write FOnMenu;
    property OnTabClick: TChromeIndexEvent read FOnTabClick write FOnTabClick;
    /// The x of a tab, or a middle click on it.
    property OnTabClose: TChromeIndexEvent read FOnTabClose write FOnTabClose;
    /// A right-click on a tab.
    property OnTabMenu: TChromePopupEvent read FOnTabMenu write FOnTabMenu;
  end;

  TWindowChrome = class(TComponent)
  private
    FForm: TForm;
    FBar: TChromeTitleBar;
    FOldProc: TWndMethod;
    FEnabled: Boolean;
    FMica: Boolean;
    FTracking: Boolean;
    procedure FormWndProc(var Message: TMessage);
    function ClientHit(const AScreen: TPoint): Integer;
    function ResizeBand: Integer;
    function ExtendFrame: HRESULT;
  public
    constructor CreateFor(AForm: TForm; ABar: TChromeTitleBar);
    destructor Destroy; override;
    /// True while the form has our title bar: a window of its own with a
    /// sizeable border (not in a tab, not full screen).
    function Usable: Boolean;
    /// Applies the frame, Mica, the corners and day / night to the window and
    /// shows or hides the bar. Call after the window was (re)made, when the
    /// look switched and after full screen or moving it in or out of a tab.
    procedure Apply;
    /// The window menu (Restore, Move, Size, Minimize, Maximize, Close) at
    /// APos (screen); the title bar's left edge when APos is (-1, -1).
    procedure ShowSystemMenu(const APos: TPoint);
    property Bar: TChromeTitleBar read FBar;
    /// Mica is showing behind the title bar.
    property Mica: Boolean read FMica;
  end;

/// The Windows build this runs on (e.g. 22631).
function WindowsBuild: Integer;

implementation

uses
  System.Math, System.UITypes, Winapi.UxTheme, Winapi.DwmApi, Winapi.GDIPAPI,
  Winapi.GDIPOBJ, System.StrUtils, ReachTheme, ReachUi, ReachButtons;

const
  BarHeight96 = 44;
  CapButtonW96 = 46;
  // Windows 11 caption glyphs in the icon font
  glyphMin = #$E921;
  glyphMax = #$E922;
  glyphRestore = #$E923;
  glyphClose = #$E8BB;
  CloseRed = $001C2BC4;  // #C42B1C, Windows' own close button colour
  DWMSBT_MAINWINDOW = 2;
  DWMWCP_ROUND = 2;

var
  GBufferedPaint: Boolean;

function WindowsBuild: Integer;
begin
  Result := TOSVersion.Build;
end;

function RGBOf(AColor: TColor): TColor;
begin
  Result := ColorToRGB(AColor);
end;

function Argb(AColor: TColor; AAlpha: Byte): TGPColor;
var
  C: TColor;
begin
  C := RGBOf(AColor);
  Result := MakeColor(AAlpha, GetRValue(C), GetGValue(C), GetBValue(C));
end;

procedure FillRoundGp(G: TGPGraphics; const R: TRect; ARadius: Single;
  AColor: TGPColor; ATopOnly: Boolean = False);
var
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  D: Single;
begin
  Path := TGPGraphicsPath.Create;
  try
    D := ARadius * 2;
    if D < 1 then
      Path.AddRectangle(MakeRect(R.Left * 1.0, R.Top, R.Width, R.Height))
    else
    begin
      Path.AddArc(R.Left * 1.0, R.Top, D, D, 180, 90);
      Path.AddArc(R.Right - D, R.Top, D, D, 270, 90);
      if ATopOnly then
      begin
        Path.AddLine(R.Right * 1.0, R.Bottom * 1.0, R.Left * 1.0, R.Bottom * 1.0);
      end
      else
      begin
        Path.AddArc(R.Right - D, R.Bottom - D, D, D, 0, 90);
        Path.AddArc(R.Left * 1.0, R.Bottom - D, D, D, 90, 90);
      end;
      Path.CloseFigure;
    end;
    Brush := TGPSolidBrush.Create(AColor);
    try
      G.FillPath(Brush, Path);
    finally
      Brush.Free;
    end;
  finally
    Path.Free;
  end;
end;

/// Text with real alpha on the buffered paint (falls back to plain GDI).
procedure DrawAlphaText(ADC: HDC; ATheme: HTHEME; const AText: string; R: TRect;
  AFlags: Cardinal; AColor: TColor; const AFont: string; AHeight: Integer;
  ABold: Boolean = False);
var
  F, OldF: HFONT;
  Opts: TDTTOpts;
  W: Integer;
begin
  if AText = '' then
    Exit;
  if ABold then
    W := FW_SEMIBOLD
  else
    W := FW_NORMAL;
  F := CreateFont(-AHeight, 0, 0, 0, W, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
    CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, PChar(AFont));
  OldF := SelectObject(ADC, F);
  try
    if ATheme <> 0 then
    begin
      FillChar(Opts, SizeOf(Opts), 0);
      Opts.dwSize := SizeOf(Opts);
      Opts.dwFlags := DTT_COMPOSITED or DTT_TEXTCOLOR;
      Opts.crText := RGBOf(AColor);
      DrawThemeTextEx(ATheme, ADC, 0, 0, PChar(AText), Length(AText), AFlags, R, Opts);
    end
    else
    begin
      SetBkMode(ADC, TRANSPARENT);
      SetTextColor(ADC, RGBOf(AColor));
      DrawText(ADC, PChar(AText), Length(AText), R, AFlags);
    end;
  finally
    SelectObject(ADC, OldF);
    DeleteObject(F);
  end;
end;

function MeasureText(const AText, AFont: string; AHeight: Integer; ABold: Boolean): Integer;
var
  DC: HDC;
  F, OldF: HFONT;
  R: TRect;
  W: Integer;
begin
  Result := 0;
  if AText = '' then
    Exit;
  if ABold then
    W := FW_SEMIBOLD
  else
    W := FW_NORMAL;
  DC := CreateCompatibleDC(0);
  try
    F := CreateFont(-AHeight, 0, 0, 0, W, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
      CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, PChar(AFont));
    OldF := SelectObject(DC, F);
    R := Rect(0, 0, 0, 0);
    DrawText(DC, PChar(AText), Length(AText), R, DT_CALCRECT or DT_SINGLELINE or DT_NOPREFIX);
    Result := R.Width;
    SelectObject(DC, OldF);
    DeleteObject(F);
  finally
    DeleteDC(DC);
  end;
end;

function StripAmp(const S: string): string;
begin
  Result := StringReplace(StringReplace(S, '&&', #1, [rfReplaceAll]), '&', '',
    [rfReplaceAll]);
  Result := StringReplace(Result, #1, '&', [rfReplaceAll]);
end;

{ TChromeTitleBar }

constructor TChromeTitleBar.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque] - [csDoubleClicks, csSetCaption];
  DoubleBuffered := False;  // WMPaint buffers itself, with alpha
  FActiveTab := -1;
  FActiveTabColor := clNone;
  FWindowActive := True;
  FShowCaptionButtons := True;
  FHotIndex := -1;
  FDownIndex := -1;
  FOpenMenu := -1;
  FIgnoreMenu := -1;
  FMenusVisible := True;
  ShowHint := True;
  Height := BarHeight96;
  if not GBufferedPaint then
    GBufferedPaint := Succeeded(BufferedPaintInit);
end;

function TChromeTitleBar.S(AValue: Integer): Integer;
begin
  Result := UiScale(Self, AValue);
end;

function TChromeTitleBar.PreferredHeight: Integer;
begin
  Result := S(BarHeight96);
end;

procedure TChromeTitleBar.SetTitle(const AValue: string);
begin
  if FTitle <> AValue then
  begin
    FTitle := AValue;
    Layout;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.SetActiveTab(AValue: Integer);
begin
  if FActiveTab <> AValue then
  begin
    FActiveTab := AValue;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.SetActiveTabColor(AValue: TColor);
begin
  if FActiveTabColor <> AValue then
  begin
    FActiveTabColor := AValue;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.SetMica(AValue: Boolean);
begin
  if FMica <> AValue then
  begin
    FMica := AValue;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.SetWindowActive(AValue: Boolean);
begin
  if FWindowActive <> AValue then
  begin
    FWindowActive := AValue;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.SetMenus(const ACaptions: array of string);
var
  I: Integer;
begin
  SetLength(FPlainMenus, Length(ACaptions));
  for I := 0 to High(ACaptions) do
    FPlainMenus[I] := ACaptions[I];
  RefreshMenus;
end;

procedure TChromeTitleBar.RefreshMenus;
var
  I: Integer;
  Item: TMenuItem;
begin
  FMenus := nil;
  FMenuItems := nil;
  if FMenusVisible then
    if FMainMenu <> nil then
    begin
      for I := 0 to FMainMenu.Items.Count - 1 do
      begin
        Item := FMainMenu.Items[I];
        if not Item.Visible then
          Continue;
        FMenus := FMenus + [Item.Caption];
        FMenuItems := FMenuItems + [Item];
      end;
    end
    else
      FMenus := Copy(FPlainMenus);
  FOpenMenu := -1;
  FIgnoreMenu := -1;
  if FHotHit = chMenu then
  begin
    FHotHit := chNone;
    FHotIndex := -1;
  end;
  Layout;
  Invalidate;
end;

procedure TChromeTitleBar.SetMainMenu(AValue: TMainMenu);
begin
  if FMainMenu = AValue then
    Exit;
  if FMainMenu <> nil then
    FMainMenu.RemoveFreeNotification(Self);
  FMainMenu := AValue;
  if FMainMenu <> nil then
    FMainMenu.FreeNotification(Self);
  RefreshMenus;
end;

procedure TChromeTitleBar.SetMenusVisible(AValue: Boolean);
begin
  if FMenusVisible = AValue then
    Exit;
  FMenusVisible := AValue;
  RefreshMenus;
end;

procedure TChromeTitleBar.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if (Operation = opRemove) and (AComponent = FMainMenu) then
  begin
    FMainMenu := nil;
    RefreshMenus;
  end;
end;

function TChromeTitleBar.MenuIndexOfKey(AKey: Char): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FMenus) do
    if IsAccel(Ord(AKey), FMenus[I]) then
      Exit(I);
  Result := -1;
end;

procedure TChromeTitleBar.PopupItem(AItem: TMenuItem; const APos: TPoint);
var
  Cmd: UINT;
  Menu: TMainMenu;
begin
  // The top item first (its OnClick may fill or update its items), then its
  // items as a pop-up menu. TPM_RETURNCMD: the chosen item comes back here and
  // runs through the main menu (shortcuts, AutoCheck and OnClick as usual).
  Menu := FMainMenu;
  AItem.Click;
  if (FMainMenu <> Menu) or (AItem.Count = 0) then
    Exit;
  // VCL makes a TMainMenu's item menus with CreateMenu (a menu BAR), which
  // TrackPopupMenu does not show. Building the main menu's own handle adds
  // them to it with MF_POPUP, which turns them into pop-up menus. The form
  // once did that by itself, when it still had this menu as its Menu.
  if FMainMenu.Handle = 0 then
    Exit;
  Cmd := UINT(TrackPopupMenu(AItem.Handle, TPM_LEFTALIGN or TPM_TOPALIGN or
    TPM_LEFTBUTTON or TPM_RETURNCMD, APos.X, APos.Y, 0, PopupList.Window, nil));
  if (Cmd <> 0) and (FMainMenu = Menu) then
    FMainMenu.DispatchCommand(Word(Cmd));
end;

procedure TChromeTitleBar.SetTabs(const ATabs: TArray<TChromeTab>);
begin
  FTabs := Copy(ATabs);
  if FActiveTab >= Length(FTabs) then
    FActiveTab := High(FTabs);
  FHotHit := chNone;
  Layout;
  Invalidate;
end;

function TChromeTitleBar.TabCount: Integer;
begin
  Result := Length(FTabs);
end;

procedure TChromeTitleBar.Resize;
begin
  inherited;
  Layout;
end;

procedure TChromeTitleBar.Layout;
var
  X, I, W, TabH, TabTop, Room, Want, Each, CapW, Right: Integer;
  Widths: TArray<Integer>;
begin
  CapW := S(CapButtonW96);
  if FShowCaptionButtons then
  begin
    FCloseRect := Rect(Width - CapW, 0, Width, Height);
    FMaxRect := Rect(FCloseRect.Left - CapW, 0, FCloseRect.Left, Height);
    FMinRect := Rect(FMaxRect.Left - CapW, 0, FMaxRect.Left, Height);
    Right := FMinRect.Left - S(8);
  end
  else
  begin
    FCloseRect := Rect(0, 0, 0, 0);
    FMaxRect := FCloseRect;
    FMinRect := FCloseRect;
    Right := Width - S(8);
  end;
  X := S(14);
  FTileRect := Bounds(X, (Height - S(18)) div 2, S(18), S(18));
  Inc(X, S(18) + S(10));
  // The title, only while there are no tabs (the first tab names the app then)
  if Length(FTabs) = 0 then
  begin
    W := MeasureText(FTitle, 'Segoe UI', S(12), False);
    FTitleRect := Rect(X, 0, Min(X + W, Right), Height);
    if FTitle <> '' then
      Inc(X, W + S(14));
  end
  else
    FTitleRect := Rect(X, 0, X, Height);
  SetLength(FMenuRects, Length(FMenus));
  for I := 0 to High(FMenus) do
  begin
    W := MeasureText(StripAmp(FMenus[I]), 'Segoe UI', S(13), False) + 2 * S(10);
    FMenuRects[I] := Rect(X, (Height - S(30)) div 2, X + W, (Height - S(30)) div 2 + S(30));
    Inc(X, W + S(2));
  end;
  // Tabs, standing on the bottom edge like browser tabs
  SetLength(FTabRects, Length(FTabs));
  SetLength(FTabCloseRects, Length(FTabs));
  if Length(FTabs) > 0 then
  begin
    if Length(FMenus) > 0 then
      Inc(X, S(10));
    TabH := S(34);
    TabTop := Height - TabH;
    SetLength(Widths, Length(FTabs));
    Want := 0;
    for I := 0 to High(FTabs) do
    begin
      W := 2 * S(12) + MeasureText(FTabs[I].Caption, 'Segoe UI', S(12), False);
      if (FTabs[I].Glyph <> '') or (FTabs[I].Dot <> clNone) then
        Inc(W, S(16) + S(8));
      if FTabs[I].Closable then
        Inc(W, S(8) + S(20));
      W := Min(W, S(260));
      Widths[I] := W;
      Inc(Want, W + S(2));
    end;
    Room := Right - X;
    if (Want > Room) and (Room > 0) then
    begin
      // Too many to fit: every tab gets the same share (at least 64 pixels)
      Each := Max(S(64), Room div Length(FTabs) - S(2));
      for I := 0 to High(Widths) do
        Widths[I] := Min(Widths[I], Each);
    end;
    for I := 0 to High(FTabs) do
    begin
      FTabRects[I] := Rect(X, TabTop, X + Widths[I], Height);
      if FTabs[I].Closable then
        FTabCloseRects[I] := Rect(FTabRects[I].Right - S(8) - S(20),
          TabTop + (TabH - S(20)) div 2, FTabRects[I].Right - S(8),
          TabTop + (TabH - S(20)) div 2 + S(20))
      else
        FTabCloseRects[I] := Rect(0, 0, 0, 0);
      Inc(X, Widths[I] + S(2));
    end;
  end;
end;

function TChromeTitleBar.HitAt(const P: TPoint; out AIndex: Integer): TChromeHit;
var
  I: Integer;
begin
  AIndex := -1;
  Result := chNone;
  if FShowCaptionButtons then
  begin
    if FCloseRect.Contains(P) then
      Exit(chClose);
    if FMaxRect.Contains(P) then
      Exit(chMax);
    if FMinRect.Contains(P) then
      Exit(chMin);
  end;
  for I := 0 to High(FMenuRects) do
    if FMenuRects[I].Contains(P) then
    begin
      AIndex := I;
      Exit(chMenu);
    end;
  for I := 0 to High(FTabRects) do
    if FTabRects[I].Contains(P) then
    begin
      AIndex := I;
      if FTabCloseRects[I].Contains(P) then
        Exit(chTabClose);
      Exit(chTab);
    end;
end;

procedure TChromeTitleBar.WMNCHitTest(var Message: TWMNCHitTest);
var
  P: TPoint;
  I: Integer;
  Hit: TChromeHit;
  Form: TCustomForm;
begin
  P := ScreenToClient(Point(Message.XPos, Message.YPos));
  Hit := HitAt(P, I);
  Form := GetParentForm(Self);
  // The drag area and the maximize button belong to the form (HTCAPTION and
  // HTMAXBUTTON, see TWindowChrome); so does the thin resize band at the top
  if (Hit in [chNone, chMax]) or
     ((Hit in [chMenu, chTab, chTabClose]) and (P.Y < S(4)) and (Form <> nil) and
      Form.HandleAllocated and not IsZoomed(Form.Handle)) then
    Message.Result := HTTRANSPARENT
  else
    Message.Result := HTCLIENT;
end;

procedure TChromeTitleBar.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

procedure TChromeTitleBar.SetHot(AHit: TChromeHit; AIndex: Integer);
var
  NewHint: string;
begin
  if (AHit = FHotHit) and (AIndex = FHotIndex) then
    Exit;
  FHotHit := AHit;
  FHotIndex := AIndex;
  case AHit of
    chMin: NewHint := 'Minimize';
    chClose: NewHint := 'Close';
    chTabClose: NewHint := 'Disconnect this PC';
    chTab:
      if (AIndex >= 0) and (AIndex <= High(FTabs)) then
        NewHint := FTabs[AIndex].Caption;
  else
    NewHint := '';
  end;
  if Hint <> NewHint then
  begin
    Hint := NewHint;
    Application.CancelHint;
  end;
  Invalidate;
end;

procedure TChromeTitleBar.SetMaxState(AHot, ADown: Boolean);
begin
  if (AHot <> FMaxHot) or (ADown <> FMaxDown) then
  begin
    FMaxHot := AHot;
    FMaxDown := ADown;
    if HandleAllocated then
      InvalidateRect(Handle, @FMaxRect, False);
  end;
end;

procedure TChromeTitleBar.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FDownHit := chNone;
  SetHot(chNone, -1);
end;

procedure TChromeTitleBar.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  Hit: TChromeHit;
begin
  inherited;
  Hit := HitAt(Point(X, Y), I);
  if Hit = chMax then
    Hit := chNone;
  SetHot(Hit, I);
end;

procedure TChromeTitleBar.OpenMenu(AIndex: Integer);
var
  P: TPoint;
begin
  if (AIndex < 0) or (AIndex > High(FMenuRects)) or (AIndex > High(FMenus)) then
    Exit;
  if (AIndex > High(FMenuItems)) and not Assigned(FOnMenu) then
    Exit;
  FOpenMenu := AIndex;
  Invalidate;
  Update;
  P := ClientToScreen(Point(FMenuRects[AIndex].Left, FMenuRects[AIndex].Bottom + S(2)));
  try
    // Both return when the menu has closed
    if AIndex <= High(FMenuItems) then
      PopupItem(FMenuItems[AIndex], P)
    else
      FOnMenu(Self, AIndex, P);
  finally
    FOpenMenu := -1;
    // Closed by clicking this same menu again: do not open it right away
    if (GetAsyncKeyState(VK_LBUTTON) < 0) and HandleAllocated and
       FMenuRects[AIndex].Contains(ScreenToClient(Mouse.CursorPos)) then
      FIgnoreMenu := AIndex
    else
      FIgnoreMenu := -1;
    Invalidate;
  end;
end;

procedure TChromeTitleBar.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  Hit: TChromeHit;
begin
  inherited;
  Hit := HitAt(Point(X, Y), I);
  FDownHit := Hit;
  FDownIndex := I;
  if Button <> mbLeft then
    Exit;
  case Hit of
    chMenu:
      begin
        FDownHit := chNone;
        if FIgnoreMenu = I then
          FIgnoreMenu := -1
        else
          OpenMenu(I);
      end;
    chTab:
      begin
        FDownHit := chNone;
        if Assigned(FOnTabClick) then
          FOnTabClick(Self, I);
      end;
  end;
  Invalidate;
end;

procedure TChromeTitleBar.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  Hit, Was: TChromeHit;
  WasIndex: Integer;
  Form: TCustomForm;
begin
  inherited;
  Hit := HitAt(Point(X, Y), I);
  Was := FDownHit;
  WasIndex := FDownIndex;
  FDownHit := chNone;
  FDownIndex := -1;
  Invalidate;
  Form := GetParentForm(Self);
  if Button = mbLeft then
  begin
    if (Hit <> Was) or (I <> WasIndex) then
      Exit;
    case Hit of
      chMin:
        if Form <> nil then
          PostMessage(Form.Handle, WM_SYSCOMMAND, SC_MINIMIZE, 0);
      chClose:
        if Form <> nil then
          PostMessage(Form.Handle, WM_SYSCOMMAND, SC_CLOSE, 0);
      chTabClose:
        if Assigned(FOnTabClose) then
          FOnTabClose(Self, I);
    end;
  end
  else if (Button = mbMiddle) and (Hit in [chTab, chTabClose]) then
  begin
    // A middle click closes a tab, as in a web browser
    if Assigned(FOnTabClose) and FTabs[I].Closable then
      FOnTabClose(Self, I);
  end
  else if (Button = mbRight) and (Hit in [chTab, chTabClose]) then
  begin
    if Assigned(FOnTabMenu) then
      FOnTabMenu(Self, I, ClientToScreen(Point(X, Y)));
  end;
end;

procedure TChromeTitleBar.WMPaint(var Message: TWMPaint);
var
  PS: TPaintStruct;
  DC, MemDC: HDC;
  PB: HPAINTBUFFER;
  Params: TBPPaintParams;
  R: TRect;
begin
  DC := BeginPaint(Handle, PS);
  try
    R := ClientRect;
    PB := 0;
    MemDC := 0;
    if GBufferedPaint then
    begin
      FillChar(Params, SizeOf(Params), 0);
      Params.cbSize := SizeOf(Params);
      Params.dwFlags := BPPF_ERASE;
      PB := BeginBufferedPaint(DC, R, BPBF_TOPDOWNDIB, @Params, MemDC);
    end;
    if PB <> 0 then
    begin
      try
        PaintTo(MemDC);
      finally
        EndBufferedPaint(PB, True);
      end;
    end
    else
      PaintTo(DC);
  finally
    EndPaint(Handle, PS);
  end;
end;

procedure TChromeTitleBar.PaintTo(ADC: HDC);
var
  G: TGPGraphics;
  Theme: HTHEME;
  Ink, Muted, Back, Fill: TColor;
  HoverA, DownA: Byte;
  HoverBase: TColor;
  I: Integer;
  R, TR: TRect;
  Glyph: string;
  Pen: TGPPen;
  Stroke: TGPColor;
  HasIcons: Boolean;

  procedure HoverFill(const ARect: TRect; ADown: Boolean; ARadius: Integer);
  begin
    if ADown then
      FillRoundGp(G, ARect, ARadius, Argb(HoverBase, DownA))
    else
      FillRoundGp(G, ARect, ARadius, Argb(HoverBase, HoverA));
  end;

  procedure CaptionButton(const ARect: TRect; const AGlyph: string; AHot, ADown,
    AIsClose: Boolean);
  var
    C: TColor;
  begin
    C := Ink;
    if AIsClose and (AHot or ADown) then
    begin
      if ADown then
        FillRoundGp(G, ARect, 0, Argb(CloseRed, 220))
      else
        FillRoundGp(G, ARect, 0, Argb(CloseRed, 255));
      C := clWhite;
    end
    else if AHot or ADown then
      HoverFill(ARect, ADown, 0);
    if HasIcons then
      DrawAlphaText(ADC, Theme, AGlyph, ARect, DT_CENTER or DT_VCENTER or
        DT_SINGLELINE or DT_NOPREFIX, C, IconFontName, S(10))
    else
      DrawAlphaText(ADC, Theme, Copy('_#x', Pos(AGlyph, glyphMin + glyphMax + glyphClose), 1),
        ARect, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX, C, 'Segoe UI', S(12));
  end;

begin
  R := ClientRect;
  HasIcons := IconFontName <> '';
  Ink := UiTextColor;
  Muted := UiMutedColor;
  if not FWindowActive then
    Ink := Muted;
  if GDark then
  begin
    HoverBase := clWhite;
    HoverA := 23;
    DownA := 15;
    Stroke := MakeColor(18, 255, 255, 255);
  end
  else
  begin
    HoverBase := clBlack;
    HoverA := 15;
    DownA := 10;
    Stroke := MakeColor(20, 0, 0, 0);
  end;
  Theme := 0;
  if HandleAllocated then
    Theme := OpenThemeData(Handle, 'WINDOW');
  G := TGPGraphics.Create(ADC);
  try
    G.SetSmoothingMode(SmoothingModeAntiAlias);
    G.SetPixelOffsetMode(PixelOffsetModeHalf);
    // Background: Mica shows through, or the flat page colour
    if not FMica then
    begin
      Back := UiPageColor;
      FillRoundGp(G, R, 0, Argb(Back, 255));
    end;
    // The app's mark: the accent tile with a screen
    FillRoundGp(G, FTileRect, S(5), Argb(UiAccent, 255));
    if HasIcons then
      DrawAlphaText(ADC, Theme, icoMonitor, FTileRect, DT_CENTER or DT_VCENTER or
        DT_SINGLELINE or DT_NOPREFIX, clWhite, IconFontName, S(12))
    else
      DrawAlphaText(ADC, Theme, 'R', FTileRect, DT_CENTER or DT_VCENTER or
        DT_SINGLELINE or DT_NOPREFIX, clWhite, 'Segoe UI Semibold', S(11), True);
    // Title
    if (Length(FTabs) = 0) and (FTitleRect.Width > 0) then
      DrawAlphaText(ADC, Theme, FTitle, FTitleRect, DT_LEFT or DT_VCENTER or
        DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS, Ink, 'Segoe UI', S(12));
    // Menus
    for I := 0 to High(FMenus) do
    begin
      if (FOpenMenu = I) or ((FHotHit = chMenu) and (FHotIndex = I)) then
        HoverFill(FMenuRects[I], FOpenMenu = I, S(5));
      DrawAlphaText(ADC, Theme, StripAmp(FMenus[I]), FMenuRects[I], DT_CENTER or
        DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX, Ink, 'Segoe UI', S(13));
    end;
    // Tabs
    for I := 0 to High(FTabs) do
    begin
      TR := FTabRects[I];
      if I = FActiveTab then
      begin
        Fill := FActiveTabColor;
        if Fill = clNone then
          Fill := UiPageColor;
        FillRoundGp(G, TR, S(8), Argb(Fill, 255), True);
        Pen := TGPPen.Create(Stroke, 1);
        try
          G.DrawLine(Pen, TR.Left + 0.5, TR.Bottom * 1.0, TR.Left + 0.5, TR.Top + S(8));
          G.DrawArc(Pen, TR.Left + 0.5, TR.Top + 0.5, S(16) * 1.0, S(16) * 1.0, 180, 90);
          G.DrawLine(Pen, TR.Left + S(8) * 1.0, TR.Top + 0.5, TR.Right - S(8) * 1.0, TR.Top + 0.5);
          G.DrawArc(Pen, TR.Right - S(16) - 0.5, TR.Top + 0.5, S(16) * 1.0, S(16) * 1.0, 270, 90);
          G.DrawLine(Pen, TR.Right - 0.5, TR.Top + S(8) * 1.0, TR.Right - 0.5, TR.Bottom * 1.0);
        finally
          Pen.Free;
        end;
      end
      else if (FHotHit in [chTab, chTabClose]) and (FHotIndex = I) then
        FillRoundGp(G, Rect(TR.Left, TR.Top + S(3), TR.Right, TR.Bottom - S(3)), S(6),
          Argb(HoverBase, HoverA));
      Inc(TR.Left, S(12));
      if FTabs[I].Dot <> clNone then
      begin
        FillRoundGp(G, Bounds(TR.Left + S(4), TR.Top + (TR.Height - S(8)) div 2, S(8), S(8)),
          S(4), Argb(ThemeInk(FTabs[I].Dot), 255));
        Inc(TR.Left, S(16) + S(8));
      end
      else if (FTabs[I].Glyph <> '') and HasIcons then
      begin
        DrawAlphaText(ADC, Theme, FTabs[I].Glyph, Rect(TR.Left, TR.Top, TR.Left + S(16),
          TR.Bottom), DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX,
          System.Math.IfThen(I = FActiveTab, Ink, Muted), IconFontName, S(14));
        Inc(TR.Left, S(16) + S(8));
      end;
      if FTabs[I].Closable then
        TR.Right := FTabCloseRects[I].Left - S(4)
      else
        TR.Right := TR.Right - S(12);
      DrawAlphaText(ADC, Theme, FTabs[I].Caption, TR, DT_LEFT or DT_VCENTER or
        DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS,
        System.Math.IfThen(I = FActiveTab, Ink, Muted), 'Segoe UI', S(12));
      if FTabs[I].Closable then
      begin
        if (FHotHit = chTabClose) and (FHotIndex = I) then
          HoverFill(FTabCloseRects[I], FDownHit = chTabClose, S(4));
        if HasIcons then
          Glyph := glyphClose
        else
          Glyph := 'x';
        DrawAlphaText(ADC, Theme, Glyph, FTabCloseRects[I], DT_CENTER or DT_VCENTER or
          DT_SINGLELINE or DT_NOPREFIX, System.Math.IfThen(I = FActiveTab, Ink, Muted),
          System.StrUtils.IfThen(HasIcons, IconFontName, 'Segoe UI'), S(9));
      end;
    end;
    // Caption buttons
    if FShowCaptionButtons then
    begin
      CaptionButton(FMinRect, glyphMin, FHotHit = chMin, FDownHit = chMin, False);
      if (GetParentForm(Self) <> nil) and GetParentForm(Self).HandleAllocated and
         IsZoomed(GetParentForm(Self).Handle) then
        Glyph := glyphRestore
      else
        Glyph := glyphMax;
      CaptionButton(FMaxRect, Glyph, FMaxHot, FMaxDown, False);
      CaptionButton(FCloseRect, glyphClose, FHotHit = chClose, FDownHit = chClose, True);
    end;
  finally
    G.Free;
    if Theme <> 0 then
      CloseThemeData(Theme);
  end;
end;

{ TWindowChrome }

constructor TWindowChrome.CreateFor(AForm: TForm; ABar: TChromeTitleBar);
begin
  inherited Create(AForm);
  FForm := AForm;
  FBar := ABar;
  FEnabled := True;
  // The VCL style must leave the frame to Windows (and to us)
  FForm.StyleElements := FForm.StyleElements - [seBorder];
  FOldProc := FForm.WindowProc;
  FForm.WindowProc := FormWndProc;
end;

destructor TWindowChrome.Destroy;
begin
  if (FForm <> nil) and not (csDestroying in FForm.ComponentState) then
    FForm.WindowProc := FOldProc;
  inherited;
end;

function TWindowChrome.Usable: Boolean;
begin
  Result := FEnabled and (FForm.Parent = nil) and (FForm.ParentWindow = 0) and
    (FForm.BorderStyle in [bsSizeable, bsSingle]) and
    (FBar <> nil) and (FBar.Parent = FForm);
end;

function TWindowChrome.ResizeBand: Integer;
begin
  Result := UiScale(FForm, 5);
end;

procedure TWindowChrome.Apply;
var
  H: HWND;
  V: Integer;
  Style: NativeInt;
  On: Boolean;
begin
  if not FForm.HandleAllocated then
    Exit;
  H := FForm.Handle;
  On := Usable;
  if FBar <> nil then
  begin
    FBar.Visible := On;
    if On then
    begin
      FBar.Height := FBar.PreferredHeight;
      FBar.Top := 0;
    end;
  end;
  // Day / night for the frame itself (Windows 10 1809+ and 11)
  V := Ord(GDark);
  if Failed(DwmSetWindowAttribute(H, DWMWA_USE_IMMERSIVE_DARK_MODE, @V, SizeOf(V))) then
    DwmSetWindowAttribute(H, 19, @V, SizeOf(V));  // the number before 20H1
  FMica := False;
  if On then
  begin
    // Rounded corners (Windows 11; Windows 10 answers "not supported")
    V := DWMWCP_ROUND;
    DwmSetWindowAttribute(H, DWMWA_WINDOW_CORNER_PREFERENCE, @V, SizeOf(V));
    // Mica (Windows 11 22H2, build 22621, and later)
    if WindowsBuild >= 22621 then
    begin
      V := DWMSBT_MAINWINDOW;
      FMica := Succeeded(DwmSetWindowAttribute(H, DWMWA_SYSTEMBACKDROP_TYPE, @V, SizeOf(V)));
    end;
  end;
  // The title bar band is "glass": there Mica shows through
  if Failed(ExtendFrame) then
    FMica := False;
  if FBar <> nil then
    FBar.Mica := FMica;
  // No WS_SYSMENU while our own caption buttons are there (else Windows draws
  // its own on top of them); back when the window has its normal frame
  Style := GetWindowLong(H, GWL_STYLE);
  if On then
    Style := Style and not WS_SYSMENU
  else if (FForm.Parent = nil) and (FForm.BorderStyle <> bsNone) and
    (biSystemMenu in FForm.BorderIcons) then
    Style := Style or WS_SYSMENU;
  if Style <> GetWindowLong(H, GWL_STYLE) then
    SetWindowLong(H, GWL_STYLE, Style);
  SetWindowPos(H, 0, 0, 0, 0, 0, SWP_FRAMECHANGED or SWP_NOMOVE or SWP_NOSIZE or
    SWP_NOZORDER or SWP_NOACTIVATE or SWP_NOOWNERZORDER);
  if (FBar <> nil) and FBar.HandleAllocated then
    InvalidateRect(FBar.Handle, nil, False);
end;

function TWindowChrome.ExtendFrame: HRESULT;
var
  M: TMargins;
begin
  // The VCL form sets its own glass margins (none) again on several
  // occasions (shown, activated, composition changed): then the band would
  // be plain black. So this is applied again after those messages.
  FillChar(M, SizeOf(M), 0);
  if FMica and (FBar <> nil) and Usable then
    M.cyTopHeight := FBar.Height;
  Result := DwmExtendFrameIntoClientArea(FForm.Handle, M);
end;

procedure TWindowChrome.ShowSystemMenu(const APos: TPoint);
var
  Menu: HMENU;
  P: TPoint;
  Zoomed, Iconic: Boolean;
  Cmd: BOOL;

  procedure Enable(AId: UINT; AOn: Boolean);
  const
    Flags: array[Boolean] of UINT = (MF_BYCOMMAND or MF_GRAYED, MF_BYCOMMAND or MF_ENABLED);
  begin
    EnableMenuItem(Menu, AId, Flags[AOn]);
  end;

begin
  if not FForm.HandleAllocated then
    Exit;
  Menu := GetSystemMenu(FForm.Handle, False);
  if Menu = 0 then
    Exit;
  Zoomed := IsZoomed(FForm.Handle);
  Iconic := IsIconic(FForm.Handle);
  Enable(SC_RESTORE, Zoomed or Iconic);
  Enable(SC_MOVE, not (Zoomed or Iconic));
  Enable(SC_SIZE, not (Zoomed or Iconic) and (FForm.BorderStyle = bsSizeable));
  Enable(SC_MINIMIZE, not Iconic);
  Enable(SC_MAXIMIZE, not Zoomed and (FForm.BorderStyle = bsSizeable));
  Enable(SC_CLOSE, True);
  P := APos;
  if (P.X = -1) and (P.Y = -1) then
    if (FBar <> nil) and FBar.Visible then
      P := FBar.ClientToScreen(Point(UiScale(FForm, 8), FBar.Height))
    else
      P := FForm.ClientToScreen(Point(0, 0));
  Cmd := TrackPopupMenu(Menu, TPM_RETURNCMD or TPM_RIGHTBUTTON or TPM_LEFTALIGN,
    P.X, P.Y, 0, FForm.Handle, nil);
  if Integer(Cmd) <> 0 then
    PostMessage(FForm.Handle, WM_SYSCOMMAND, WPARAM(Cmd), 0);
end;

function TWindowChrome.ClientHit(const AScreen: TPoint): Integer;
var
  P, BP: TPoint;
  I, Band: Integer;
  Hit: TChromeHit;
begin
  Result := HTCLIENT;
  if (FBar = nil) or not FBar.Visible then
    Exit;
  P := FForm.ScreenToClient(AScreen);
  if (P.Y < FBar.Top) or (P.Y >= FBar.Top + FBar.Height) then
    Exit;
  Band := ResizeBand;
  if not IsZoomed(FForm.Handle) and (FForm.BorderStyle = bsSizeable) and (P.Y < Band) then
  begin
    if P.X < 2 * Band then
      Exit(HTTOPLEFT);
    if P.X >= FForm.ClientWidth - 2 * Band then
      Exit(HTTOPRIGHT);
    Exit(HTTOP);
  end;
  BP := FBar.ScreenToClient(AScreen);
  Hit := FBar.HitAt(BP, I);
  case Hit of
    chNone: Result := HTCAPTION;
    chMax:
      if FForm.BorderStyle = bsSizeable then
        Result := HTMAXBUTTON
      else
        Result := HTCAPTION;
  else
    Result := HTCLIENT;
  end;
end;

procedure TWindowChrome.FormWndProc(var Message: TMessage);
var
  P: PNCCalcSizeParams;
  OrigTop, Inset: Integer;
  OrigLeft: Integer;
  TME: TTrackMouseEvent;
begin
  if not Usable then
  begin
    FOldProc(Message);
    Exit;
  end;
  case Message.Msg of
    WM_NCCALCSIZE:
      if Message.WParam <> 0 then
      begin
        // The normal frame, minus the caption and the top border: the client
        // area starts at the very top, where our title bar is
        P := PNCCalcSizeParams(Message.LParam);
        OrigTop := P.rgrc[0].Top;
        OrigLeft := P.rgrc[0].Left;
        FOldProc(Message);
        Inset := P.rgrc[0].Left - OrigLeft;
        P.rgrc[0].Top := OrigTop;
        // Maximized, the window reaches past the screen by its border: keep
        // the title bar on screen
        if IsZoomed(FForm.Handle) then
          Inc(P.rgrc[0].Top, Inset);
        Message.Result := 0;
        Exit;
      end;
    WM_NCHITTEST:
      begin
        FOldProc(Message);
        if Message.Result = HTCLIENT then
          Message.Result := ClientHit(Point(SmallInt(LoWord(Message.LParam)),
            SmallInt(HiWord(Message.LParam))));
        Exit;
      end;
    WM_NCMOUSEMOVE:
      begin
        FBar.SetMaxState(Message.WParam = HTMAXBUTTON,
          (Message.WParam = HTMAXBUTTON) and (GetKeyState(VK_LBUTTON) < 0) and FBar.FMaxDown);
        if not FTracking then
        begin
          FillChar(TME, SizeOf(TME), 0);
          TME.cbSize := SizeOf(TME);
          TME.dwFlags := TME_LEAVE or TME_NONCLIENT;
          TME.hwndTrack := FForm.Handle;
          FTracking := TrackMouseEvent(TME);
        end;
      end;
    WM_NCMOUSELEAVE:
      begin
        FTracking := False;
        FBar.SetMaxState(False, False);
      end;
    WM_NCLBUTTONDOWN, WM_NCLBUTTONDBLCLK:
      if Message.WParam = HTMAXBUTTON then
      begin
        // Ours, not Windows': it would draw an old-style button here
        FBar.SetMaxState(True, True);
        Message.Result := 0;
        Exit;
      end;
    WM_NCLBUTTONUP:
      if Message.WParam = HTMAXBUTTON then
      begin
        if FBar.FMaxDown then
        begin
          FBar.SetMaxState(True, False);
          if IsZoomed(FForm.Handle) then
            PostMessage(FForm.Handle, WM_SYSCOMMAND, SC_RESTORE, 0)
          else
            PostMessage(FForm.Handle, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
        end;
        Message.Result := 0;
        Exit;
      end;
    WM_NCRBUTTONUP:
      if Message.WParam = HTCAPTION then
      begin
        ShowSystemMenu(Point(SmallInt(LoWord(Message.LParam)),
          SmallInt(HiWord(Message.LParam))));
        Message.Result := 0;
        Exit;
      end;
    WM_NCACTIVATE:
      FBar.WindowActive := Message.WParam <> 0;
    WM_SIZE:
      // the maximize glyph (maximize / restore)
      if FBar.HandleAllocated then
        InvalidateRect(FBar.Handle, nil, False);
    WM_DPICHANGED:
      begin
        FOldProc(Message);
        Apply;
        Exit;
      end;
    WM_ACTIVATE, WM_SHOWWINDOW, WM_DWMCOMPOSITIONCHANGED, WM_DWMNCRENDERINGCHANGED:
      begin
        FOldProc(Message);
        if FMica then
          ExtendFrame;
        Exit;
      end;
    WM_WINDOWPOSCHANGED:
      begin
        FOldProc(Message);
        if FMica and (PWindowPos(Message.LParam).flags and
          (SWP_SHOWWINDOW or SWP_FRAMECHANGED) <> 0) then
          ExtendFrame;
        Exit;
      end;
  end;
  FOldProc(Message);
end;

end.
