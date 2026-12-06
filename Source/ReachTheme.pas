unit ReachTheme;

{ Day / night look with Delphi's own VCL styles: "Windows10" by day and
  "Windows10 Dark" by night. Both must be ticked under Project > Options >
  Application > Appearance; a style that is not linked in is skipped quietly
  and Reach keeps the plain Windows look.

  The style draws the title bars, menus, buttons, edit boxes, lists, check
  boxes, scroll bars and message boxes. Reach's own coloured surfaces (the
  blue header, the white cards, the flat buttons, the viewer's tool bar, the
  red Stop bar) and its coloured texts are kept out of the style: ThemeForm
  gives them their day colours or the matching night ones. Each window
  remembers its own day colours, so switching back is exact.

  Reach.dpr calls StartStyle before the first window is made. The main window
  switches with SetDarkStyle (its Sun | Auto | Moon switch); every other window
  calls ThemeForm once it is built. Controls that draw themselves (ReachUi,
  ReachButtons) read GDark while they paint; ThemeForm repaints them. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Generics.Collections,
  System.Types, Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls,
  Vcl.ExtCtrls;

const
  DayStyle = 'Windows10';
  NightStyle = 'Windows10 Dark';
  // Reach's own day colours (TColor is $00BBGGRR). A panel, label or
  // borderless edit box with one of these gets the night colour below from
  // ThemeForm; Reach's own controls (ReachUi) use the same colours.
  PageDay = $00F6F1EE;    // #EEF1F6 main window background
  FieldDay = $00FEFEFE;   // #FEFEFE partner ID box (WinUI text field)
  BarDay = $00F0E9E5;     // #E5E9F0 viewer tool bar
  TextDay = $0037291F;    // #1F2937
  MutedDay = $0080726B;   // #6B7280
  // Night: the greys of the Windows10 Dark style
  PageNight = $00202020;
  CardNight = $002B2B2B;
  FieldNight = $00222222; // the partner ID box at night (WinUI: a darker well)
  BarNight = $00383838;
  TextNight = $00F0F0F0;
  MutedNight = $00A8A8A8;

var
  /// True while the night look is on.
  GDark: Boolean;

/// Windows' own choice: Settings > Personalisation > Colours > app mode.
function WindowsUsesDark: Boolean;
/// Night or day for a switch position: 0 = follow Windows, 1 = day, 2 = night.
function WantDark(AMode: Integer): Boolean;
/// Sets the saved look before the first window is made (Reach.dpr).
procedure StartStyle;
/// Switches the VCL style and gives every open window its colours.
procedure SetDarkStyle(ADark: Boolean);
/// Gives AForm and everything on it the current day or night colours.
procedure ThemeForm(AForm: TCustomForm);
/// Re-themes every open window except AExcept (nil = all of them).
procedure ThemeAllForms(AExcept: TCustomForm);
/// A text colour set while the window is open (e.g. a green or grey notice):
/// the readable night version while the night look is on.
function ThemeInk(AColor: TColor): TColor;

implementation

uses
  System.IniFiles, System.Win.Registry, System.Math, Vcl.Themes;

type
  /// Reaches the protected Color and Font of any control.
  TControlAccess = class(TControl);

  /// Owned by a themed window: its controls' day colours (X = Color,
  /// Y = Font.Color). A control that is freed is forgotten straight away.
  TThemeMemory = class(TComponent)
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    Colors: TDictionary<TControl, TPoint>;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function DayColors(AControl: TControl): TPoint;
  end;

constructor TThemeMemory.Create(AOwner: TComponent);
begin
  inherited;
  Colors := TDictionary<TControl, TPoint>.Create;
end;

destructor TThemeMemory.Destroy;
begin
  FreeAndNil(Colors);
  inherited;
end;

procedure TThemeMemory.Notification(AComponent: TComponent; Operation: TOperation);
begin
  inherited;
  if (Operation = opRemove) and (Colors <> nil) and (AComponent is TControl) then
    Colors.Remove(TControl(AComponent));
end;

function TThemeMemory.DayColors(AControl: TControl): TPoint;
begin
  if not Colors.TryGetValue(AControl, Result) then
  begin
    Result := Point(TControlAccess(AControl).Color, TControlAccess(AControl).Font.Color);
    Colors.Add(AControl, Result);
    AControl.FreeNotification(Self);
  end;
end;

function MemoryOf(AForm: TCustomForm): TThemeMemory;
var
  I: Integer;
begin
  for I := 0 to AForm.ComponentCount - 1 do
    if AForm.Components[I] is TThemeMemory then
      Exit(TThemeMemory(AForm.Components[I]));
  Result := TThemeMemory.Create(AForm);
end;

function NightSurface(AColor: TColor): TColor;
begin
  case AColor of
    clWhite, clWindow: Result := CardNight;
    PageDay: Result := PageNight;
    FieldDay: Result := FieldNight;
    BarDay: Result := BarNight;
  else
    Result := AColor;  // a colour chosen on purpose: keep it
  end;
end;

function NightInk(AColor: TColor): TColor;
var
  R, G, B, Bright: Integer;
begin
  case AColor of
    clWindowText, clBlack, clBtnText, TextDay: Exit(TextNight);
    clGrayText, MutedDay: Exit(MutedNight);
    // Reach's own coloured texts, a little lighter so they read on dark grey
    $004AA316: Exit($0080DE4A);  // green #16A34A -> #4ADE80
    $002626DC: Exit($007171F8);  // red #DC2626 -> #F87171
    $000677D9: Exit($0024BFFB);  // amber #D97706 -> #FBBF24
    $00EB6325: Exit($00FAA560);  // blue #2563EB -> #60A5FA (the ID number)
  end;
  Result := AColor;
  if AColor < 0 then
    Exit;  // another system colour: the style draws it
  // Any other dark or middle grey text (the form designer's near-black
  // variants): light, so nothing dark stays on the dark background
  R := GetRValue(AColor);
  G := GetGValue(AColor);
  B := GetBValue(AColor);
  if Max(R, Max(G, B)) - Min(R, Min(G, B)) < 48 then
  begin
    Bright := (R * 299 + G * 587 + B * 114) div 1000;
    if Bright < 80 then
      Result := TextNight
    else if Bright < 170 then
      Result := MutedNight;
  end;
end;

function ThemeInk(AColor: TColor): TColor;
begin
  if GDark then
    Result := NightInk(AColor)
  else
    Result := AColor;
end;

procedure SetElements(AControl: TControl; AElements: TStyleElements);
begin
  if AControl.StyleElements <> AElements then
    AControl.StyleElements := AElements;
end;

procedure ThemeControl(AMem: TThemeMemory; AControl: TControl);
var
  Day: TPoint;
  Back: TColor;
begin
  // Buttons, edit boxes, lists and check boxes are left to the style; only
  // panels, labels and the borderless partner ID box carry our own colours
  if not ((AControl is TPanel) or (AControl is TLabel) or
    ((AControl is TEdit) and (TEdit(AControl).BorderStyle = bsNone))) then
    Exit;
  Day := AMem.DayColors(AControl);
  if AControl is TLabel then
  begin
    // Our own text colour, so a green, red or blue label keeps its colour
    SetElements(AControl, AControl.StyleElements - [seFont]);
    if GDark then
      TControlAccess(AControl).Font.Color := NightInk(Day.Y)
    else
      TControlAccess(AControl).Font.Color := Day.Y;
    Exit;
  end;
  if Day.X = clBtnFace then
  begin
    // A plain panel: the style's own background and text
    SetElements(AControl, AControl.StyleElements + [seClient, seFont]);
    Exit;
  end;
  SetElements(AControl, AControl.StyleElements - [seClient, seFont]);
  Back := Day.X;
  if GDark then
    Back := NightSurface(Day.X);
  TControlAccess(AControl).Color := Back;
  // The text only turns light when its background turned dark (a light
  // button on the red Stop bar keeps its dark text)
  if GDark and (Back <> Day.X) then
    TControlAccess(AControl).Font.Color := NightInk(Day.Y)
  else
    TControlAccess(AControl).Font.Color := Day.Y;
end;

procedure Walk(AMem: TThemeMemory; AParent: TWinControl);
var
  I: Integer;
  C: TControl;
begin
  for I := 0 to AParent.ControlCount - 1 do
  begin
    C := AParent.Controls[I];
    // A window shown inside another one (a helped PC's view in a tab of the
    // main window) remembers and themes its own colours
    if C is TCustomForm then
      Continue;
    ThemeControl(AMem, C);
    if C is TWinControl then
      Walk(AMem, TWinControl(C));
  end;
end;

procedure ThemeForm(AForm: TCustomForm);
var
  Mem: TThemeMemory;
  Day: TPoint;
begin
  if AForm = nil then
    Exit;
  Mem := MemoryOf(AForm);
  Day := Mem.DayColors(AForm);
  if Day.X = clBtnFace then
    SetElements(AForm, AForm.StyleElements + [seClient])
  else
  begin
    // Its own background: the main window's soft grey, the black viewer, the
    // white consent box, the red Stop bar
    SetElements(AForm, AForm.StyleElements - [seClient]);
    if GDark then
      TForm(AForm).Color := NightSurface(Day.X)
    else
      TForm(AForm).Color := Day.X;
  end;
  Walk(Mem, AForm);
  // Repaint the whole window, every control on it included: controls that
  // draw themselves (ReachUi, ReachButtons) pick their colours while painting
  if AForm.HandleAllocated then
    RedrawWindow(AForm.Handle, nil, 0, RDW_INVALIDATE or RDW_ERASE or
      RDW_ALLCHILDREN or RDW_FRAME)
  else
    AForm.Invalidate;
end;

procedure ThemeAllForms(AExcept: TCustomForm);
var
  I: Integer;
begin
  for I := 0 to Screen.CustomFormCount - 1 do
    if Screen.CustomForms[I] <> AExcept then
      ThemeForm(Screen.CustomForms[I]);
end;

function WindowsUsesDark: Boolean;
var
  Reg: TRegistry;
begin
  Result := False;
  Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_CURRENT_USER;
    if Reg.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') and
       Reg.ValueExists('AppsUseLightTheme') then
      Result := Reg.ReadInteger('AppsUseLightTheme') = 0;
  finally
    Reg.Free;
  end;
end;

function WantDark(AMode: Integer): Boolean;
begin
  case AMode of
    1: Result := False;
    2: Result := True;
  else
    Result := WindowsUsesDark;
  end;
end;

procedure SetDarkStyle(ADark: Boolean);
var
  Name: string;
begin
  GDark := ADark;
  if ADark then
    Name := NightStyle
  else
    Name := DayStyle;
  // A new style rebuilds every window, so only when it really changes.
  // False: no error box when the style is not linked in, just no style.
  if not SameText(TStyleManager.ActiveStyle.Name, Name) then
    TStyleManager.TrySetStyle(Name, False);
  ThemeAllForms(nil);
end;

procedure StartStyle;
var
  Ini: TIniFile;
  Mode: Integer;
begin
  // Hand the Open and Save dialogs back to Windows: with this hook on, a VCL
  // style swaps them for the old-style dialog and paints it only partly
  TStyleManager.SystemHooks := TStyleManager.SystemHooks - [shDialogs];
  // The switch position saved by the main window ([UI] Theme in Reach.ini)
  Ini := TIniFile.Create(IncludeTrailingPathDelimiter(
    GetEnvironmentVariable('APPDATA')) + 'Reach\Reach.ini');
  try
    Mode := Ini.ReadInteger('UI', 'Theme', 0);
  finally
    Ini.Free;
  end;
  SetDarkStyle(WantDark(Mode));
end;

end.
