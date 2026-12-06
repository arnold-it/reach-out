unit ReachButtons;

{ A flat tool bar button with a small icon and a caption, for the viewer's
  tool bar. The icon is a character from Windows' own icon font (Segoe Fluent
  Icons on Windows 11, Segoe MDL2 Assets on Windows 10), so no image files are
  needed and it stays sharp at any size.

  It is a graphic control, not a window: it never takes the keyboard focus, so
  every key keeps going to the other PC. It follows the day / night look by
  itself (ReachTheme.GDark) and lights up under the mouse.

  The icon constants and IconFontName are shared with the main window's
  controls (ReachUi). }

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Types,
  System.Math, Vcl.Graphics, Vcl.Controls;

const
  // Icons (code points of the Windows icon fonts)
  icoChat = #$E8BD;
  icoSend = #$E898;
  icoRestart = #$E72C;
  icoSound = #$E767;
  icoMute = #$E74F;
  icoScreens = #$E7F4;
  icoShield = #$EA18;
  icoRecord = #$E7C8;
  icoStop = #$E71A;
  icoClose = #$E711;
  icoAdd = #$E710;
  icoHome = #$E80F;
  icoTraining = #$E7B3;
  icoFullScreen = #$E740;
  icoBackToWindow = #$E73F;
  icoZoom = #$E71E;
  icoToolbar = #$E700;  // three lines (menu)
  // Used by the main window (ReachUi controls)
  icoConnect = #$E703;
  icoCopy = #$E8C8;
  icoHistory = #$E81C;
  icoCheck = #$E73E;
  icoMonitor = #$E7F4;
  icoSun = #$E706;
  icoMoon = #$E708;

type
  TBarButton = class(TGraphicControl)
  private
    FGlyph: string;
    FGlyphColor: TColor;   // clNone = the text colour
    FDanger: Boolean;      // red when the mouse is over it (Disconnect)
    FFilled: Boolean;      // with Danger: always red, white text
    FHover: Boolean;
    FDown: Boolean;
    FCompact: Boolean;
    FFitText: string;
    procedure SetCompact(AValue: Boolean);
    procedure SetGlyph(const AValue: string);
    procedure SetGlyphColor(AValue: TColor);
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
    /// Makes the button just wide enough for its icon and caption.
    procedure FitWidth;
    property Glyph: string read FGlyph write SetGlyph;
    property GlyphColor: TColor read FGlyphColor write SetGlyphColor;
    property Danger: Boolean read FDanger write FDanger;
    /// A solid red button (Disconnect on the session bar), not only on hover.
    property Filled: Boolean read FFilled write FFilled;
    /// Icon only, no caption (a narrow window); the hint still names it.
    property Compact: Boolean read FCompact write SetCompact;
    /// FitWidth also makes room for this text, so the button keeps its width
    /// when its caption changes (Mute / Sound on).
    property FitText: string read FFitText write FFitText;
    property Caption;
    property OnClick;
  end;

/// The icon font this Windows has ('' when neither is installed).
function IconFontName: string;

implementation

uses
  Vcl.Forms, ReachTheme;

var
  GIconFont: string;
  GIconFontKnown: Boolean;
  GMeasure: TBitmap;

function IconFontName: string;
begin
  if not GIconFontKnown then
  begin
    GIconFontKnown := True;
    if Screen.Fonts.IndexOf('Segoe Fluent Icons') >= 0 then
      GIconFont := 'Segoe Fluent Icons'
    else if Screen.Fonts.IndexOf('Segoe MDL2 Assets') >= 0 then
      GIconFont := 'Segoe MDL2 Assets'
    else
      GIconFont := '';
  end;
  Result := GIconFont;
end;

const
  PadX = 10;      // room left and right (WinUI: 10 px)
  IconSize = 16;  // icon cell
  IconGap = 7;    // between the icon and the caption

{ TBarButton }

constructor TBarButton.Create(AOwner: TComponent);
begin
  inherited;
  // Not opaque: the bar shows through the rounded corners
  ControlStyle := ControlStyle - [csOpaque, csDoubleClicks];
  Width := 100;
  Height := 30;
  Cursor := crHandPoint;
  FGlyphColor := clNone;
end;

procedure TBarButton.SetGlyph(const AValue: string);
begin
  if FGlyph <> AValue then
  begin
    FGlyph := AValue;
    Invalidate;
  end;
end;

procedure TBarButton.SetGlyphColor(AValue: TColor);
begin
  if FGlyphColor <> AValue then
  begin
    FGlyphColor := AValue;
    Invalidate;
  end;
end;

procedure TBarButton.SetCompact(AValue: Boolean);
begin
  if FCompact <> AValue then
  begin
    FCompact := AValue;
    Invalidate;
  end;
end;

/// True when the caption is drawn: not compact, or there is no icon to show.
function ShowsCaption(AButton: TBarButton): Boolean;
begin
  Result := (AButton.Caption <> '') and
    not (AButton.Compact and (AButton.Glyph <> '') and (IconFontName <> ''));
end;

procedure TBarButton.FitWidth;
var
  W, TextW: Integer;
begin
  if GMeasure = nil then
    GMeasure := TBitmap.Create;
  if FFilled then
    GMeasure.Canvas.Font.Name := 'Segoe UI Semibold'
  else
    GMeasure.Canvas.Font.Name := 'Segoe UI';
  GMeasure.Canvas.Font.Height := -13;
  W := PadX * 2;
  if (FGlyph <> '') and (IconFontName <> '') then
    Inc(W, IconSize);
  if ShowsCaption(Self) then
  begin
    if (FGlyph <> '') and (IconFontName <> '') then
      Inc(W, IconGap);
    TextW := GMeasure.Canvas.TextWidth(StringReplace(Caption, '&&', '&', [rfReplaceAll]));
    if FFitText <> '' then
      TextW := Max(TextW, GMeasure.Canvas.TextWidth(FFitText));
    Inc(W, TextW);
  end;
  Width := W;
end;

procedure TBarButton.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHover := True;
  Invalidate;
end;

procedure TBarButton.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHover := False;
  FDown := False;
  Invalidate;
end;

procedure TBarButton.CMTextChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TBarButton.CMEnabledChanged(var Message: TMessage);
begin
  inherited;
  Invalidate;
end;

procedure TBarButton.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbLeft then
  begin
    FDown := True;
    Invalidate;
  end;
  inherited;
end;

procedure TBarButton.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if FDown then
  begin
    FDown := False;
    Invalidate;
  end;
  // (TControl has already fired OnClick by now, so a click handler must never
  // free the button itself; the viewer's handlers queue that instead)
  inherited;
end;

/// The caption's font: Disconnect (filled) is semibold, as in the mockup.
procedure SetCaptionFont(ACanvas: TCanvas; ABold: Boolean);
begin
  if ABold then
    ACanvas.Font.Name := 'Segoe UI Semibold'
  else
    ACanvas.Font.Name := 'Segoe UI';
  ACanvas.Font.Height := -13;
  ACanvas.Font.Style := [];
end;

procedure TBarButton.Paint;
var
  R, TextR: TRect;
  Back, Ink, Icon: TColor;
  X: Integer;
  S: string;
begin
  R := ClientRect;
  // WinUI command bar: text-coloured, a quiet fill under the mouse, 5 px corners
  if GDark then
    Ink := $00F7F4F3
  else
    Ink := $001F1B1B;
  if not Enabled then
  begin
    if GDark then
      Ink := $00707070
    else
      Ink := $00AFA39C;
  end;
  Back := clNone;
  if Enabled and FDanger and (FFilled or FHover or FDown) then
  begin
    // Disconnect: WinUI's critical red (by night the light pink with dark text)
    if GDark then
    begin
      if FHover or FDown then
        Back := $00BBB3FF
      else
        Back := $00A499FF;
      Ink := $000F0B2B;
    end
    else
    begin
      if FDown then
        Back := $00161FA0
      else if FHover then
        Back := $001827B1
      else
        Back := $001C2BC4;
      Ink := clWhite;
    end;
  end
  else if Enabled and (FHover or FDown) then
  begin
    if GDark then
    begin
      if FDown then
        Back := $00303030
      else
        Back := $003C3C3C;
    end
    else if FDown then
      Back := $00E2E0DE
    else
      Back := $00EBE9E7;
  end;
  if Back <> clNone then
  begin
    Canvas.Brush.Style := bsSolid;
    Canvas.Brush.Color := Back;
    Canvas.Pen.Color := Back;
    Canvas.RoundRect(R.Left, R.Top, R.Right, R.Bottom, 10, 10);
  end;
  Canvas.Brush.Style := bsClear;
  X := R.Left + PadX;
  // The icon
  if (FGlyph <> '') and (IconFontName <> '') then
  begin
    Icon := Ink;
    if (FGlyphColor <> clNone) and Enabled and not ((FHover or FDown or FFilled) and FDanger) then
      Icon := FGlyphColor;
    Canvas.Font.Name := IconFontName;
    if FFilled then
      Canvas.Font.Height := -(IconSize - 4)
    else
      Canvas.Font.Height := -IconSize;
    Canvas.Font.Style := [];
    Canvas.Font.Color := Icon;
    TextR := Rect(X, R.Top, X + IconSize, R.Bottom);
    DrawText(Canvas.Handle, PChar(FGlyph), -1, TextR,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_NOPREFIX);
    Inc(X, IconSize + IconGap);
  end;
  // The caption
  S := Caption;
  if ShowsCaption(Self) then
  begin
    SetCaptionFont(Canvas, FFilled);
    Canvas.Font.Color := Ink;
    TextR := Rect(X, R.Top, R.Right - PadX + 4, R.Bottom);
    DrawText(Canvas.Handle, PChar(S), -1, TextR,
      DT_LEFT or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS);
  end;
  Canvas.Brush.Style := bsSolid;
end;

initialization

finalization
  FreeAndNil(GMeasure);

end.
