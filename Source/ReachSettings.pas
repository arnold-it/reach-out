unit ReachSettings;

{ The Settings window (Options > Settings): tabs General, Network, Profile and
  License. It only edits a TReachSettings record; the main form loads that from
  Reach.ini before and saves and applies it after. The form is built in code,
  so it has no .dfm.

  A registered license key is locked on the License tab: it is shown, not
  editable, and only "Change license..." (after a warning) unlocks it, so a
  paid license is never lost by a stray click.

  ShowAbout is the Help > About box. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.UITypes, Vcl.Graphics,
  Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Dialogs,
  Vcl.Imaging.pngimage, Vcl.Imaging.jpeg, ReachTheme;

type
  /// What the License tab says about the saved key.
  TLicenseState = (
    licFree,       // no key of its own: the built-in free license
    licActive,     // own key, accepted by the server
    licUnchecked,  // own key, the server has not answered yet
    licRefused);   // own key, refused by the server: the free license is used

  TReachSettings = record
    StartPage: string;       // caption of the tab to open on ('' = the first)
    // General
    EdgeSwitch: Boolean;     // switch screens at the edge of the picture
    Unattended: Boolean;     // accept sessions without asking
    AutoElevate: Boolean;    // start Reach Out as administrator
    HideWallpaper: Boolean;  // helped PC shows a black desktop while I help
    StartWithWindows: Boolean; // start in the system tray at sign-in
    RecordFolder: string;    // where REC saves session recordings
    // Service
    ServiceMode: Boolean;    // the support service keeps Reach Out running
    ServiceInstalled: Boolean; // read only: Reach Support Agent is installed
    // Network
    RelayHost: string;
    RelayPort: Integer;
    RelayStatus: string;     // read only: connection state and server key
    RdpKeepDrawing: Boolean; // this PC's Remote Desktop window keeps drawing
                             // the remote PC when minimized
    // License
    LicenseKey: string;      // '' = the built-in free license
    LicenseInfo: string;     // read only: what the server says about it
    LicenseState: TLicenseState;
    LicenseTier: string;     // read only: e.g. 'Pro' while licActive
    OnRegister: TProc;       // opens the registration window (main form)
    // Updates (main form, ReachUpdate)
    UpdateStatus: TFunc<string>;    // the state in words, read while the tab shows
    UpdateReady: TFunc<Boolean>;    // a checked new version waits to be installed
    OnCheckUpdate: TProc;           // check now
    OnInstallUpdate: TProc;         // install now (the main form does it once
                                    // this window has closed)
    // Profile
    ProfileName: string;
    Company: string;
    Email: string;
    Phone: string;
    PicturePath: string;     // '' = no picture
    ComputerName: string;    // read only
    WindowsUser: string;     // read only
    ReachID: string;         // read only
  end;

/// Shows the Settings window; True (with ASettings changed) when OK was clicked.
function EditSettings(var ASettings: TReachSettings): Boolean;

/// Help > About: name, version, and the facts a support call needs
/// (ADetails = label, value, label, value, ...; Windows is added here).
procedure ShowAbout(const AName, ABuild: string; const ADetails: array of string);

/// Remote Desktop (mstsc) on this PC keeps the remote PC drawing while its
/// window is minimized: HKCU\Software\Microsoft\Terminal Server Client,
/// RemoteDesktop_SuppressWhenMinimized = 2. Without it a minimized Remote
/// Desktop window stops the remote screen, so Reach Out there sends nothing.
function RdpKeepsDrawing: Boolean;
procedure SetRdpKeepsDrawing(AOn: Boolean);

const
  DefaultRelayHostName = '127.0.0.1';  // no built-in server: the one on this PC
  DefaultRelayPortNumber = 47800;

implementation

uses
  Winapi.ShellAPI, System.Win.Registry, Vcl.Clipbrd, ReachEmbed, ReachUi;

const
  /// Reach Out on the supplier's web site (Help > About)
  ReachWebPage = 'https://arnoldit.nl/software/#reach-out';
  ReachDownloadPage = 'https://arnoldit.nl/software/reach-out/#download';
  RdpClientKey = 'Software\Microsoft\Terminal Server Client';
  RdpSuppressValue = 'RemoteDesktop_SuppressWhenMinimized';

function RdpKeepsDrawing: Boolean;
var
  R: TRegistry;
begin
  Result := False;
  R := TRegistry.Create(KEY_READ);
  try
    R.RootKey := HKEY_CURRENT_USER;
    if R.OpenKeyReadOnly(RdpClientKey) and R.ValueExists(RdpSuppressValue) then
      Result := R.ReadInteger(RdpSuppressValue) = 2;
  except
    Result := False;
  end;
  R.Free;
end;

procedure SetRdpKeepsDrawing(AOn: Boolean);
var
  R: TRegistry;
begin
  R := TRegistry.Create(KEY_READ or KEY_WRITE);
  try
    R.RootKey := HKEY_CURRENT_USER;
    if AOn then
    begin
      if R.OpenKey(RdpClientKey, True) then
        R.WriteInteger(RdpSuppressValue, 2);
    end
    else if R.OpenKey(RdpClientKey, False) and R.ValueExists(RdpSuppressValue) then
      R.DeleteValue(RdpSuppressValue);  // back to the Windows default
  except
    // not allowed here: leave it as it is
  end;
  R.Free;
end;

type
  /// Opens the link in the About box in the web browser.
  TAboutLink = class
    class procedure LinkClick(Sender: TObject; const Link: string;
      LinkType: TSysLinkType);
    class procedure ChangesClick(Sender: TObject);
    class procedure CopyClick(Sender: TObject);
  end;

var
  /// The About box's details as plain text, for its Copy details button.
  GAboutText: string;

class procedure TAboutLink.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := GAboutText;
  (Sender as TButton).Caption := 'Copied';
end;

class procedure TAboutLink.LinkClick(Sender: TObject; const Link: string;
  LinkType: TSysLinkType);
begin
  ShellExecute(0, 'open', PChar(Link), nil, nil, SW_SHOWNORMAL);
end;

/// Docs\CHANGES.txt, compiled into Reach.exe as resource CHANGES (Changes.rc);
/// '' when it is not there.
function ChangesText: string;
var
  Res: TResourceStream;
  Text: TStringStream;
begin
  Result := '';
  if FindResource(HInstance, 'CHANGES', RT_RCDATA) = 0 then
    Exit;
  Res := TResourceStream.Create(HInstance, 'CHANGES', RT_RCDATA);
  try
    Text := TStringStream.Create('', TEncoding.UTF8);
    try
      Text.CopyFrom(Res, 0);
      Result := Text.DataString;
    finally
      Text.Free;
    end;
  finally
    Res.Free;
  end;
end;

/// Help > About > What's new: the changelog in a window of its own.
class procedure TAboutLink.ChangesClick(Sender: TObject);
var
  F: TForm;
  M: TMemo;
begin
  F := TForm.CreateNew(nil);
  try
    F.Caption := 'What''s new';
    F.Position := poMainFormCenter;
    F.Font.Name := 'Segoe UI';
    F.Font.Height := -12;
    F.ClientWidth := 640;
    F.ClientHeight := 480;
    M := TMemo.Create(F);
    M.Parent := F;
    M.Align := alClient;
    M.ReadOnly := True;
    M.ScrollBars := ssVertical;
    M.Font.Name := 'Consolas';
    M.Text := ChangesText;
    ThemeForm(F);
    F.ShowModal;
  finally
    F.Free;
  end;
end;

type
  TSettingsForm = class(TForm)
  private
    FPages: TPageControl;
    // General
    FEdge, FUnattended, FElevate, FWallpaper, FAutoStart: TCheckBox;
    FRecordFolder: TEdit;
    // Service
    FServiceMode: TCheckBox;
    // Network
    FHost, FPort: TEdit;
    FRdpDraw: TCheckBox;
    // License
    FKey: TEdit;
    FKeyValue: string;        // the saved key; what Store returns while locked
    FKeyLocked: Boolean;      // a key of its own, not unlocked with Change license
    FChanging: Boolean;       // Change license was clicked: the box is for a new key
    FGoFree: Boolean;         // Use the free license was clicked
    FLicenseTier: string;
    FLicenseHead: TLabel;
    FLicenseInfo: TLabel;
    FLicenseHint: TLabel;
    FFreeBtn, FRegisterBtn, FChangeBtn: TButton;
    FOnRegister: TProc;
    // Updates
    FUpdateStatus: TFunc<string>;
    FUpdateReady: TFunc<Boolean>;
    FOnCheckUpdate, FOnInstallUpdate: TProc;
    FUpdateText: TLabel;
    FInstallBtn: TButton;
    FUpdateTimer: TTimer;
    // Profile
    FName, FCompany, FEmail, FPhone: TEdit;
    FPicture: TImage;
    FPicturePath: string;
    procedure UpdateTick(Sender: TObject);
    procedure CheckUpdateClick(Sender: TObject);
    procedure InstallUpdateClick(Sender: TObject);
    procedure DownloadPageClick(Sender: TObject);
    function AddTab(const ACaption: string): TWinControl;
    function AddLabel(AParent: TWinControl; ATop: Integer; const AText: string;
      AWidth: Integer = 420): TLabel;
    function AddEdit(AParent: TWinControl; ATop: Integer; const ACaption,
      AText: string; AReadOnly: Boolean = False): TEdit;
    function AddCheck(AParent: TWinControl; ATop: Integer; const ACaption,
      AHint: string; AChecked: Boolean; AHintHeight: Integer = 34): TCheckBox;
    procedure DefaultServerClick(Sender: TObject);
    procedure BrowseFolderClick(Sender: TObject);
    procedure FreeLicenseClick(Sender: TObject);
    procedure RegisterClick(Sender: TObject);
    procedure ChangeLicenseClick(Sender: TObject);
    procedure ShowKeyLock;
    procedure BrowsePictureClick(Sender: TObject);
    procedure RemovePictureClick(Sender: TObject);
    procedure ShowPicture;
    procedure CheckOk(Sender: TObject; var CanClose: Boolean);
  public
    constructor CreateSettings(const S: TReachSettings);
    procedure Store(var S: TReachSettings);
  end;

function EditSettings(var ASettings: TReachSettings): Boolean;
var
  F: TSettingsForm;
begin
  F := TSettingsForm.CreateSettings(ASettings);
  try
    Result := F.ShowModal = mrOk;
    if Result then
      F.Store(ASettings);
  finally
    F.Free;
  end;
end;

{ TSettingsForm }

function TSettingsForm.AddTab(const ACaption: string): TWinControl;
var
  Sheet: TTabSheet;
  Pnl: TPanel;
begin
  Sheet := TTabSheet.Create(Self);
  Sheet.PageControl := FPages;
  Sheet.Caption := ACaption;
  // A plain panel fills the page, so the night look can colour it (a themed
  // tab page cannot be coloured)
  Pnl := TPanel.Create(Self);
  Pnl.Parent := Sheet;
  Pnl.Align := alClient;
  Pnl.BevelOuter := bvNone;
  Pnl.ParentBackground := False;
  Pnl.Color := clWindow;
  Result := Pnl;
end;

function TSettingsForm.AddLabel(AParent: TWinControl; ATop: Integer;
  const AText: string; AWidth: Integer): TLabel;
begin
  Result := TLabel.Create(Self);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.SetBounds(16, ATop, AWidth, 34);
  Result.Caption := AText;
end;

function TSettingsForm.AddEdit(AParent: TWinControl; ATop: Integer;
  const ACaption, AText: string; AReadOnly: Boolean): TEdit;
var
  L: TLabel;
begin
  L := TLabel.Create(Self);
  L.Parent := AParent;
  L.SetBounds(16, ATop + 3, 110, 15);
  L.Caption := ACaption;
  Result := TEdit.Create(Self);
  Result.Parent := AParent;
  Result.SetBounds(130, ATop, 300, 23);
  Result.Text := AText;
  Result.ReadOnly := AReadOnly;
  if AReadOnly then
    Result.Color := clBtnFace;
end;

function TSettingsForm.AddCheck(AParent: TWinControl; ATop: Integer;
  const ACaption, AHint: string; AChecked: Boolean; AHintHeight: Integer): TCheckBox;
var
  L: TLabel;
begin
  Result := TCheckBox.Create(Self);
  Result.Parent := AParent;
  Result.SetBounds(16, ATop, 420, 19);
  Result.Caption := ACaption;
  Result.Checked := AChecked;
  if AHint <> '' then
  begin
    L := AddLabel(AParent, ATop + 20, AHint);
    L.Font.Color := clGrayText;
    L.Height := AHintHeight;
  end;
end;

constructor TSettingsForm.CreateSettings(const S: TReachSettings);
var
  Tab: TWinControl;
  Bottom: TPanel;
  B: TButton;
  I: Integer;
begin
  inherited CreateNew(nil);
  Caption := 'Settings';
  BorderStyle := bsDialog;
  ClientWidth := 480;
  ClientHeight := 480;
  Position := poMainFormCenter;
  OnCloseQuery := CheckOk;

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := 44;
  Bottom.BevelOuter := bvNone;
  B := TButton.Create(Self);
  B.Parent := Bottom;
  B.SetBounds(296, 10, 80, 25);
  B.Caption := 'OK';
  B.Default := True;
  B.ModalResult := mrOk;
  B := TButton.Create(Self);
  B.Parent := Bottom;
  B.SetBounds(384, 10, 80, 25);
  B.Caption := 'Cancel';
  B.Cancel := True;
  B.ModalResult := mrCancel;

  FPages := TPageControl.Create(Self);
  FPages.Parent := Self;
  FPages.Align := alClient;

  // General
  Tab := AddTab('General');
  FEdge := AddCheck(Tab, 16, 'Switch screens at the edge of the picture',
    'When helping a PC with more screens: push the mouse against the left or ' +
    'right edge of the picture to go to the screen on that side.', S.EdgeSwitch);
  FUnattended := AddCheck(Tab, 84, 'Unattended access',
    'Helpers can connect to this PC without anyone clicking Allow. The main ' +
    'window still shows every session.', S.Unattended);
  FElevate := AddCheck(Tab, 152, 'Always start Reach Out as administrator',
    'Windows may ask for permission each time Reach starts. If Reach Support ' +
    'Agent is running, admin support is provided by the service after you allow ' +
    'the session, without elevating the whole Reach window.',
    S.AutoElevate);
  FWallpaper := AddCheck(Tab, 220, 'Black desktop on the PC I help (faster)',
    'Hides the desktop background of the helped PC during the session, so ' +
    'there is far less to send. Untick to see their own background.',
    S.HideWallpaper);
  FAutoStart := AddCheck(Tab, 288, 'Start with Windows (in the system tray)',
    'Reach Out starts hidden next to the clock when you sign in, ready for ' +
    'your helper. Turns on Keep this ID and Unattended access, which it needs.',
    S.StartWithWindows);
  FRecordFolder := AddEdit(Tab, 360, 'Recordings folder', S.RecordFolder);
  FRecordFolder.Width := 250;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(386, 359, 80, 25);
  B.Caption := 'Browse...';
  B.OnClick := BrowseFolderClick;

  // Service
  Tab := AddTab('Service');
  FServiceMode := AddCheck(Tab, 16, 'Run Reach Out as a service (always reachable)',
    'The Reach Support Agent service keeps Reach Out running in the background ' +
    'for whoever is signed in to this PC, and starts it again when it is closed. ' +
    'A helper can then always connect with this PC''s ID. Turns on Keep this ID. ' +
    'Windows asks for administrator permission to change this.',
    S.ServiceMode, 68);
  AddLabel(Tab, 112, 'When a helper connects, the person at this PC is asked ' +
    'whether the helper may take control (Allow or Deny). To connect without ' +
    'that question, also turn on Unattended access on the General tab (Pro).').Height := 52;
  AddLabel(Tab, 172, 'Nobody signed in: Reach Out starts as soon as someone signs ' +
    'in. The sign-in screen itself cannot be reached before that.');
  if not S.ServiceInstalled then
  begin
    FServiceMode.Enabled := S.ServiceMode;  // can still be switched off
    AddLabel(Tab, 220, 'Needs the Reach Support Agent service, which the full ' +
      'setup (ReachSetup.exe) installs. It is not installed on this PC.').Font.Color :=
      clRed;
  end;

  // Network
  Tab := AddTab('Network');
  FHost := AddEdit(Tab, 16, 'Server', S.RelayHost);
  FPort := AddEdit(Tab, 48, 'Port', IntToStr(S.RelayPort));
  FPort.NumbersOnly := True;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(130, 80, 140, 25);
  B.Caption := 'Default server';
  B.OnClick := DefaultServerClick;
  // The server this PC gets its ID from (no longer in the status bar)
  AddLabel(Tab, 118, 'Current connection: ' + S.RelayStatus, 440).Height := 50;
  AddLabel(Tab, 176, 'Another server takes effect after Reach Out restarts. Its ' +
    'key is learned and remembered on the first connection.', 440).Font.Color :=
    clGrayText;
  // (four lines of hint: it is the longest one)
  FRdpDraw := AddCheck(Tab, 236, 'Remote Desktop keeps drawing when minimized',
    'For Remote Desktop windows on this PC: the remote PC''s screen keeps going ' +
    'while the window is minimized, so Reach Out there can still show it. Takes ' +
    'effect for the next Remote Desktop connection. On by default.', S.RdpKeepDrawing,
    68);

  // Profile
  Tab := AddTab('Profile');
  FName := AddEdit(Tab, 16, 'Name', S.ProfileName);
  FCompany := AddEdit(Tab, 48, 'Company', S.Company);
  FEmail := AddEdit(Tab, 80, 'E-mail', S.Email);
  FPhone := AddEdit(Tab, 112, 'Phone', S.Phone);
  AddEdit(Tab, 152, 'Computer name', S.ComputerName, True);
  AddEdit(Tab, 184, 'Windows user', S.WindowsUser, True);
  AddEdit(Tab, 216, 'Reach ID', S.ReachID, True);
  FPicture := TImage.Create(Self);
  FPicture.Parent := Tab;
  FPicture.SetBounds(130, 252, 64, 64);
  FPicture.Proportional := True;
  FPicture.Stretch := True;
  FPicture.Center := True;
  with TLabel.Create(Self) do
  begin
    Parent := Tab;
    SetBounds(16, 255, 110, 15);
    Caption := 'Picture';
  end;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(206, 256, 100, 25);
  B.Caption := 'Choose...';
  B.OnClick := BrowsePictureClick;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(206, 288, 100, 25);
  B.Caption := 'Remove';
  B.OnClick := RemovePictureClick;
  FPicturePath := S.PicturePath;
  ShowPicture;

  // License (always the last tab)
  Tab := AddTab('License');
  FKeyValue := Trim(S.LicenseKey);
  FLicenseTier := Trim(S.LicenseTier);
  FKeyLocked := (S.LicenseState <> licFree) and (FKeyValue <> '');
  FLicenseHead := AddLabel(Tab, 16, '', 440);
  FLicenseHead.Height := 24;
  FLicenseHead.Font.Height := -15;
  FLicenseHead.Font.Style := [fsBold];
  case S.LicenseState of
    licActive:
      begin
        if SameText(FLicenseTier, 'Free') or (FLicenseTier = '') then
          FLicenseHead.Caption := 'Registered license active on this PC'
        else
          FLicenseHead.Caption := FLicenseTier + ' license active on this PC';
        FLicenseHead.Font.Color := $004AA316;  // green
      end;
    licUnchecked:
      begin
        FLicenseHead.Caption := 'License key saved, not checked by the server yet';
        FLicenseHead.Font.Color := $000677D9;  // amber
      end;
    licRefused:
      begin
        FLicenseHead.Caption := 'This license key was not accepted';
        FLicenseHead.Font.Color := $002626DC;  // red
      end;
  else
    FLicenseHead.Caption := 'Free license';
  end;
  FLicenseInfo := AddLabel(Tab, 44, S.LicenseInfo, 440);
  FLicenseInfo.Height := 50;
  FKey := AddEdit(Tab, 100, 'License key', FKeyValue);
  FChangeBtn := TButton.Create(Self);
  FChangeBtn.Parent := Tab;
  FChangeBtn.SetBounds(130, 132, 160, 25);
  FChangeBtn.Caption := 'Change license...';
  FChangeBtn.OnClick := ChangeLicenseClick;
  FFreeBtn := TButton.Create(Self);
  FFreeBtn.Parent := Tab;
  FFreeBtn.SetBounds(130, 132, 160, 25);
  FFreeBtn.Caption := 'Use the free license';
  FFreeBtn.OnClick := FreeLicenseClick;
  FRegisterBtn := TButton.Create(Self);
  FRegisterBtn.Parent := Tab;
  FRegisterBtn.SetBounds(298, 132, 160, 25);
  FRegisterBtn.Caption := 'Register for a license...';
  FRegisterBtn.OnClick := RegisterClick;
  FOnRegister := S.OnRegister;
  if FKeyLocked then
    FLicenseHint := AddLabel(Tab, 170, 'The key is locked, so this license cannot ' +
      'be removed by accident. Click Change license to enter another key or to go ' +
      'back to the free license.', 440)
  else
    FLicenseHint := AddLabel(Tab, 170, 'Paste a key you received to change the ' +
      'license; leave it empty for the built-in free license. The server checks ' +
      'it when you click OK.', 440);
  FLicenseHint.Height := 50;
  FLicenseHint.Font.Color := clGrayText;
  ShowKeyLock;

  // Updates: is Reach Out up to date, and check now
  Tab := AddTab('Updates');
  FUpdateStatus := S.UpdateStatus;
  FUpdateReady := S.UpdateReady;
  FOnCheckUpdate := S.OnCheckUpdate;
  FOnInstallUpdate := S.OnInstallUpdate;
  with AddLabel(Tab, 16, 'Updates', 440) do
  begin
    Height := 24;
    Font.Height := -15;
    Font.Style := [fsBold];
  end;
  // What this tab is for
  with AddLabel(Tab, 44, 'Reach Out looks for a new version a few minutes after it ' +
    'starts and then every 3 hours. With Pro and Corporate a new version installs by ' +
    'itself as soon as Reach Out is not in use (no session, window not in front); ' +
    'with the free license Reach Out tells you, and you download it yourself. Check ' +
    'now looks right away and shows what it found.', 440) do
  begin
    Height := 80;
    Font.Color := clGrayText;
  end;
  FUpdateText := AddLabel(Tab, 128, '', 440);
  FUpdateText.Height := 110;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(16, 244, 130, 27);
  B.Caption := 'Check now';
  B.OnClick := CheckUpdateClick;
  FInstallBtn := TButton.Create(Self);
  FInstallBtn.Parent := Tab;
  FInstallBtn.SetBounds(154, 244, 130, 27);
  FInstallBtn.Caption := 'Install now';
  FInstallBtn.OnClick := InstallUpdateClick;
  B := TButton.Create(Self);
  B.Parent := Tab;
  B.SetBounds(292, 244, 150, 27);
  B.Caption := 'Download page...';
  B.OnClick := DownloadPageClick;
  with AddLabel(Tab, 282, 'Safe: every update is digitally signed by the supplier ' +
    'and checked before it is installed; anything else is refused. Your settings, ' +
    'kept ID and license stay as they are.', 440) do
  begin
    Height := 50;
    Font.Color := clGrayText;
  end;
  FUpdateTimer := TTimer.Create(Self);
  FUpdateTimer.Interval := 500;
  FUpdateTimer.OnTimer := UpdateTick;
  UpdateTick(nil);

  FPages.ActivePageIndex := 0;
  for I := 0 to FPages.PageCount - 1 do
    if (S.StartPage <> '') and SameText(FPages.Pages[I].Caption, S.StartPage) then
      FPages.ActivePageIndex := I;
  ThemeForm(Self);
end;

function MaskedKey(const AKey: string): string;
begin
  // Enough to recognise the key, not enough to copy it from the screen
  if Length(AKey) <= 12 then
    Result := AKey
  else
    Result := Copy(AKey, 1, 7) + '...' + Copy(AKey, Length(AKey) - 4, 5);
end;

procedure TSettingsForm.ShowKeyLock;
begin
  if FKeyLocked then
  begin
    FKey.Text := MaskedKey(FKeyValue);
    FKey.ReadOnly := True;
    FKey.Color := clBtnFace;
  end
  else
  begin
    FKey.ReadOnly := False;
    FKey.Color := clWindow;
  end;
  FChangeBtn.Visible := FKeyLocked;
  FFreeBtn.Visible := not FKeyLocked;
end;

procedure TSettingsForm.ChangeLicenseClick(Sender: TObject);
var
  What: string;
begin
  if SameText(FLicenseTier, 'Free') or (FLicenseTier = '') then
    What := 'its own license key'
  else
    What := 'a ' + FLicenseTier + ' license';
  if MessageDlg('This PC has ' + What + '. If you remove the key or enter ' +
    'another one, this license stops working on this PC until its key is ' +
    'entered again.' + sLineBreak + sLineBreak + 'Keep the key from your ' +
    'e-mail at hand. Change the license anyway?', mtWarning, [mbYes, mbNo], 0,
    mbNo) <> mrYes then
    Exit;
  // The saved key is never shown in full (it could be copied and used
  // elsewhere): the box starts empty, for a new key to be pasted
  FKeyLocked := False;
  FChanging := True;
  FKey.Text := '';
  FKey.TextHint := 'Paste the new license key here';
  ShowKeyLock;
  FLicenseHint.Caption := 'Paste the new key, or click Use the free license. ' +
    'Nothing changes until you click OK; an empty box or Cancel keeps the current ' +
    'license. If the server refuses a new key, Reach Out goes back to this one.';
  FKey.SetFocus;
end;

procedure TSettingsForm.ShowPicture;
begin
  FPicture.Picture := nil;
  if (FPicturePath <> '') and FileExists(FPicturePath) then
    try
      FPicture.Picture.LoadFromFile(FPicturePath);
    except
      FPicture.Picture := nil;  // not a picture we can show
    end;
end;

procedure TSettingsForm.BrowsePictureClick(Sender: TObject);
var
  Dlg: TOpenDialog;
begin
  Dlg := TOpenDialog.Create(nil);
  try
    Dlg.Title := 'Choose a profile picture';
    Dlg.Filter := 'Pictures (*.png;*.jpg;*.jpeg;*.bmp)|*.png;*.jpg;*.jpeg;*.bmp';
    if Dlg.Execute then
    begin
      FPicturePath := Dlg.FileName;
      ShowPicture;
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TSettingsForm.RemovePictureClick(Sender: TObject);
begin
  FPicturePath := '';
  ShowPicture;
end;

procedure TSettingsForm.BrowseFolderClick(Sender: TObject);
var
  Dlg: TFileOpenDialog;
begin
  Dlg := TFileOpenDialog.Create(nil);
  try
    Dlg.Title := 'Folder for session recordings';
    Dlg.Options := Dlg.Options + [fdoPickFolders, fdoForceFileSystem];
    if DirectoryExists(FRecordFolder.Text) then
      Dlg.DefaultFolder := FRecordFolder.Text;
    if Dlg.Execute then
      FRecordFolder.Text := Dlg.FileName;
  finally
    Dlg.Free;
  end;
end;

procedure TSettingsForm.DefaultServerClick(Sender: TObject);
begin
  // A Reach Out made for a customer's own server: that server is the default
  if Trim(EmbeddedConfig.ReadString('Relay', 'Host', '')) <> '' then
  begin
    FHost.Text := Trim(EmbeddedConfig.ReadString('Relay', 'Host', ''));
    FPort.Text := IntToStr(EmbeddedConfig.ReadInteger('Relay', 'Port',
      DefaultRelayPortNumber));
    Exit;
  end;
  FHost.Text := DefaultRelayHostName;
  FPort.Text := IntToStr(DefaultRelayPortNumber);
end;

procedure TSettingsForm.RegisterClick(Sender: TObject);
begin
  // Register as a person or a company; the key comes back by itself
  if Assigned(FOnRegister) then
    FOnRegister();
end;

procedure TSettingsForm.UpdateTick(Sender: TObject);
begin
  // The update state, kept current while the window is open (a check runs
  // in the background)
  if Assigned(FUpdateStatus) then
    FUpdateText.Caption := FUpdateStatus()
  else
    FUpdateText.Caption := 'Updates are not available in this window.';
  FInstallBtn.Enabled := Assigned(FUpdateReady) and FUpdateReady();
end;

procedure TSettingsForm.CheckUpdateClick(Sender: TObject);
begin
  if Assigned(FOnCheckUpdate) then
    FOnCheckUpdate();
  UpdateTick(nil);
end;

procedure TSettingsForm.InstallUpdateClick(Sender: TObject);
begin
  if not Assigned(FOnInstallUpdate) then
    Exit;
  if MessageDlg('Install the new version now? Reach Out closes and starts again on ' +
    'the new version in a moment. Changes in this window are not saved.',
    mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    Exit;
  FOnInstallUpdate();  // the main form installs once this window has closed
  ModalResult := mrCancel;
end;

procedure TSettingsForm.DownloadPageClick(Sender: TObject);
begin
  ShellExecute(Handle, 'open', ReachDownloadPage, nil, nil, SW_SHOWNORMAL);
end;

procedure TSettingsForm.FreeLicenseClick(Sender: TObject);
begin
  FKey.Text := '';
  FGoFree := True;  // an empty box now really means the free license
  FLicenseHint.Caption := 'Click OK to use the built-in free license on this PC.';
end;

procedure TSettingsForm.CheckOk(Sender: TObject; var CanClose: Boolean);
var
  Port: Integer;
begin
  if ModalResult <> mrOk then
    Exit;
  Port := StrToIntDef(FPort.Text, 0);
  if Trim(FHost.Text) = '' then
  begin
    FPages.ActivePageIndex := 2;  // Network
    MessageDlg('Enter the server name, or click Default server.', mtWarning,
      [mbOK], 0);
    CanClose := False;
  end
  else if (Port < 1) or (Port > 65535) then
  begin
    FPages.ActivePageIndex := 2;  // Network
    MessageDlg('The port must be a number from 1 to 65535.', mtWarning, [mbOK], 0);
    CanClose := False;
  end;
end;

procedure TSettingsForm.Store(var S: TReachSettings);
begin
  S.EdgeSwitch := FEdge.Checked;
  S.Unattended := FUnattended.Checked;
  S.AutoElevate := FElevate.Checked;
  S.HideWallpaper := FWallpaper.Checked;
  S.StartWithWindows := FAutoStart.Checked;
  S.ServiceMode := FServiceMode.Checked;
  S.RecordFolder := Trim(FRecordFolder.Text);
  if S.StartWithWindows then
    S.Unattended := True;  // starting unseen only makes sense unattended
  S.RelayHost := Trim(FHost.Text);
  S.RdpKeepDrawing := FRdpDraw.Checked;
  S.RelayPort := StrToIntDef(FPort.Text, DefaultRelayPortNumber);
  // A locked key comes back exactly as it was saved; after Change license an
  // empty box keeps it too, unless Use the free license was clicked
  if FKeyLocked then
    S.LicenseKey := FKeyValue
  else if FChanging and (Trim(FKey.Text) = '') and not FGoFree then
    S.LicenseKey := FKeyValue
  else
    S.LicenseKey := Trim(FKey.Text);
  S.ProfileName := Trim(FName.Text);
  S.Company := Trim(FCompany.Text);
  S.Email := Trim(FEmail.Text);
  S.Phone := Trim(FPhone.Text);
  S.PicturePath := FPicturePath;
end;

{ About }

/// The exe's version as "major.minor" (Version Info), '' when unknown.
function ExeMajorMinor: string;
var
  Size, Dummy, Len: DWORD;
  Buf: TBytes;
  Info: PVSFixedFileInfo;
begin
  Result := '';
  Size := GetFileVersionInfoSize(PChar(Application.ExeName), Dummy);
  if Size = 0 then
    Exit;
  SetLength(Buf, Size);
  if GetFileVersionInfo(PChar(Application.ExeName), 0, Size, @Buf[0]) and
     VerQueryValue(@Buf[0], '\', Pointer(Info), Len) and (Len > 0) and
     (Info.dwFileVersionMS <> 0) then
    Result := Format('%d.%d', [LongRec(Info.dwFileVersionMS).Hi,
      LongRec(Info.dwFileVersionMS).Lo]);
end;

procedure ShowAbout(const AName, ABuild: string; const ADetails: array of string);
var
  F: TForm;
  Head: TPanel;
  Img: TImage;
  L, V: TLabel;
  Link: TLinkLabel;
  B: TButton;
  Version, WinText: string;
  Rows: TArray<string>;
  I, Y, Gap: Integer;
begin
  Version := ExeMajorMinor;
  if Version <> '' then
    Version := 'Version ' + Version + ' (build ' + ABuild + ')'
  else
    Version := 'Build ' + ABuild;
  WinText := Format('%s, build %d', [TOSVersion.Name, TOSVersion.Build]);
  if TOSVersion.Architecture in [arIntelX64, arARM64] then
    WinText := WinText + ', 64-bit';
  SetLength(Rows, Length(ADetails));
  for I := 0 to High(ADetails) do
    Rows[I] := ADetails[I];
  Rows := Rows + ['Windows', WinText];

  // Plain text for Copy details (paste it in a mail to support)
  GAboutText := AName + ' - ' + Version + sLineBreak;
  I := 0;
  while I < High(Rows) do
  begin
    GAboutText := GAboutText + Rows[I] + ': ' + Rows[I + 1] + sLineBreak;
    Inc(I, 2);
  end;

  F := TForm.CreateNew(nil);
  try
    F.Caption := 'About ' + AName;
    F.BorderStyle := bsDialog;
    F.Position := poMainFormCenter;
    F.Font.Name := 'Segoe UI';
    F.Font.Height := -12;
    F.ClientWidth := 480;

    // Header in the main window's accent colour (Reach's blue, or a
    // customer's own colour): icon, name and version
    Head := TPanel.Create(F);
    Head.Parent := F;
    Head.Align := alTop;
    Head.Height := 80;
    Head.BevelOuter := bvNone;
    Head.ParentBackground := False;
    Head.Color := UiAccent;
    Img := TImage.Create(F);
    Img.Parent := Head;
    Img.SetBounds(20, 16, 48, 48);
    Img.Stretch := True;
    Img.Picture.Icon.Assign(Application.Icon);
    L := TLabel.Create(F);
    L.Parent := Head;
    L.SetBounds(84, 15, 380, 30);
    L.Font.Name := 'Segoe UI Semibold';
    L.Font.Height := -22;
    L.Font.Color := clWhite;
    L.Caption := AName;
    L := TLabel.Create(F);
    L.Parent := Head;
    L.SetBounds(84, 47, 380, 18);
    L.Font.Color := $00FEEBDB;  // light blue
    L.Caption := 'Remote assistance  ' + #$00B7 + '  ' + Version;

    // What it is, in one sentence
    L := TLabel.Create(F);
    L.Parent := F;
    L.AutoSize := False;
    L.WordWrap := True;
    L.SetBounds(20, Head.Height + 16, 440, 20);
    L.Caption := Format('%s lets a helper see and control another PC, only ' +
      'after the person at that PC allows it. Every session is encrypted end to ' +
      'end; the server only introduces the two PCs.', [AName]);
    L.AutoSize := True;

    // The facts a support call asks for
    Y := L.Top + L.Height + 16;
    Gap := 8;
    I := 0;
    while I < High(Rows) do
    begin
      L := TLabel.Create(F);
      L.Parent := F;
      L.SetBounds(20, Y, 110, 18);
      L.Font.Color := clGrayText;
      L.Caption := Rows[I];
      V := TLabel.Create(F);
      V.Parent := F;
      V.AutoSize := False;
      V.WordWrap := True;
      V.SetBounds(134, Y, 326, 18);
      V.Caption := Rows[I + 1];
      V.AutoSize := True;
      Inc(Y, V.Height + Gap);
      Inc(I, 2);
    end;

    // Where to read more, download it, and find the license prices
    Link := TLinkLabel.Create(F);
    Link.Parent := F;
    Link.Left := 20;
    Link.Top := Y + 8;
    Link.Caption := 'Reach Out by Jonker IT  ' + #$00B7 + '  <a href="' +
      ReachWebPage + '">arnoldit.nl/software</a>';
    Link.OnLinkClick := TAboutLink.LinkClick;

    B := TButton.Create(F);
    B.Parent := F;
    B.Caption := 'OK';
    B.Default := True;
    B.Cancel := True;
    B.ModalResult := mrOk;
    B.SetBounds(F.ClientWidth - 100, Link.Top + Link.Height + 20, 80, 27);
    F.ClientHeight := B.Top + B.Height + 16;

    B := TButton.Create(F);
    B.Parent := F;
    B.Caption := 'Copy details';
    B.OnClick := TAboutLink.CopyClick;
    B.SetBounds(20, F.ClientHeight - 43, 100, 27);
    if ChangesText <> '' then
    begin
      B := TButton.Create(F);
      B.Parent := F;
      B.Caption := 'What''s new';
      B.OnClick := TAboutLink.ChangesClick;
      B.SetBounds(128, F.ClientHeight - 43, 100, 27);
    end;

    ThemeForm(F);
    F.ShowModal;
  finally
    F.Free;
  end;
end;

end.
