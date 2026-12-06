unit ReachUi;

{ The controls of Reach Out's main window in its 2026 look, drawn by Reach
  itself so they look the same on every Windows 10 and 11:

  - TUiCard: a rounded card with a thin border and a soft shadow;
  - TUiButton: a pill-shaped button with an icon (main, quiet, red, green);
  - TUiField: the rounded box around an edit box, lit in the accent colour
    while you type in it;
  - TUiToggle: an on/off switch with its caption, used like a check box;
  - TUiSegmented: a row of choices with one lit (Sun | Auto | Moon);
  - TUiPill: a small status pill (coloured dot and text);
  - TUiDot: a coloured status dot;
  - TUiLogoTile: a rounded square in the accent colour with an icon;
  - TUiBubble: a short message under a control that goes away by itself;
  - TUiStatusBar: the slim bar at the bottom of the window.

  Shapes are drawn anti-aliased with GDI+ (Winapi.GDIPOBJ, part of Windows);
  texts and icons with plain GDI, so they stay sharp (ClearType). Icons are
  characters of Windows' own icon font (ReachButtons.IconFontName), so no
  image files are needed.

  Every control picks its colours while it paints, from the day / night look
  (ReachTheme.GDark) and the accent colour (UiAccent: Reach's blue, or a
  customer's own colour), so a theme switch only needs a repaint (UiRefresh).
  Sizes are given at 96 DPI and scaled to the screen while painting. }

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types,
  System.UITypes,
  Vcl.Graphics, Vcl.Controls, Vcl.ExtCtrls;

var
  /// The accent colour: the main button, the switches that are on, the logo
  /// tile and the field being typed in. The main window sets it, so a Reach
  /// Out made for a customer carries the customer's colour.
  UiAccent: TColor = $00EB6325;  // #2563EB

type
  /// How a pill button looks: the accent colour (the main action), a quiet
  /// grey one, red (Disconnect), green (a state that is on, e.g. Admin mode
  /// on), or only an icon that gets a background under the mouse.
  TUiButtonKind = (ubPrimary, ubSecondary, ubDanger, ubSuccess, ubGhost);

  /// A rounded card with a thin border and a soft shadow. The shadow needs
  /// room, so the card is drawn Inset pixels inside the control's bounds.
  /// Controls placed on it get the card colour (ParentColor).
  TUiCard = class(TCustomControl)
  private
    FSeparatorY: Integer;
    procedure SetSeparatorY(AValue: Integer);
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    /// Room for the shadow on every side, at the current DPI.
    function Inset: Integer;
    /// Takes the day or night card colour.
    procedure UpdateColors;
    /// A hairline across the whole card this far below its top (at 96 DPI,
    /// from the visible edge; 0 = none).
    property SeparatorY: Integer read FSeparatorY write SetSeparatorY;
  end;

  /// A pill-shaped button with an icon and a caption. It is a graphic control:
  /// it never takes the keyboard focus. Without an OnClick it does not react
  /// to the mouse (a state shown as a button, e.g. Admin mode on).
  TUiButton = class(TGraphicControl)
  private
    FKind: TUiButtonKind;
    FGlyph: string;
    FIconOnly: Boolean;
    FHover: Boolean;
    FDown: Boolean;
    procedure SetKind(AValue: TUiButtonKind);
    procedure SetGlyph(const AValue: string);
    procedure SetIconOnly(AValue: Boolean);
    procedure Colors(out ABack, AInk, ABorder, ABottom: TColor; out AFill: Boolean);
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure CMTextChanged(var Message: TMessage); message CM_TEXTCHANGED;
    procedure CMEnabledChanged(var Message: TMessage); message CM_ENABLEDCHANGED;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    /// The width that fits the icon and the caption, at the current DPI.
    function IdealWidth: Integer;
    property Kind: TUiButtonKind read FKind write SetKind;
    /// A character of the icon font ('' = no icon).
    property Glyph: string read FGlyph write SetGlyph;
    /// Only the icon, round; the caption is for the hint.
    property IconOnly: Boolean read FIconOnly write SetIconOnly;
    property Caption;
    property OnClick;
  end;

  /// The rounded box around an edit box (put the edit on it). Lit in the
  /// accent colour while the edit has the keyboard; a click anywhere on the
  /// box puts the cursor in the edit.
  TUiField = class(TCustomControl)
  private
    FFocused: Boolean;
    procedure CMFocusChanged(var Message: TCMFocusChanged); message CM_FOCUSCHANGED;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    /// Takes the day or night field colour.
    procedure UpdateColors;
  end;

  /// An on/off switch with its caption, used like a check box: Checked, and
  /// OnClick fires whenever Checked changes (also when set from code). Space
  /// switches it when it has the keyboard.
  TUiToggle = class(TCustomControl)
  private
    FChecked: Boolean;
    FHover: Boolean;
    FDown: Boolean;
    procedure SetChecked(AValue: Boolean);
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure CMTextChanged(var Message: TMessage); message CM_TEXTCHANGED;
    procedure CMEnabledChanged(var Message: TMessage); message CM_ENABLEDCHANGED;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyUp(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Checked: Boolean read FChecked write SetChecked;
    property Caption;
    property OnClick;
  end;

  /// One choice of a TUiSegmented.
  TUiSegment = record
    Glyph: string;     // icon font character ('' = show Text)
    Fallback: string;  // the same in Segoe UI Symbol, for a Windows without the icon font
    Text: string;      // shown when there is no icon
    Hint: string;      // what it does
    Lit: TColor;       // the icon's colour while chosen (clNone = the text colour)
  end;

  /// A row of choices in one rounded track; the chosen one is lit. Each
  /// choice has its own hint. Left and Right change it from the keyboard.
  TUiSegmented = class(TCustomControl)
  private
    FItems: TArray<TUiSegment>;
    FItemIndex: Integer;
    FHoverIndex: Integer;
    FShowText: Boolean;
    FOnChange: TNotifyEvent;
    procedure SetItemIndex(AValue: Integer);
    function IndexAt(X, Y: Integer): Integer;
    procedure Select(AIndex: Integer);
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure CMEnabledChanged(var Message: TMessage); message CM_ENABLEDCHANGED;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
    procedure WMGetDlgCode(var Message: TWMGetDlgCode); message WM_GETDLGCODE;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    constructor Create(AOwner: TComponent); override;
    procedure AddItem(const AGlyph, AFallback, AText, AHint: string; ALit: TColor);
    /// Where choice AIndex is, in this control's coordinates.
    function SegmentRect(AIndex: Integer): TRect;
    /// The chosen one (-1 = none). Setting it from code does not fire OnChange.
    property ItemIndex: Integer read FItemIndex write SetItemIndex;
    /// The person chose another one.
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    /// Each choice shows its icon and its text (Day | Auto | Night).
    property ShowText: Boolean read FShowText write FShowText;
  end;

  /// A small status pill: a coloured dot and a short text on a light tint of
  /// the same colour.
  TUiPill = class(TGraphicControl)
  private
    FDotColor: TColor;
    procedure SetDotColor(AValue: TColor);
    procedure CMTextChanged(var Message: TMessage); message CM_TEXTCHANGED;
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    /// The width that fits the dot and the caption, at the current DPI.
    function IdealWidth: Integer;
    /// Its day colour (green, amber, red, grey); the night shade is used at night.
    property DotColor: TColor read FDotColor write SetDotColor;
    property Caption;
  end;

  /// A coloured status dot with a soft halo.
  TUiDot = class(TGraphicControl)
  private
    FDotColor: TColor;
    procedure SetDotColor(AValue: TColor);
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    property DotColor: TColor read FDotColor write SetDotColor;
  end;

  /// A rounded square in the accent colour with a white icon (or a letter
  /// when there is no icon font): the app's mark when there is no logo.
  TUiLogoTile = class(TGraphicControl)
  private
    FGlyph: string;
    FLetter: string;
    procedure SetGlyph(const AValue: string);
    procedure SetLetter(const AValue: string);
  protected
    procedure Paint; override;
  public
    constructor Create(AOwner: TComponent); override;
    property Glyph: string read FGlyph write SetGlyph;
    property Letter: string read FLetter write SetLetter;
  end;

  /// A short message in a speech bubble under a control, gone after a few
  /// seconds or a click. Put it on the same parent as that control.
  TUiBubble = class(TGraphicControl)
  private
    FTimer: TTimer;
    FArrowX: Integer;  // where the arrow points, from the bubble's left edge
    procedure TimerTick(Sender: TObject);
  protected
    procedure Paint; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    /// Shows AText under ATarget (a rectangle in the parent's coordinates)
    /// for AMilliseconds.
    procedure Popup(const AText: string; const ATarget: TRect; AMilliseconds: Cardinal);
    procedure Dismiss;
  end;

  /// The slim bar at the bottom of the window: a text with a coloured dot on
  /// the left (clickable), one before the right edge and one at the right
  /// edge. Each part has its own hint.
  TUiStatusBar = class(TCustomControl)
  private
    FTexts: array[0..2] of string;
    FHints: array[0..2] of string;
    FParts: array[0..2] of TRect;  // where each part was drawn (for the mouse)
    FDot: TColor;
    FMidDot: TColor;
    FRightInk: TColor;
    FHoverPart: Integer;
    FOnLeftClick: TNotifyEvent;
    function PartAt(X, Y: Integer): Integer;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
    procedure WMEraseBkgnd(var Message: TWMEraseBkgnd); message WM_ERASEBKGND;
  protected
    procedure Paint; override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    /// The left part; ADot is the dot's day colour (clNone = no dot).
    procedure SetLeft(const AText, AHint: string; ADot: TColor);
    /// The middle part; ADot as for the left part (clNone = no dot).
    procedure SetMiddle(const AText, AHint: string; ADot: TColor = clNone);
    /// The right part; AInk is its day colour (clNone = the quiet grey).
    procedure SetRight(const AText, AHint: string; AInk: TColor);
    /// The left part was clicked.
    property OnLeftClick: TNotifyEvent read FOnLeftClick write FOnLeftClick;
  end;

/// AValue (at 96 DPI) in pixels for AControl's screen.
function UiScale(AControl: TControl; AValue: Integer): Integer;
/// The colours of the current look (day or night).
function UiPageColor: TColor;
function UiCardColor: TColor;
function UiBorderColor: TColor;
function UiTextColor: TColor;
function UiMutedColor: TColor;
function UiFieldColor: TColor;
/// The accent colour for text (the ID number): a lighter shade at night.
function UiAccentInk: TColor;
/// After a day / night switch: the cards and fields on AParent (and below
/// it) take their new colours. The caller repaints the window.
procedure UiRefresh(AParent: TWinControl);

implementation

uses
  System.Math, Vcl.Forms, Vcl.Themes, Winapi.GDIPAPI, Winapi.GDIPOBJ, ReachTheme,
  ReachButtons;

const
  FontText = 'Segoe UI';
  FontStrong = 'Segoe UI Semibold';
  FontSymbol = 'Segoe UI Symbol';

var
  GMeasure: TBitmap;  // for measuring texts without a window

{ Colours }

/// AColor as plain red, green and blue (a system colour as the style shows it).
function RGBOf(AColor: TColor): TColor;
begin
  if AColor < 0 then
    AColor := StyleServices.GetSystemColor(AColor);
  Result := ColorToRGB(AColor);
end;

/// A mix of A and B: APercentB = 0 gives A, 100 gives B.
function Mix(A, B: TColor; APercentB: Integer): TColor;
var
  CA, CB: TColor;
  P: Integer;
begin
  CA := RGBOf(A);
  CB := RGBOf(B);
  P := EnsureRange(APercentB, 0, 100);
  Result := TColor(RGB(
    Byte((GetRValue(CA) * (100 - P) + GetRValue(CB) * P) div 100),
    Byte((GetGValue(CA) * (100 - P) + GetGValue(CB) * P) div 100),
    Byte((GetBValue(CA) * (100 - P) + GetBValue(CB) * P) div 100)));
end;

function UiPageColor: TColor;
begin
  if GDark then
    Result := PageNight
  else
    Result := PageDay;
end;

function UiCardColor: TColor;
begin
  if GDark then
    Result := CardNight
  else
    Result := clWhite;
end;

function UiBorderColor: TColor;
begin
  // WinUI card stroke: rgba(0,0,0,.065) on white, rgba(255,255,255,.075) at night
  if GDark then
    Result := $003A3A3A
  else
    Result := $00ECECEC;
end;

function UiTextColor: TColor;
begin
  if GDark then
    Result := TextNight
  else
    Result := TextDay;
end;

function UiMutedColor: TColor;
begin
  if GDark then
    Result := MutedNight
  else
    Result := MutedDay;
end;

function UiFieldColor: TColor;
begin
  // The same colours ThemeForm gives a borderless edit box
  if GDark then
    Result := FieldNight
  else
    Result := FieldDay;
end;

function UiAccentInk: TColor;
begin
  if GDark then
    Result := Mix(UiAccent, clWhite, 40)
  else
    Result := UiAccent;
end;

function FieldBorderColor: TColor;
begin
  // WinUI control stroke (ControlStrokeColorDefault)
  if GDark then
    Result := $00404040
  else
    Result := $00E5E5E5;
end;

function FieldBottomColor: TColor;
begin
  // The darker bottom edge of a WinUI control (ControlStrokeColorSecondary)
  if GDark then
    Result := $00383838
  else
    Result := $00C8C8C8;
end;

function TrackColor: TColor;
begin
  // The track of the Day | Auto | Night switch (a little darker than the page)
  if GDark then
    Result := $00262626
  else
    Result := $00EDE9E6;
end;

function ToggleOffColor: TColor;
begin
  // The ring and knob of a switch that is off
  if GDark then
    Result := $00BBAEA9
  else
    Result := $00998F8A;  // #8A8F99
end;

function SecondaryColor(AHover, ADown: Boolean): TColor;
begin
  // WinUI's standard button (ControlFillColorDefault / Secondary / Tertiary)
  if GDark then
  begin
    if ADown then
      Result := $00303030
    else if AHover then
      Result := $003D3D3D
    else
      Result := $00373737;
  end
  else if ADown then
    Result := $00F5F5F5
  else if AHover then
    Result := $00F9F9F9
  else
    Result := $00FEFEFE;
end;

function StatusBarColor: TColor;
begin
  // A layer just lighter than the page (LayerFillColorDefault)
  if GDark then
    Result := $00252525
  else
    Result := $00FBF9F7;  // #F7F9FB
end;

/// The accent as a fill: Reach's blue by day, a light blue at night (WinUI
/// uses a light accent with dark text on dark backgrounds).
function AccentFill: TColor;
begin
  if GDark then
    Result := Mix(UiAccent, clWhite, 42)
  else
    Result := UiAccent;
end;

/// Text on AccentFill.
function AccentText: TColor;
begin
  if GDark then
    Result := $0030150B  // #0B1530
  else
    Result := clWhite;
end;

/// The colour of what AControl lies on.
function BackColorOf(AControl: TControl): TColor;
begin
  if AControl.Parent <> nil then
    Result := RGBOf(AControl.Parent.Brush.Color)
  else
    Result := UiPageColor;
end;

function UiScale(AControl: TControl; AValue: Integer): Integer;
var
  PPI: Integer;
begin
  PPI := 96;
  if AControl <> nil then
    PPI := AControl.CurrentPPI;
  if PPI <= 0 then
    PPI := 96;
  Result := MulDiv(AValue, PPI, 96);
end;

/// Focus marks are only shown after the keyboard was used (as Windows does).
function ShowsFocusMark(AControl: TWinControl): Boolean;
begin
  Result := AControl.Focused and
    ((AControl.Perform(WM_QUERYUISTATE, 0, 0) and UISF_HIDEFOCUS) = 0);
end;

{ Text }

function MeasureCanvas: TCanvas;
begin
  if GMeasure = nil then
  begin
    GMeasure := TBitmap.Create;
    GMeasure.SetSize(4, 4);
  end;
  Result := GMeasure.Canvas;
end;

/// The size of one line of AText in AFontName at AHeight pixels. An & is
/// handled as on a button (&& is one &), unless AFlags has DT_NOPREFIX.
function TextSizeOf(const AText, AFontName: string; AHeight: Integer;
  AFlags: Cardinal = 0): TSize;
var
  C: TCanvas;
  R: TRect;
begin
  Result.cx := 0;
  Result.cy := AHeight;
  if AText = '' then
    Exit;
  C := MeasureCanvas;
  C.Font.Name := AFontName;
  C.Font.Height := -AHeight;
  C.Font.Style := [];
  R := Rect(0, 0, 0, 0);
  DrawText(C.Handle, PChar(AText), Length(AText), R, DT_CALCRECT or DT_SINGLELINE or AFlags);
  Result.cx := R.Right - R.Left;
  Result.cy := R.Bottom - R.Top;
end;

/// Draws AText in ACanvas's current font, inside ARect.
procedure DrawIn(ACanvas: TCanvas; const AText: string; const ARect: TRect; AFlags: Cardinal);
var
  R: TRect;
begin
  if AText = '' then
    Exit;
  R := ARect;
  DrawText(ACanvas.Handle, PChar(AText), Length(AText), R, AFlags);
end;

{ GDI+ shapes }

function GpColor(AColor: TColor; AAlpha: Byte = 255): TGPColor;
var
  C: TColor;
begin
  C := RGBOf(AColor);
  Result := MakeColor(AAlpha, GetRValue(C), GetGValue(C), GetBValue(C));
end;

function NewGraphics(ADC: HDC): TGPGraphics;
begin
  Result := TGPGraphics.Create(ADC);
  Result.SetSmoothingMode(SmoothingModeAntiAlias);
  // Pixel edges on whole numbers, so a filled shape from 0 to W is crisp
  Result.SetPixelOffsetMode(PixelOffsetModeHalf);
end;

/// A rounded rectangle; R is the corner radius (at most half the height).
function RoundPath(X, Y, W, H, R: Single): TGPGraphicsPath;
var
  D, Half: Single;
begin
  Result := TGPGraphicsPath.Create;
  if W < 1 then
    W := 1;
  if H < 1 then
    H := 1;
  Half := Min(W, H) / 2;
  if R > Half then
    R := Half;
  if R < 0.5 then
    R := 0.5;
  D := R * 2;
  Result.AddArc(X, Y, D, D, 180, 90);
  Result.AddArc(X + W - D, Y, D, D, 270, 90);
  Result.AddArc(X + W - D, Y + H - D, D, D, 0, 90);
  Result.AddArc(X, Y + H - D, D, D, 90, 90);
  Result.CloseFigure;
end;

procedure FillRound(G: TGPGraphics; X, Y, W, H, R: Single; AColor: TGPColor);
var
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
begin
  Path := RoundPath(X, Y, W, H, R);
  try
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

/// The outline of a rounded rectangle, AWidth pixels wide, inside the box.
procedure StrokeRound(G: TGPGraphics; X, Y, W, H, R: Single; AColor: TGPColor;
  AWidth: Single);
var
  Path: TGPGraphicsPath;
  Pen: TGPPen;
begin
  // The pen is centred on the outline: move it half its width inwards
  Path := RoundPath(X + AWidth / 2, Y + AWidth / 2, W - AWidth, H - AWidth, R - AWidth / 2);
  try
    Pen := TGPPen.Create(AColor, AWidth);
    try
      G.DrawPath(Pen, Path);
    finally
      Pen.Free;
    end;
  finally
    Path.Free;
  end;
end;

procedure FillCircle(G: TGPGraphics; X, Y, D: Single; AColor: TGPColor);
var
  Brush: TGPSolidBrush;
begin
  Brush := TGPSolidBrush.Create(AColor);
  try
    G.FillEllipse(Brush, X, Y, D, D);
  finally
    Brush.Free;
  end;
end;

/// A soft shadow around a rounded rectangle: thin see-through layers that
/// get lighter outwards, AOffset pixels lower than the shape.
procedure PaintShadow(G: TGPGraphics; X, Y, W, H, R: Single; ASpread, AOffset: Integer);
var
  I, A, Base: Integer;
  E: Single;
begin
  if ASpread < 1 then
    Exit;
  if GDark then
    Base := 14
  else
    Base := 5;
  for I := ASpread downto 1 do
  begin
    E := I;
    A := Max(1, Base * (ASpread + 1 - I) div ASpread);
    FillRound(G, X - E, Y - E + AOffset, W + 2 * E, H + 2 * E, R + E,
      MakeColor(Byte(A), 0, 0, 0));
  end;
end;

procedure UiRefresh(AParent: TWinControl);
var
  I: Integer;
begin
  if AParent = nil then
    Exit;
  if AParent is TUiCard then
    TUiCard(AParent).UpdateColors
  else if AParent is TUiField then
    TUiField(AParent).UpdateColors;
  for I := 0 to AParent.ControlCount - 1 do
    if AParent.Controls[I] is TWinControl then
      UiRefresh(TWinControl(AParent.Controls[I]));
end;

{ TUiCard }

constructor TUiCard.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csAcceptsControls, csOpaque];
  ParentColor := False;
  Color := UiCardColor;
  DoubleBuffered := True;
  Width := 240;
  Height := 160;
end;

function TUiCard.Inset: Integer;
begin
  // WinUI cards have only a faint shadow: little room needed
  Result := UiScale(Self, 4);
end;

procedure TUiCard.SetSeparatorY(AValue: Integer);
begin
  if FSeparatorY <> AValue then
  begin
    FSeparatorY := AValue;
    Invalidate;
  end;
end;

procedure TUiCard.UpdateColors;
begin
  // The labels, switches and buttons on the card use this colour too
  if Color <> UiCardColor then
    Color := UiCardColor;
end;

procedure TUiCard.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;  // Paint fills everything
end;

procedure TUiCard.Paint;
var
  G: TGPGraphics;
  I: Integer;
  X, Y, W, H, R: Single;
begin
  UpdateColors;
  // Around the card: the colour of what it lies on
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := BackColorOf(Self);
  Canvas.FillRect(ClientRect);
  I := Inset;
  X := I;
  Y := I;
  W := Width - 2 * I;
  H := Height - 2 * I;
  if (W < 8) or (H < 8) then
    Exit;
  // WinUI card: 10 px corners, a 1 px stroke and a faint shadow
  R := UiScale(Self, 10);
  G := NewGraphics(Canvas.Handle);
  try
    PaintShadow(G, X, Y, W, H, R, I - UiScale(Self, 1), UiScale(Self, 1));
    FillRound(G, X, Y, W, H, R, GpColor(UiCardColor));
    StrokeRound(G, X, Y, W, H, R, GpColor(UiBorderColor), 1);
  finally
    G.Free;
  end;
  if FSeparatorY > 0 then
  begin
    Canvas.Pen.Style := psSolid;
    Canvas.Pen.Width := 1;
    Canvas.Pen.Color := UiBorderColor;
    Canvas.MoveTo(I + 1, I + UiScale(Self, FSeparatorY));
    Canvas.LineTo(Width - I - 1, I + UiScale(Self, FSeparatorY));
  end;
end;

{ TUiButton }

constructor TUiButton.Create(AOwner: TComponent);
begin
  inherited;
  // Not opaque: the card shows through the rounded ends. No double clicks, so
  // two quick clicks are two clicks.
  ControlStyle := ControlStyle - [csOpaque, csDoubleClicks];
  Width := 120;
  Height := 34;
  Cursor := crHandPoint;
  FKind := ubSecondary;
end;

procedure TUiButton.SetKind(AValue: TUiButtonKind);
begin
  if FKind <> AValue then
  begin
    FKind := AValue;
    Invalidate;
  end;
end;

procedure TUiButton.SetGlyph(const AValue: string);
begin
  if FGlyph <> AValue then
  begin
    FGlyph := AValue;
    Invalidate;
  end;
end;

procedure TUiButton.SetIconOnly(AValue: Boolean);
begin
  if FIconOnly <> AValue then
  begin
    FIconOnly := AValue;
    Invalidate;
  end;
end;

function TUiButton.IdealWidth: Integer;
var
  HasIcon, HasText: Boolean;
begin
  HasIcon := (FGlyph <> '') and (IconFontName <> '');
  HasText := (Caption <> '') and not (FIconOnly and HasIcon);
  if not HasText then
    Exit(Height);  // a square icon button
  Result := TextSizeOf(Caption, FontText, UiScale(Self, 13)).cx + 2 * UiScale(Self, 14);
  if HasIcon then
    Inc(Result, UiScale(Self, 16) + UiScale(Self, 8));
end;

procedure TUiButton.Colors(out ABack, AInk, ABorder, ABottom: TColor; out AFill: Boolean);
var
  Live: Boolean;  // reacts to the mouse
  CardBack: TColor;
begin
  // WinUI 3 buttons: a 1 px stroke with a slightly darker bottom edge; the
  // accent button for the main action
  Live := Enabled and Assigned(OnClick);
  CardBack := BackColorOf(Self);
  AFill := True;
  ABorder := FieldBorderColor;
  ABottom := FieldBottomColor;
  if not Enabled then
  begin
    AFill := FKind <> ubGhost;
    if FKind in [ubPrimary, ubDanger] then
    begin
      if GDark then
      begin
        ABack := $00434343;
        AInk := $00878787;
      end
      else
      begin
        ABack := $00C6C6C6;
        AInk := clWhite;
      end;
      ABorder := clNone;
      ABottom := clNone;
    end
    else if GDark then
    begin
      ABack := $00303030;
      AInk := $00787878;
    end
    else
    begin
      ABack := $00F9F9F9;
      AInk := $00A0A0A0;
      ABottom := ABorder;
    end;
    Exit;
  end;
  case FKind of
    ubPrimary:
      begin
        ABack := AccentFill;
        if Live and FDown then
          ABack := Mix(ABack, CardBack, 20)
        else if Live and FHover then
          ABack := Mix(ABack, CardBack, 10);
        AInk := AccentText;
        ABorder := Mix(ABack, clWhite, 8);
        ABottom := Mix(ABack, clBlack, 25);
      end;
    ubDanger:
      begin
        if GDark then
        begin
          ABack := $00A499FF;  // #FF99A4
          AInk := $000F0B2B;
        end
        else
        begin
          ABack := $001C2BC4;  // #C42B1C
          AInk := clWhite;
        end;
        if Live and FDown then
          ABack := Mix(ABack, CardBack, 20)
        else if Live and FHover then
          ABack := Mix(ABack, CardBack, 10);
        ABorder := ABack;
        ABottom := Mix(ABack, clBlack, 20);
      end;
    ubSuccess:
      begin
        if GDark then
        begin
          ABack := $00243A26;  // a green tint
          AInk := $005FCB6C;   // #6CCB5F
        end
        else
        begin
          ABack := $00DDF6DF;  // #DFF6DD
          AInk := $000F7B0F;   // #0F7B0F
        end;
        ABorder := ABack;
        ABottom := ABack;
      end;
    ubGhost:
      begin
        AFill := Live and (FHover or FDown);
        if GDark then
          ABack := Mix(CardBack, clWhite, IfThen(FDown, 6, 9))
        else
          ABack := Mix(CardBack, clBlack, IfThen(FDown, 3, 5));
        AInk := UiTextColor;
        ABorder := clNone;
        ABottom := clNone;
      end;
  else  // ubSecondary
    ABack := SecondaryColor(Live and FHover, Live and FDown);
    if Live and FDown then
      AInk := UiMutedColor
    else
      AInk := UiTextColor;
  end;
end;

procedure TUiButton.Paint;
var
  Back, Ink, Border, Bottom: TColor;
  Fill, HasIcon, HasText, Big: Boolean;
  G: TGPGraphics;
  IconSize, Gap, TextW, Total, X, FontH: Integer;
  R: Single;
  S, FontName: string;
begin
  Colors(Back, Ink, Border, Bottom, Fill);
  R := UiScale(Self, 5);
  if Fill and (Width > 0) and (Height > 0) then
  begin
    G := NewGraphics(Canvas.Handle);
    try
      if Bottom <> clNone then
      begin
        // The darker bottom edge shows under the stroke
        FillRound(G, 0, 0, Width, Height, R, GpColor(Bottom));
        FillRound(G, 0, 0, Width, Height - 1, R, GpColor(Border));
        FillRound(G, 1, 1, Width - 2, Height - 2, R - 1, GpColor(Back));
      end
      else
        FillRound(G, 0, 0, Width, Height, R, GpColor(Back));
    finally
      G.Free;
    end;
  end;
  // The big Connect button: a larger, bold caption
  Big := Height >= UiScale(Self, 40);
  HasIcon := (FGlyph <> '') and (IconFontName <> '');
  HasText := (Caption <> '') and not (FIconOnly and HasIcon);
  if Big then
  begin
    IconSize := UiScale(Self, 18);
    FontH := UiScale(Self, 15);
  end
  else
  begin
    IconSize := UiScale(Self, 16);
    FontH := UiScale(Self, 13);
  end;
  if (FKind in [ubPrimary, ubDanger]) or Big then
    FontName := FontStrong
  else
    FontName := FontText;
  Gap := UiScale(Self, 8);
  S := Caption;
  TextW := 0;
  if HasText then
    TextW := TextSizeOf(S, FontName, FontH).cx;
  Total := TextW;
  if HasIcon then
  begin
    Inc(Total, IconSize);
    if HasText then
      Inc(Total, Gap);
  end;
  X := (Width - Total) div 2;
  if HasText and (X < UiScale(Self, 8)) then
    X := UiScale(Self, 8);
  Canvas.Brush.Style := bsClear;
  if HasIcon then
  begin
    Canvas.Font.Name := IconFontName;
    Canvas.Font.Height := -IconSize;
    Canvas.Font.Style := [];
    Canvas.Font.Color := Ink;
    DrawIn(Canvas, FGlyph, Rect(X, 0, X + IconSize, Height),
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    Inc(X, IconSize + Gap);
  end;
  if HasText then
  begin
    Canvas.Font.Name := FontName;
    Canvas.Font.Height := -FontH;
    Canvas.Font.Style := [];
    Canvas.Font.Color := Ink;
    DrawIn(Canvas, S, Rect(X, 0, Width - UiScale(Self, 6), Height),
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS);
  end;
  Canvas.Brush.Style := bsSolid;
end;

procedure TUiButton.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHover := True;
  Invalidate;
end;

procedure TUiButton.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHover := False;
  FDown := False;
  Invalidate;
end;

procedure TUiButton.CMTextChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TUiButton.CMEnabledChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TUiButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and Enabled and Assigned(OnClick) then
  begin
    FDown := True;
    Invalidate;
  end;
  inherited;
end;

procedure TUiButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if FDown then
  begin
    FDown := False;
    Invalidate;
  end;
  // (TControl has already fired OnClick by now, so a click handler must never
  // free the button itself)
  inherited;
end;

{ TUiField }

constructor TUiField.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csAcceptsControls, csOpaque];
  ParentColor := False;
  Color := UiFieldColor;
  DoubleBuffered := True;
  Cursor := crIBeam;
  Width := 200;
  Height := 44;
end;

procedure TUiField.UpdateColors;
begin
  if Color <> UiFieldColor then
    Color := UiFieldColor;
end;

procedure TUiField.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

procedure TUiField.CMFocusChanged(var Message: TCMFocusChanged);
var
  Inside: Boolean;
begin
  inherited;
  // The form tells every control which one has the keyboard now
  Inside := (Message.Sender <> nil) and
    ((Message.Sender = Self) or ContainsControl(Message.Sender));
  if Inside <> FFocused then
  begin
    FFocused := Inside;
    Invalidate;
  end;
end;

procedure TUiField.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited;
  // A click on the box's edge puts the cursor in the edit box
  for I := 0 to ControlCount - 1 do
    if (Controls[I] is TWinControl) and TWinControl(Controls[I]).CanFocus then
    begin
      TWinControl(Controls[I]).SetFocus;
      Break;
    end;
end;

procedure TUiField.Paint;
var
  G: TGPGraphics;
  R: Single;
begin
  UpdateColors;
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := BackColorOf(Self);
  Canvas.FillRect(ClientRect);
  if (Width < 4) or (Height < 4) then
    Exit;
  // WinUI text field: 6 px corners, a 1 px stroke and a bottom line, which
  // turns into a 2 px accent line while you type in it
  R := UiScale(Self, 6);
  G := NewGraphics(Canvas.Handle);
  try
    FillRound(G, 0, 0, Width, Height, R, GpColor(FieldBottomColor));
    FillRound(G, 0, 0, Width, Height - 1, R, GpColor(FieldBorderColor));
    FillRound(G, 1, 1, Width - 2, Height - 2, R - 1, GpColor(UiFieldColor));
  finally
    G.Free;
  end;
  // (the rounded fill leaves the bottom corners of the accent line; square
  // them off like WinUI by drawing the line itself)
  if FFocused then
  begin
    Canvas.Brush.Color := AccentFill;
    Canvas.FillRect(Rect(UiScale(Self, 2), Height - UiScale(Self, 2),
      Width - UiScale(Self, 2), Height));
  end;
end;

{ TUiToggle }

constructor TUiToggle.Create(AOwner: TComponent);
begin
  inherited;
  // Clicks are handled in MouseUp (they switch it), not as plain clicks
  ControlStyle := ControlStyle + [csOpaque] - [csClickEvents, csDoubleClicks];
  TabStop := True;
  DoubleBuffered := True;
  Cursor := crHandPoint;
  Width := 240;
  Height := 28;
end;

procedure TUiToggle.SetChecked(AValue: Boolean);
begin
  if FChecked <> AValue then
  begin
    FChecked := AValue;
    Invalidate;
    Click;  // like a check box: OnClick also when it is set from code
  end;
end;

procedure TUiToggle.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

procedure TUiToggle.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHover := True;
  Invalidate;
end;

procedure TUiToggle.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHover := False;
  Invalidate;
end;

procedure TUiToggle.CMTextChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TUiToggle.CMEnabledChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TUiToggle.DoEnter;
begin
  inherited;
  Invalidate;
end;

procedure TUiToggle.DoExit;
begin
  inherited;
  Invalidate;
end;

procedure TUiToggle.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Button = mbLeft) and Enabled then
  begin
    if CanFocus and not Focused then
      SetFocus;
    FDown := True;
  end;
  inherited;
end;

procedure TUiToggle.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  WasDown: Boolean;
begin
  WasDown := FDown;
  FDown := False;
  inherited;
  if WasDown and (Button = mbLeft) and Enabled and ClientRect.Contains(Point(X, Y)) then
    Checked := not Checked;
end;

procedure TUiToggle.KeyUp(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if (Key = VK_SPACE) and Enabled then
    Checked := not Checked;
end;

procedure TUiToggle.Paint;
var
  G: TGPGraphics;
  TX, TY, TrackW, TrackH, Knob, Ring, P, TextR: Integer;
  Off, Ink, Sub: TColor;
  KX: Single;
  Title, Detail: string;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := BackColorOf(Self);
  Canvas.FillRect(ClientRect);
  // WinUI ToggleSwitch on the right: 40 x 20, a ring and a small knob when
  // off, the accent with a bigger knob when on
  TrackW := UiScale(Self, 40);
  TrackH := UiScale(Self, 20);
  Ring := UiScale(Self, 2);
  TX := Width - TrackW - Ring;
  TY := (Height - TrackH) div 2;
  Off := ToggleOffColor;
  if FHover and Enabled then
    Off := Mix(Off, UiTextColor, 30);
  if not Enabled then
    Off := Mix(Off, Color, 55);
  G := NewGraphics(Canvas.Handle);
  try
    if ShowsFocusMark(Self) then
      StrokeRound(G, TX - Ring, TY - Ring, TrackW + 2 * Ring, TrackH + 2 * Ring,
        (TrackH + 2 * Ring) / 2, GpColor(UiTextColor, 200), Ring);
    if FChecked then
    begin
      if Enabled then
        FillRound(G, TX, TY, TrackW, TrackH, TrackH / 2, GpColor(AccentFill))
      else
        FillRound(G, TX, TY, TrackW, TrackH, TrackH / 2, GpColor(Mix(AccentFill, Color, 55)));
      if FHover or FDown then
        Knob := UiScale(Self, 14)
      else
        Knob := UiScale(Self, 12);
      KX := TX + TrackW - UiScale(Self, 4) - Knob;
      if FDown then
        KX := KX - UiScale(Self, 2);
      FillCircle(G, KX, TY + (TrackH - Knob) / 2, Knob, GpColor(AccentText));
    end
    else
    begin
      StrokeRound(G, TX, TY, TrackW, TrackH, TrackH / 2, GpColor(Off), 1);
      if FHover or FDown then
        Knob := UiScale(Self, 12)
      else
        Knob := UiScale(Self, 10);
      KX := TX + UiScale(Self, 4);
      if FDown then
        KX := KX + UiScale(Self, 2);
      FillCircle(G, KX + (UiScale(Self, 10) - Knob) / 2, TY + (TrackH - Knob) / 2, Knob,
        GpColor(Off));
    end;
  finally
    G.Free;
  end;
  // The caption on the left; "Keep this ID (does not expire)" is shown as a
  // title with a quiet line under it ("Does not expire"), as in WinUI's
  // settings cards
  Title := Caption;
  Detail := '';
  P := Pos(' (', Title);
  if (P > 0) and Title.EndsWith(')') then
  begin
    Detail := Copy(Title, P + 2, Length(Title) - P - 2);
    Title := Copy(Title, 1, P - 1);
    if Detail <> '' then
      Detail := UpperCase(Copy(Detail, 1, 1)) + Copy(Detail, 2, MaxInt);
  end;
  if Enabled then
  begin
    Ink := UiTextColor;
    Sub := UiMutedColor;
  end
  else
  begin
    Ink := UiMutedColor;
    Sub := Mix(UiMutedColor, Color, 40);
  end;
  TextR := TX - UiScale(Self, 12);
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := FontText;
  Canvas.Font.Style := [];
  if Detail = '' then
  begin
    Canvas.Font.Height := -UiScale(Self, 14);
    Canvas.Font.Color := Ink;
    DrawIn(Canvas, Title, Rect(0, 0, TextR, Height),
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  end
  else
  begin
    Canvas.Font.Height := -UiScale(Self, 14);
    Canvas.Font.Color := Ink;
    DrawIn(Canvas, Title, Rect(0, Height div 2 - UiScale(Self, 20), TextR, Height div 2 + 1),
      DT_LEFT or DT_BOTTOM or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
    Canvas.Font.Height := -UiScale(Self, 12);
    Canvas.Font.Color := Sub;
    DrawIn(Canvas, Detail, Rect(0, Height div 2 + UiScale(Self, 2), TextR,
      Height div 2 + UiScale(Self, 20)),
      DT_LEFT or DT_TOP or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  end;
  Canvas.Brush.Style := bsSolid;
end;

{ TUiSegmented }

constructor TUiSegmented.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque] - [csDoubleClicks];
  TabStop := True;
  DoubleBuffered := True;
  Cursor := crHandPoint;
  FItemIndex := -1;
  FHoverIndex := -1;
  Width := 138;
  Height := 32;
end;

procedure TUiSegmented.AddItem(const AGlyph, AFallback, AText, AHint: string;
  ALit: TColor);
var
  N: Integer;
begin
  N := Length(FItems);
  SetLength(FItems, N + 1);
  FItems[N].Glyph := AGlyph;
  FItems[N].Fallback := AFallback;
  FItems[N].Text := AText;
  FItems[N].Hint := AHint;
  FItems[N].Lit := ALit;
  Invalidate;
end;

function TUiSegmented.SegmentRect(AIndex: Integer): TRect;
var
  N: Integer;
begin
  N := Max(1, Length(FItems));
  Result := Rect(AIndex * Width div N, 0, (AIndex + 1) * Width div N, Height);
end;

function TUiSegmented.IndexAt(X, Y: Integer): Integer;
var
  I: Integer;
  R: TRect;
begin
  Result := -1;
  if (Y < 0) or (Y >= Height) then
    Exit;
  for I := 0 to High(FItems) do
  begin
    R := SegmentRect(I);
    if (X >= R.Left) and (X < R.Right) then
      Exit(I);
  end;
end;

procedure TUiSegmented.SetItemIndex(AValue: Integer);
begin
  if (AValue < -1) or (AValue > High(FItems)) then
    AValue := -1;
  if AValue <> FItemIndex then
  begin
    FItemIndex := AValue;
    Invalidate;
  end;
end;

procedure TUiSegmented.Select(AIndex: Integer);
begin
  if (AIndex < 0) or (AIndex > High(FItems)) or (AIndex = FItemIndex) then
    Exit;
  FItemIndex := AIndex;
  Invalidate;
  if Assigned(FOnChange) then
    FOnChange(Self);
end;

procedure TUiSegmented.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

procedure TUiSegmented.WMGetDlgCode(var Message: TWMGetDlgCode);
begin
  inherited;
  Message.Result := Message.Result or DLGC_WANTARROWS;  // Left / Right choose
end;

procedure TUiSegmented.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHoverIndex := -1;
  Invalidate;
end;

procedure TUiSegmented.CMEnabledChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TUiSegmented.DoEnter;
begin
  inherited;
  Invalidate;
end;

procedure TUiSegmented.DoExit;
begin
  inherited;
  Invalidate;
end;

procedure TUiSegmented.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited;
  I := IndexAt(X, Y);
  if I <> FHoverIndex then
  begin
    FHoverIndex := I;
    // Each choice says what it does
    if I >= 0 then
      Hint := FItems[I].Hint;
    Application.CancelHint;
    Invalidate;
  end;
end;

procedure TUiSegmented.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button = mbLeft) and Enabled then
    Select(IndexAt(X, Y));
end;

procedure TUiSegmented.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  case Key of
    VK_LEFT, VK_UP:
      Select(Max(0, FItemIndex - 1));
    VK_RIGHT, VK_DOWN:
      Select(Min(High(FItems), FItemIndex + 1));
  end;
end;

procedure TUiSegmented.Paint;
var
  G: TGPGraphics;
  I, M, IconW, TextW, Gap, X0: Integer;
  R, RI, RT: TRect;
  Thumb, Ink, Stroke, IconInk: TColor;
  S, FontName: string;
  IsIcon: Boolean;
  Rad: Single;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := BackColorOf(Self);
  Canvas.FillRect(ClientRect);
  if (Width < 8) or (Height < 8) then
    Exit;
  M := UiScale(Self, 3);
  Rad := UiScale(Self, 8);
  if GDark then
  begin
    Thumb := $00454545;
    Stroke := $00505050;
  end
  else
  begin
    Thumb := clWhite;
    Stroke := $00E5E5E5;
  end;
  G := NewGraphics(Canvas.Handle);
  try
    // WinUI segmented control: a quiet rounded track, the chosen item raised
    // as a card with a 1 px stroke
    FillRound(G, 0, 0, Width, Height, Rad, GpColor(TrackColor));
    for I := 0 to High(FItems) do
    begin
      R := SegmentRect(I);
      R.Inflate(-M, -M);
      if I = FItemIndex then
      begin
        FillRound(G, R.Left, R.Top + 1, R.Width, R.Height, Rad - M, MakeColor(18, 0, 0, 0));
        FillRound(G, R.Left, R.Top, R.Width, R.Height, Rad - M, GpColor(Thumb));
        StrokeRound(G, R.Left + 0.5, R.Top + 0.5, R.Width - 1, R.Height - 1, Rad - M,
          GpColor(Stroke), 1);
      end
      else if (I = FHoverIndex) and Enabled then
        FillRound(G, R.Left, R.Top, R.Width, R.Height, Rad - M, GpColor(Thumb, 90));
    end;
    if ShowsFocusMark(Self) then
      StrokeRound(G, 1, 1, Width - 2, Height - 2, Rad, GpColor(UiTextColor, 200),
        UiScale(Self, 2));
  finally
    G.Free;
  end;
  Canvas.Brush.Style := bsClear;
  for I := 0 to High(FItems) do
  begin
    R := SegmentRect(I);
    IsIcon := True;
    if (FItems[I].Glyph <> '') and (IconFontName <> '') then
    begin
      S := FItems[I].Glyph;
      FontName := IconFontName;
    end
    else if FItems[I].Fallback <> '' then
    begin
      S := FItems[I].Fallback;
      FontName := FontSymbol;
    end
    else
    begin
      S := FItems[I].Text;
      FontName := FontStrong;
      IsIcon := False;
    end;
    if I = FItemIndex then
      Ink := UiTextColor
    else
      Ink := UiMutedColor;
    IconInk := Ink;
    if IsIcon and (I = FItemIndex) and (FItems[I].Lit <> clNone) then
    begin
      IconInk := FItems[I].Lit;
      if GDark then
        IconInk := Mix(IconInk, clWhite, 30);
    end;
    if not Enabled then
    begin
      Ink := Mix(Ink, Color, 50);
      IconInk := Mix(IconInk, Color, 50);
    end;
    if FShowText and IsIcon and (FItems[I].Text <> '') then
    begin
      // Icon and word side by side ("☀ Day"), centred in the segment
      Canvas.Font.Name := FontName;
      Canvas.Font.Height := -UiScale(Self, 14);
      Canvas.Font.Style := [];
      IconW := Canvas.TextWidth(S);
      Canvas.Font.Name := FontText;
      Canvas.Font.Height := -UiScale(Self, 13);
      if I = FItemIndex then
        Canvas.Font.Style := [fsBold]
      else
        Canvas.Font.Style := [];
      Canvas.Font.Name := FontStrong;
      Canvas.Font.Style := [];
      TextW := Canvas.TextWidth(FItems[I].Text);
      Gap := UiScale(Self, 6);
      X0 := R.Left + (R.Width - IconW - Gap - TextW) div 2;
      if X0 < R.Left + M then
        X0 := R.Left + M;
      RI := Rect(X0, R.Top, X0 + IconW, R.Bottom);
      RT := Rect(X0 + IconW + Gap, R.Top, R.Right - M, R.Bottom);
      Canvas.Font.Name := FontName;
      Canvas.Font.Height := -UiScale(Self, 14);
      Canvas.Font.Color := IconInk;
      DrawIn(Canvas, S, RI, DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
      Canvas.Font.Name := FontStrong;
      Canvas.Font.Height := -UiScale(Self, 13);
      Canvas.Font.Color := Ink;
      DrawIn(Canvas, FItems[I].Text, RT,
        DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX or DT_END_ELLIPSIS);
    end
    else
    begin
      Canvas.Font.Name := FontName;
      if IsIcon then
      begin
        Canvas.Font.Height := -UiScale(Self, 15);
        Canvas.Font.Color := IconInk;
      end
      else
      begin
        Canvas.Font.Height := -UiScale(Self, 13);
        Canvas.Font.Color := Ink;
      end;
      Canvas.Font.Style := [];
      DrawIn(Canvas, S, R, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    end;
  end;
  Canvas.Brush.Style := bsSolid;
end;

{ TUiPill }

constructor TUiPill.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle - [csOpaque];
  FDotColor := $00AFA39C;  // grey
  Width := 180;
  Height := 28;
end;

procedure TUiPill.SetDotColor(AValue: TColor);
begin
  if FDotColor <> AValue then
  begin
    FDotColor := AValue;
    Invalidate;
  end;
end;

procedure TUiPill.CMTextChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

function TUiPill.IdealWidth: Integer;
begin
  Result := UiScale(Self, 12 + 8 + 8 + 14) +
    TextSizeOf(Caption, FontStrong, UiScale(Self, 12), DT_NOPREFIX).cx;
end;

procedure TUiPill.Paint;
var
  G: TGPGraphics;
  Dot: TColor;
  D, X: Integer;
begin
  if (Width < 8) or (Height < 8) then
    Exit;
  Dot := ThemeInk(FDotColor);
  D := UiScale(Self, 8);
  X := UiScale(Self, 12);
  G := NewGraphics(Canvas.Handle);
  try
    if GDark then
      FillRound(G, 0, 0, Width, Height, Height / 2, GpColor(Dot, 38))
    else
      FillRound(G, 0, 0, Width, Height, Height / 2, GpColor(Dot, 26));
    FillCircle(G, X, (Height - D) / 2, D, GpColor(Dot));
  finally
    G.Free;
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := FontStrong;
  Canvas.Font.Height := -UiScale(Self, 12);
  Canvas.Font.Style := [];
  if GDark then
    Canvas.Font.Color := Mix(Dot, clWhite, 25)
  else
    Canvas.Font.Color := Mix(Dot, clBlack, 35);
  DrawIn(Canvas, Caption, Rect(X + D + UiScale(Self, 8), 0, Width - UiScale(Self, 10), Height),
    DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  Canvas.Brush.Style := bsSolid;
end;

{ TUiDot }

constructor TUiDot.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle - [csOpaque];
  FDotColor := $00AFA39C;
  Width := 12;
  Height := 12;
end;

procedure TUiDot.SetDotColor(AValue: TColor);
begin
  if FDotColor <> AValue then
  begin
    FDotColor := AValue;
    Invalidate;
  end;
end;

procedure TUiDot.Paint;
var
  G: TGPGraphics;
  C: TColor;
  D, Inner: Single;
begin
  if (Width < 2) or (Height < 2) then
    Exit;
  C := ThemeInk(FDotColor);
  D := Min(Width, Height);
  Inner := D * 0.6;
  G := NewGraphics(Canvas.Handle);
  try
    FillCircle(G, 0, 0, D, GpColor(C, 55));
    FillCircle(G, (D - Inner) / 2, (D - Inner) / 2, Inner, GpColor(C));
  finally
    G.Free;
  end;
end;

{ TUiLogoTile }

constructor TUiLogoTile.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle - [csOpaque];
  Width := 44;
  Height := 44;
end;

procedure TUiLogoTile.SetGlyph(const AValue: string);
begin
  if FGlyph <> AValue then
  begin
    FGlyph := AValue;
    Invalidate;
  end;
end;

procedure TUiLogoTile.SetLetter(const AValue: string);
begin
  if FLetter <> AValue then
  begin
    FLetter := AValue;
    Invalidate;
  end;
end;

procedure TUiLogoTile.Paint;
var
  G: TGPGraphics;
  S: string;
begin
  if (Width < 4) or (Height < 4) then
    Exit;
  G := NewGraphics(Canvas.Handle);
  try
    FillRound(G, 0, 0, Width, Height, Height * 0.25, GpColor(UiAccent));
    // a soft light from the top, as the Fluent app tiles have
    FillRound(G, 0, 0, Width, Height * 0.55, Height * 0.25, GpColor(clWhite, 22));
  finally
    G.Free;
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Style := [];
  Canvas.Font.Color := clWhite;
  if (FGlyph <> '') and (IconFontName <> '') then
  begin
    S := FGlyph;
    Canvas.Font.Name := IconFontName;
    Canvas.Font.Height := -(Height * 50 div 100);
  end
  else
  begin
    S := FLetter;
    Canvas.Font.Name := FontStrong;
    Canvas.Font.Height := -(Height * 52 div 100);
  end;
  DrawIn(Canvas, S, ClientRect, DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  Canvas.Brush.Style := bsSolid;
end;

{ TUiBubble }

constructor TUiBubble.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle - [csOpaque];
  Visible := False;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.OnTimer := TimerTick;
end;

procedure TUiBubble.Popup(const AText: string; const ATarget: TRect;
  AMilliseconds: Cardinal);
var
  Sz: TSize;
  W, H, L, T, CX, Arrow, PadX, PadY, Edge: Integer;
begin
  if (Parent = nil) or (AText = '') then
    Exit;
  Caption := AText;
  PadX := UiScale(Self, 12);
  PadY := UiScale(Self, 6);
  Arrow := UiScale(Self, 6);
  Edge := UiScale(Self, 6);
  Sz := TextSizeOf(AText, FontText, UiScale(Self, 12), DT_NOPREFIX);
  W := Sz.cx + 2 * PadX;
  H := Sz.cy + 2 * PadY + Arrow;
  // Under the target, kept inside the parent
  CX := (ATarget.Left + ATarget.Right) div 2;
  L := CX - W div 2;
  if L + W > Parent.ClientWidth - Edge then
    L := Parent.ClientWidth - Edge - W;
  if L < Edge then
    L := Edge;
  T := ATarget.Bottom + UiScale(Self, 3);
  FArrowX := EnsureRange(CX - L, PadX, W - PadX);
  SetBounds(L, T, W, H);
  Visible := True;
  BringToFront;
  Invalidate;
  FTimer.Enabled := False;
  if AMilliseconds < 500 then
    FTimer.Interval := 500
  else
    FTimer.Interval := AMilliseconds;
  FTimer.Enabled := True;
end;

procedure TUiBubble.Dismiss;
begin
  FTimer.Enabled := False;
  Visible := False;
end;

procedure TUiBubble.TimerTick(Sender: TObject);
begin
  Dismiss;
end;

procedure TUiBubble.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  Dismiss;
end;

procedure TUiBubble.Paint;
var
  G: TGPGraphics;
  Path: TGPGraphicsPath;
  Brush: TGPSolidBrush;
  Back, Ink: TColor;
  Arrow: Integer;
  AX, AW, Base: Single;
begin
  if (Width < 8) or (Height < 8) then
    Exit;
  // Dark on the light look, light on the dark look: it stands out
  if GDark then
  begin
    Back := $00F0F0F0;
    Ink := $00202020;
  end
  else
  begin
    Back := $0037291F;  // #1F2937
    Ink := clWhite;
  end;
  Arrow := UiScale(Self, 6);
  G := NewGraphics(Canvas.Handle);
  try
    FillRound(G, 0, Arrow, Width, Height - Arrow, UiScale(Self, 8), GpColor(Back));
    // The arrow pointing up at the control
    AX := FArrowX;
    AW := Arrow;
    Base := Arrow + 1;
    Path := TGPGraphicsPath.Create;
    try
      Path.AddLine(AX - AW, Base, AX, 0.0);
      Path.AddLine(AX, 0.0, AX + AW, Base);
      Path.CloseFigure;
      Brush := TGPSolidBrush.Create(GpColor(Back));
      try
        G.FillPath(Brush, Path);
      finally
        Brush.Free;
      end;
    finally
      Path.Free;
    end;
  finally
    G.Free;
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := FontText;
  Canvas.Font.Height := -UiScale(Self, 12);
  Canvas.Font.Style := [];
  Canvas.Font.Color := Ink;
  DrawIn(Canvas, Caption, Rect(0, Arrow, Width, Height),
    DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  Canvas.Brush.Style := bsSolid;
end;

{ TUiStatusBar }

constructor TUiStatusBar.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle + [csOpaque] - [csDoubleClicks];
  DoubleBuffered := True;
  FDot := clNone;
  FMidDot := clNone;
  FRightInk := clNone;
  FHoverPart := -1;
  Height := 28;
end;

procedure TUiStatusBar.SetLeft(const AText, AHint: string; ADot: TColor);
begin
  if (FTexts[0] <> AText) or (FHints[0] <> AHint) or (FDot <> ADot) then
  begin
    FTexts[0] := AText;
    FHints[0] := AHint;
    FDot := ADot;
    if FHoverPart = 0 then
      Hint := AHint;
    Invalidate;
  end;
end;

procedure TUiStatusBar.SetMiddle(const AText, AHint: string; ADot: TColor);
begin
  if (FTexts[1] <> AText) or (FHints[1] <> AHint) or (FMidDot <> ADot) then
  begin
    FTexts[1] := AText;
    FHints[1] := AHint;
    FMidDot := ADot;
    if FHoverPart = 1 then
      Hint := AHint;
    Invalidate;
  end;
end;

procedure TUiStatusBar.SetRight(const AText, AHint: string; AInk: TColor);
begin
  if (FTexts[2] <> AText) or (FHints[2] <> AHint) or (FRightInk <> AInk) then
  begin
    FTexts[2] := AText;
    FHints[2] := AHint;
    FRightInk := AInk;
    if FHoverPart = 2 then
      Hint := AHint;
    Invalidate;
  end;
end;

procedure TUiStatusBar.WMEraseBkgnd(var Message: TWMEraseBkgnd);
begin
  Message.Result := 1;
end;

function TUiStatusBar.PartAt(X, Y: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to 2 do
    if (FTexts[I] <> '') and FParts[I].Contains(Point(X, Y)) then
      Exit(I);
end;

procedure TUiStatusBar.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  if FHoverPart <> -1 then
  begin
    FHoverPart := -1;
    Cursor := crDefault;
    Invalidate;
  end;
end;

procedure TUiStatusBar.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  P: Integer;
begin
  inherited;
  P := PartAt(X, Y);
  if P <> FHoverPart then
  begin
    FHoverPart := P;
    if P >= 0 then
      Hint := FHints[P]
    else
      Hint := '';
    Application.CancelHint;
    if (P = 0) and Assigned(FOnLeftClick) then
      Cursor := crHandPoint
    else
      Cursor := crDefault;
    Invalidate;
  end;
end;

procedure TUiStatusBar.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  if (Button = mbLeft) and (PartAt(X, Y) = 0) and Assigned(FOnLeftClick) then
    FOnLeftClick(Self);
end;

procedure TUiStatusBar.Paint;
var
  G: TGPGraphics;
  Pad, Gap, DotD, FontH, RightW, MidW, MidDotW, X: Integer;
  Ink: TColor;
begin
  Canvas.Brush.Style := bsSolid;
  Canvas.Brush.Color := StatusBarColor;
  Canvas.FillRect(ClientRect);
  Canvas.Pen.Style := psSolid;
  Canvas.Pen.Width := 1;
  Canvas.Pen.Color := UiBorderColor;
  Canvas.MoveTo(0, 0);
  Canvas.LineTo(Width, 0);
  Pad := UiScale(Self, 16);
  Gap := UiScale(Self, 24);
  DotD := UiScale(Self, 8);
  FontH := UiScale(Self, 12);
  // Right: always in full. Middle: before it (with its dot), at most half the
  // bar. Left: the rest, shortened with ... when needed.
  RightW := TextSizeOf(FTexts[2], FontText, FontH, DT_NOPREFIX).cx;
  FParts[2] := Rect(Width - Pad - RightW, 1, Width - Pad, Height);
  MidDotW := 0;
  if (FMidDot <> clNone) and (FTexts[1] <> '') then
    MidDotW := DotD + UiScale(Self, 8);
  MidW := Min(TextSizeOf(FTexts[1], FontText, FontH, DT_NOPREFIX).cx + MidDotW,
    Max(0, (Width - 2 * Pad) div 2));
  if FTexts[1] = '' then
    FParts[1] := Rect(FParts[2].Left, 1, FParts[2].Left, Height)
  else if FTexts[2] = '' then  // nothing on the right: the middle goes there
    FParts[1] := Rect(FParts[2].Left - MidW, 1, FParts[2].Left, Height)
  else
    FParts[1] := Rect(FParts[2].Left - Gap - MidW, 1, FParts[2].Left - Gap, Height);
  FParts[0] := Rect(Pad, 1, Max(Pad, FParts[1].Left - Gap), Height);
  // Left, with its dot
  X := FParts[0].Left;
  if (FDot <> clNone) and (FTexts[0] <> '') then
  begin
    G := NewGraphics(Canvas.Handle);
    try
      FillCircle(G, X, (Height - DotD) / 2, DotD, GpColor(ThemeInk(FDot)));
    finally
      G.Free;
    end;
    Inc(X, DotD + UiScale(Self, 8));
  end;
  Canvas.Brush.Style := bsClear;
  Canvas.Font.Name := FontText;
  Canvas.Font.Height := -FontH;
  if (FHoverPart = 0) and Assigned(FOnLeftClick) then
  begin
    Canvas.Font.Style := [fsUnderline];
    Canvas.Font.Color := UiTextColor;
  end
  else
  begin
    Canvas.Font.Style := [];
    Canvas.Font.Color := UiMutedColor;
  end;
  DrawIn(Canvas, FTexts[0], Rect(X, FParts[0].Top, FParts[0].Right, FParts[0].Bottom),
    DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  Canvas.Font.Style := [];
  Canvas.Font.Color := UiMutedColor;
  if MidDotW > 0 then
  begin
    G := NewGraphics(Canvas.Handle);
    try
      FillCircle(G, FParts[1].Left, (Height - DotD) / 2, DotD, GpColor(ThemeInk(FMidDot)));
    finally
      G.Free;
    end;
  end;
  DrawIn(Canvas, FTexts[1], Rect(FParts[1].Left + MidDotW, FParts[1].Top,
    FParts[1].Right, FParts[1].Bottom),
    DT_RIGHT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS or DT_NOPREFIX);
  if FRightInk <> clNone then
    Ink := ThemeInk(FRightInk)
  else
    Ink := UiMutedColor;
  Canvas.Font.Color := Ink;
  DrawIn(Canvas, FTexts[2], FParts[2],
    DT_RIGHT or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
  Canvas.Brush.Style := bsSolid;
end;

initialization

finalization
  FreeAndNil(GMeasure);

end.
