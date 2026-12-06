unit ReachTools;

{ The extras of a session, on both PCs: chat, a shared clipboard (text), file
  transfer both ways, the list of the other PC's screens, a remote restart and
  a session report. Everything travels as reliable messages (TMsgChannel in
  ReachFrames); TReachSession feeds received messages in and calls Tick often.
  The chat and files window is built in code, so it has no .dfm. }

interface

uses
  Winapi.Windows, Winapi.Messages, Winapi.ShellAPI, System.SysUtils,
  System.Classes, System.Types, System.Generics.Collections, System.IOUtils,
  System.ZLib, System.IniFiles, System.Math, Vcl.Graphics, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs, Vcl.Clipbrd,
  ReachFrames, ReachNet, ReachConsent, ReachTheme, ReachCapture;

type
  TToolsFilesEvent = procedure(Sender: TObject; const AFiles: TArray<string>) of object;
  TToolsTextEvent = procedure(Sender: TObject; const AText: string) of object;

  /// The chat and files window.
  TToolsForm = class(TForm)
  private
    FLog: TMemo;
    FInput: TEdit;
    FProgress: TLabel;
    FShareClip: TCheckBox;
    FOnSendText: TToolsTextEvent;
    FOnSendFiles: TToolsFilesEvent;
    FInDialog: Boolean;  // the Send files dialog is open (see FreeSafely)
    FFreeAfterDialog: Boolean;
    procedure SendClick(Sender: TObject);
    procedure FilesClick(Sender: TObject);
    procedure FolderClick(Sender: TObject);
    procedure InputKeyPress(Sender: TObject; var Key: Char);
    procedure WMDropFiles(var Msg: TWMDropFiles); message WM_DROPFILES;
  protected
    procedure CreateWnd; override;
  public
    constructor CreateTools(const ACaption: string);
    /// Frees the window. While its Send files dialog is open it only drops its
    /// events and frees itself once that dialog closes: freeing it under the
    /// open dialog would crash the button click that opened it.
    procedure FreeSafely;
    procedure AddLine(const AText: string);
    procedure SetProgress(const AText: string);
    function ShareClipboard: Boolean;
    property OnSendText: TToolsTextEvent read FOnSendText write FOnSendText;
    property OnSendFiles: TToolsFilesEvent read FOnSendFiles write FOnSendFiles;
  end;

  TPickMonitorEvent = procedure(Sender: TObject; const AArea: TRect) of object;
  /// Sending files: AName is being sent, ADone of ATotal bytes, ALeft more files
  /// queued after it. ATotal = 0: nothing is being sent (hide the progress).
  TSendProgressEvent = procedure(Sender: TObject; const AName: string;
    ADone, ATotal: Int64; ALeft: Integer) of object;
  TThumbEvent = procedure(Sender: TObject; AIndex: Integer) of object;

  TRxFile = class
    Stream: TFileStream;
    Path: string;
    Size, Done: Int64;
  end;

  TSessionTools = class
  private
    FChannel: TMsgChannel;     // not owned
    FIsViewer: Boolean;
    FPartnerID: string;
    FPartnerName: string;
    FForm: TToolsForm;
    FParts: TDictionary<Byte, TBytes>;  // message parts being put back together
    // Clipboard
    FClipWnd: HWND;
    FClipListening: Boolean;
    FLastClip: string;         // text we put on the clipboard ourselves (no echo)
    // Sending files
    FSendQueue: TList<string>;
    FTx: TFileStream;
    FTxID: Cardinal;
    FTxName: string;
    FTxSize, FTxDone: Int64;
    FNextFileID: Cardinal;
    // Receiving files
    FRx: TObjectDictionary<Cardinal, TRxFile>;
    FLastProgress: UInt64;
    // Screens (viewer: the other PC's; host: ours)
    FMonitors: TArray<TRect>;
    FPrimary: Integer;
    FOnMonitors: TNotifyEvent;
    // Little pictures of the screens (host sends, viewer shows)
    FThumbsOn: Boolean;
    FLastThumbs: UInt64;
    FThumbs: TArray<TBitmap>;
    FOnThumb: TThumbEvent;
    // The helper's profile (name, picture), shown to the person being helped
    FHelperName: string;
    FHelperCompany: string;
    FHelperPic: TBitmap;
    FProfileDone: Boolean;
    FOnProfile: TNotifyEvent;
    // Send progress, for the helper's tool bar
    FOnSendProgress: TSendProgressEvent;
    FProgressShown: Boolean;
    FLastSendProgress: UInt64;
    FOnPickMonitor: TPickMonitorEvent;
    FRestartAsked: Boolean;
    FElevateAsked: Boolean;  // viewer: asked the other PC to restart as admin
    // Report
    FStart: TDateTime;
    FFilesSent, FFilesReceived, FChats: Integer;
    FRemoteInfo: string;
    procedure EnsureForm;
    procedure Note(const AText: string; AShow: Boolean = True);
    procedure FormSendText(Sender: TObject; const AText: string);
    procedure FormSendFiles(Sender: TObject; const AFiles: TArray<string>);
    procedure ClipWndProc(var Msg: TMessage);
    procedure ClipboardChanged;
    procedure Whole(const AMsg: TChannelMsg; out AText: string; out ADone: Boolean);
    procedure GotFileOffer(const AData: TBytes);
    procedure GotFileData(const AData: TBytes);
    procedure GotFileEnd(const AData: TBytes; ACancelled: Boolean);
    procedure GotMonitors(const AData: TBytes);
    procedure WholeBytes(const AMsg: TChannelMsg; out AData: TBytes; out ADone: Boolean);
    procedure SendThumbs;
    procedure GotThumb(const AData: TBytes);
    procedure ReportProgress;
    procedure GotProfilePic(const AData: TBytes);
    procedure DoRestart;
    procedure DoElevate;
    procedure PumpFiles;
    procedure WriteReport;
    function ReceiveFolder: string;
    function GetRestartAsked: Boolean;
  public
    constructor Create(AChannel: TMsgChannel; AIsViewer: Boolean;
      const APartnerID, APartnerName: string);
    destructor Destroy; override;
    /// Host: tells the helper about this PC (name, screens). Call once at start.
    procedure Announce;
    procedure HandleMessage(const AMsg: TChannelMsg);
    /// Call every few milliseconds: keeps file transfers flowing.
    procedure Tick;
    procedure ShowTools;
    procedure SendFiles(const AFiles: TArray<string>);
    /// Viewer: asks the other PC to show screen AIndex.
    procedure PickMonitor(AIndex: Integer);
    /// Viewer: asks the other PC to restart; Reach reconnects afterwards.
    procedure RequestRestart;
    /// Viewer: the other PC goes away and comes back by itself (the sign-in
    /// screen copy handed over to the person's Reach Out): reconnect after.
    procedure MarkRestartAsked;
    property Monitors: TArray<TRect> read FMonitors;
    property PrimaryMonitor: Integer read FPrimary;
    /// Viewer: the other PC sent its list of screens.
    property OnMonitors: TNotifyEvent read FOnMonitors write FOnMonitors;
    /// Host: the helper picked a screen (in physical desktop coordinates).
    property OnPickMonitor: TPickMonitorEvent read FOnPickMonitor write FOnPickMonitor;
    /// Viewer: the helper asked the other PC to restart (reconnect after).
    property RestartAsked: Boolean read GetRestartAsked;
    /// Viewer: asks the other PC to restart Reach as administrator (the person
    /// there answers the Windows prompt); Reach reconnects afterwards.
    procedure RequestElevate;
    /// Stops the file being sent and drops the ones still queued.
    procedure CancelSend;
    /// Viewer: the little picture of screen AIndex, or nil.
    function Thumb(AIndex: Integer): TBitmap;
    property OnThumb: TThumbEvent read FOnThumb write FOnThumb;
    property OnSendProgress: TSendProgressEvent read FOnSendProgress write FOnSendProgress;
    /// Helper: sends my profile (Settings > Profile) to the PC being helped.
    procedure SendProfile;
    /// Helped PC: the helper's name, company and picture (nil when none).
    property HelperName: string read FHelperName;
    property HelperCompany: string read FHelperCompany;
    property HelperPicture: TBitmap read FHelperPic;
    /// True once the helper's profile (and picture, if any) has arrived.
    property ProfileDone: Boolean read FProfileDone;
    property OnProfile: TNotifyEvent read FOnProfile write FOnProfile;
  end;

/// The session report file (one line per session), %APPDATA%\Reach\Sessions.csv.
function SessionReportFile: string;

implementation

uses
  ReachAgentLaunch;

function InitiateSystemShutdownEx(lpMachineName, lpMessage: PWideChar;
  dwTimeout: DWORD; bForceAppsClosed, bRebootAfterShutdown: BOOL;
  dwReason: DWORD): BOOL; stdcall;
  external 'advapi32.dll' name 'InitiateSystemShutdownExW';

const
  MaxClipText = 1024 * 1024;   // larger clipboard texts are not shared
  FileBacklog = 48;            // file messages queued before waiting for acks
  FileChunk = MsgPayload - 4;  // [id:4] + data
  ThumbWidth = 192;            // little screen pictures for the helper
  ThumbEveryMs = 1500;
  ShutdownReasonPlanned = $80000000;  // SHTDN_REASON_FLAG_PLANNED, major reason other

function SessionReportFile: string;
begin
  Result := IncludeTrailingPathDelimiter(GetEnvironmentVariable('APPDATA')) +
    'Reach\Sessions.csv';
end;

function SizeText(ABytes: Int64): string;
begin
  if ABytes >= 1024 * 1024 then
    Result := Format('%.1f MB', [ABytes / (1024 * 1024)])
  else if ABytes >= 1024 then
    Result := Format('%.0f KB', [ABytes / 1024])
  else
    Result := Format('%d bytes', [ABytes]);
end;

{ TToolsForm }

constructor TToolsForm.CreateTools(const ACaption: string);
var
  Bar, Bottom: TPanel;
  B: TButton;
begin
  inherited CreateNew(nil);
  Caption := ACaption;
  Width := 520;
  Height := 380;
  Position := poDefaultPosOnly;

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alTop;
  Bar.Height := 40;
  Bar.BevelOuter := bvNone;

  B := TButton.Create(Self);
  B.Parent := Bar;
  B.SetBounds(8, 8, 110, 25);
  B.Caption := 'Send files...';
  B.OnClick := FilesClick;

  B := TButton.Create(Self);
  B.Parent := Bar;
  B.SetBounds(124, 8, 140, 25);
  B.Caption := 'Open received files';
  B.OnClick := FolderClick;

  FShareClip := TCheckBox.Create(Self);
  FShareClip.Parent := Bar;
  FShareClip.SetBounds(276, 12, 120, 17);
  FShareClip.Caption := 'Share clipboard';
  FShareClip.Checked := True;

  FProgress := TLabel.Create(Self);
  FProgress.Parent := Bar;
  FProgress.SetBounds(400, 12, 110, 17);
  FProgress.Caption := '';

  Bottom := TPanel.Create(Self);
  Bottom.Parent := Self;
  Bottom.Align := alBottom;
  Bottom.Height := 36;
  Bottom.BevelOuter := bvNone;

  B := TButton.Create(Self);
  B.Parent := Bottom;
  B.Align := alRight;
  B.Width := 80;
  B.Caption := 'Send';
  B.OnClick := SendClick;

  FInput := TEdit.Create(Self);
  FInput.Parent := Bottom;
  FInput.Align := alClient;
  FInput.OnKeyPress := InputKeyPress;

  FLog := TMemo.Create(Self);
  FLog.Parent := Self;
  FLog.Align := alClient;
  FLog.ReadOnly := True;
  FLog.ScrollBars := ssVertical;
  FLog.WordWrap := True;
  ThemeForm(Self);
end;

procedure TToolsForm.CreateWnd;
begin
  inherited;
  DragAcceptFiles(Handle, True);  // drop files on the window to send them
end;

procedure TToolsForm.AddLine(const AText: string);
begin
  FLog.Lines.Add(FormatDateTime('hh:nn', Now) + '  ' + AText);
end;

procedure TToolsForm.SetProgress(const AText: string);
begin
  FProgress.Caption := AText;
end;

function TToolsForm.ShareClipboard: Boolean;
begin
  Result := FShareClip.Checked;
end;

procedure TToolsForm.SendClick(Sender: TObject);
var
  S: string;
begin
  S := Trim(FInput.Text);
  if S = '' then
    Exit;
  FInput.Text := '';
  if Assigned(FOnSendText) then
    FOnSendText(Self, S);
end;

procedure TToolsForm.InputKeyPress(Sender: TObject; var Key: Char);
begin
  if Key = #13 then
  begin
    Key := #0;
    SendClick(Sender);
  end;
end;

procedure TToolsForm.FreeSafely;
begin
  if not FInDialog then
  begin
    Free;
    Exit;
  end;
  // The session is gone: no more events into it
  FOnSendText := nil;
  FOnSendFiles := nil;
  FFreeAfterDialog := True;
end;

procedure TToolsForm.FilesClick(Sender: TObject);
var
  Dlg: TOpenDialog;
  I: Integer;
  Files: TArray<string>;
begin
  Dlg := TOpenDialog.Create(nil);
  FInDialog := True;
  try
    Dlg.Title := 'Send files to the other PC';
    Dlg.Options := Dlg.Options + [ofAllowMultiSelect, ofFileMustExist];
    if Dlg.Execute then
    begin
      SetLength(Files, Dlg.Files.Count);
      for I := 0 to Dlg.Files.Count - 1 do
        Files[I] := Dlg.Files[I];
    end;
  finally
    FInDialog := False;
    Dlg.Free;
  end;
  if FFreeAfterDialog then
  begin
    Release;  // the session ended while the dialog was open
    Exit;
  end;
  if (Length(Files) > 0) and Assigned(FOnSendFiles) then
    FOnSendFiles(Self, Files);
end;

procedure TToolsForm.FolderClick(Sender: TObject);
var
  Dir: string;
begin
  Dir := IncludeTrailingPathDelimiter(TPath.GetDownloadsPath) + 'Reach Out';
  ForceDirectories(Dir);
  ShellExecute(0, 'open', PChar(Dir), nil, nil, SW_SHOWNORMAL);
end;

procedure TToolsForm.WMDropFiles(var Msg: TWMDropFiles);
var
  N, I, Len: Integer;
  Files: TArray<string>;
  Name: string;
begin
  try
    N := DragQueryFile(Msg.Drop, $FFFFFFFF, nil, 0);
    for I := 0 to N - 1 do
    begin
      Len := DragQueryFile(Msg.Drop, I, nil, 0);
      SetLength(Name, Len);
      DragQueryFile(Msg.Drop, I, PChar(Name), Len + 1);
      if FileExists(Name) then
        Files := Files + [Name];
    end;
  finally
    DragFinish(Msg.Drop);
  end;
  Msg.Result := 0;
  if (Length(Files) > 0) and Assigned(FOnSendFiles) then
    FOnSendFiles(Self, Files);
end;

{ TSessionTools }

constructor TSessionTools.Create(AChannel: TMsgChannel; AIsViewer: Boolean;
  const APartnerID, APartnerName: string);
begin
  inherited Create;
  FChannel := AChannel;
  FIsViewer := AIsViewer;
  FPartnerID := APartnerID;
  FPartnerName := APartnerName;
  FParts := TDictionary<Byte, TBytes>.Create;
  FSendQueue := TList<string>.Create;
  FRx := TObjectDictionary<Cardinal, TRxFile>.Create([doOwnsValues]);
  FNextFileID := 1;
  FPrimary := 0;
  FStart := Now;
  // Clipboard: Windows tells this hidden window whenever the clipboard changes
  FClipWnd := AllocateHWnd(ClipWndProc);
  try
    FClipListening := AddClipboardFormatListener(FClipWnd);
  except
    FClipListening := False;  // very old Windows: no clipboard sharing
  end;
end;

destructor TSessionTools.Destroy;
var
  F: TRxFile;
  I: Integer;
begin
  WriteReport;
  if FClipListening then
    RemoveClipboardFormatListener(FClipWnd);
  DeallocateHWnd(FClipWnd);
  FTx.Free;
  // Unfinished incoming files are incomplete: remove them
  for F in FRx.Values do
  begin
    FreeAndNil(F.Stream);
    System.SysUtils.DeleteFile(F.Path);
  end;
  FRx.Free;
  for I := 0 to High(FThumbs) do
    FThumbs[I].Free;
  FHelperPic.Free;
  FSendQueue.Free;
  FParts.Free;
  if FForm <> nil then
    FForm.FreeSafely;  // not under its open Send files dialog
  inherited;
end;

procedure TSessionTools.EnsureForm;
var
  Who: string;
begin
  if FForm <> nil then
    Exit;
  if FPartnerName <> '' then
    Who := FPartnerName + ' (' + FormatReachID(FPartnerID) + ')'
  else
    Who := FormatReachID(FPartnerID);
  FForm := TToolsForm.CreateTools('Reach Out - chat and files with ' + Who);
  FForm.OnSendText := FormSendText;
  FForm.OnSendFiles := FormSendFiles;
end;

procedure TSessionTools.ShowTools;
begin
  EnsureForm;
  FForm.Show;
  FForm.BringToFront;
end;

procedure TSessionTools.Note(const AText: string; AShow: Boolean);
begin
  EnsureForm;
  FForm.AddLine(AText);
  if AShow and not FForm.Visible then
    FForm.Show;  // a new message or file: let the person see it
end;

procedure TSessionTools.FormSendText(Sender: TObject; const AText: string);
begin
  FChannel.PostText(mkChat, AText);
  Inc(FChats);
  FForm.AddLine('You: ' + AText);
end;

procedure TSessionTools.FormSendFiles(Sender: TObject; const AFiles: TArray<string>);
begin
  SendFiles(AFiles);
end;

procedure TSessionTools.SendFiles(const AFiles: TArray<string>);
var
  F: string;
begin
  for F in AFiles do
    if FileExists(F) then
    begin
      FSendQueue.Add(F);
      Note('Queued to send: ' + ExtractFileName(F), False);
    end;
end;

procedure TSessionTools.Announce;
var
  Buf: array[0..MAX_COMPUTERNAME_LENGTH] of Char;
  Size: DWORD;
  Computer, User, Info: string;
  Data: TBytes;
  I, N: Integer;
  R: TRect;
  V: Integer;
begin
  Size := Length(Buf);
  if GetComputerName(@Buf[0], Size) then
    Computer := Buf
  else
    Computer := '?';
  User := GetEnvironmentVariable('USERNAME');
  Info := Computer + '|' + User + '|' + TOSVersion.ToString;
  FChannel.PostText(mkInfo, Info);

  // This PC's screens, in physical desktop coordinates
  N := Screen.MonitorCount;
  if N > 16 then
    N := 16;
  SetLength(FMonitors, N);
  SetLength(Data, 1 + N * 17);
  Data[0] := N;
  for I := 0 to N - 1 do
  begin
    R := Screen.Monitors[I].BoundsRect;
    FMonitors[I] := R;
    V := R.Left;
    Move(V, Data[1 + I * 17], 4);
    V := R.Top;
    Move(V, Data[5 + I * 17], 4);
    V := R.Width;
    Move(V, Data[9 + I * 17], 4);
    V := R.Height;
    Move(V, Data[13 + I * 17], 4);
    Data[17 + I * 17] := Ord(Screen.Monitors[I].Primary);
    if Screen.Monitors[I].Primary then
      FPrimary := I;
  end;
  FChannel.Post(mkMonitors, Data);
end;

procedure TSessionTools.Whole(const AMsg: TChannelMsg; out AText: string;
  out ADone: Boolean);
var
  Buf: TBytes;
begin
  WholeBytes(AMsg, Buf, ADone);
  if ADone then
    AText := TEncoding.UTF8.GetString(Buf);
end;

procedure TSessionTools.WholeBytes(const AMsg: TChannelMsg; out AData: TBytes;
  out ADone: Boolean);
var
  Buf: TBytes;
begin
  // Long messages come in parts: collect them until the last one
  if not FParts.TryGetValue(AMsg.Kind, Buf) then
    Buf := nil;
  if Length(Buf) + Length(AMsg.Data) <= MaxClipText + MsgPayload then
    Buf := Buf + AMsg.Data;
  ADone := not AMsg.More;
  if ADone then
  begin
    FParts.Remove(AMsg.Kind);
    AData := Buf;
  end
  else
  begin
    FParts.AddOrSetValue(AMsg.Kind, Buf);
    AData := nil;
  end;
end;

procedure TSessionTools.HandleMessage(const AMsg: TChannelMsg);
var
  Bytes: TBytes;
  Text: string;
  Done: Boolean;
  Parts: TArray<string>;
begin
  case AMsg.Kind of
    mkChat:
      begin
        Whole(AMsg, Text, Done);
        if Done then
        begin
          Inc(FChats);
          if FIsViewer then
            Note('Other PC: ' + Text)
          else if FPartnerName <> '' then
            Note(FPartnerName + ': ' + Text)
          else
            Note('Helper: ' + Text);
        end;
      end;
    mkClipboard:
      begin
        Whole(AMsg, Text, Done);
        if Done and ((FForm = nil) or FForm.ShareClipboard) then
          try
            FLastClip := Text;
            Clipboard.AsText := Text;
          except
            // the clipboard is busy in another program: skip this one
          end;
      end;
    mkFileOffer:
      GotFileOffer(AMsg.Data);
    mkFileData:
      GotFileData(AMsg.Data);
    mkFileEnd:
      GotFileEnd(AMsg.Data, False);
    mkFileCancel:
      GotFileEnd(AMsg.Data, True);
    mkMonitors:
      GotMonitors(AMsg.Data);
    mkPickMonitor:
      if not FIsViewer and (Length(AMsg.Data) >= 1) and
         (AMsg.Data[0] < Length(FMonitors)) and Assigned(FOnPickMonitor) then
        FOnPickMonitor(Self, FMonitors[AMsg.Data[0]]);
    mkRestart:
      if not FIsViewer then
        DoRestart;
    mkElevate:
      if not FIsViewer then
        DoElevate;
    mkElevateNo:
      if FIsViewer then
      begin
        FElevateAsked := False;  // nothing restarts: no reconnect needed
        if (Length(AMsg.Data) >= 1) and (AMsg.Data[0] = 1) then
          Note('Admin support is already available on the other PC.')
        else
          Note('Admin rights were not given on the other PC (the Windows ' +
            'prompt was declined).');
      end;
    mkProfile:
      if not FIsViewer then
      begin
        Whole(AMsg, Text, Done);
        if Done then
        begin
          // name|company|email|phone|has picture
          Parts := Text.Split(['|']);
          if (Length(Parts) >= 1) and (Trim(Parts[0]) <> '') then
          begin
            FHelperName := Trim(Parts[0]);
            FPartnerName := FHelperName;  // chat lines show the helper's name
          end;
          if Length(Parts) >= 2 then
            FHelperCompany := Trim(Parts[1]);
          // Without a picture the profile is complete now
          if (Length(Parts) < 5) or (Parts[4] <> '1') then
          begin
            FProfileDone := True;
            if Assigned(FOnProfile) then
              FOnProfile(Self);
          end;
        end;
      end;
    mkProfilePic:
      if not FIsViewer then
      begin
        WholeBytes(AMsg, Bytes, Done);
        if Done then
          GotProfilePic(Bytes);
      end;
    mkThumbsOn:
      if not FIsViewer and (Length(AMsg.Data) >= 1) then
      begin
        FThumbsOn := AMsg.Data[0] <> 0;
        FLastThumbs := 0;  // send a first set right away
      end;
    mkThumb:
      if FIsViewer then
      begin
        WholeBytes(AMsg, Bytes, Done);
        if Done then
          GotThumb(Bytes);
      end;
    mkInfo:
      begin
        Whole(AMsg, Text, Done);
        if Done then
        begin
          Parts := Text.Split(['|']);
          FRemoteInfo := Text;
          if Length(Parts) >= 3 then
            Note(Format('Connected to %s (user %s), %s', [Parts[0], Parts[1], Parts[2]]),
              False);
        end;
      end;
  end;
end;

{ Clipboard }

procedure TSessionTools.ClipWndProc(var Msg: TMessage);
begin
  if Msg.Msg = WM_CLIPBOARDUPDATE then
  begin
    ClipboardChanged;
    Msg.Result := 0;
  end
  else
    Msg.Result := DefWindowProc(FClipWnd, Msg.Msg, Msg.WParam, Msg.LParam);
end;

procedure TSessionTools.ClipboardChanged;
var
  Text: string;
begin
  if (FForm <> nil) and not FForm.ShareClipboard then
    Exit;
  try
    if not Clipboard.HasFormat(CF_UNICODETEXT) then
      Exit;
    Text := Clipboard.AsText;
  except
    Exit;  // busy; the next change will be shared
  end;
  if (Text = '') or (Text = FLastClip) or (Length(Text) > MaxClipText) then
    Exit;  // nothing, or what the other PC just sent us (no ping-pong)
  FLastClip := Text;
  FChannel.PostText(mkClipboard, Text);
end;

{ Files }

function TSessionTools.ReceiveFolder: string;
begin
  Result := IncludeTrailingPathDelimiter(TPath.GetDownloadsPath) + 'Reach Out';
  ForceDirectories(Result);
end;

procedure TSessionTools.PumpFiles;
var
  Data: TBytes;
  Name: TBytes;
  N: Integer;
begin
  if FTx = nil then
  begin
    if FSendQueue.Count = 0 then
      Exit;
    FTxName := FSendQueue[0];
    FSendQueue.Delete(0);
    try
      FTx := TFileStream.Create(FTxName, fmOpenRead or fmShareDenyWrite);
    except
      on E: Exception do
      begin
        Note('Could not open ' + ExtractFileName(FTxName) + ': ' + E.Message);
        Exit;
      end;
    end;
    FTxID := FNextFileID;
    Inc(FNextFileID);
    FTxSize := FTx.Size;
    FTxDone := 0;
    Name := TEncoding.UTF8.GetBytes(ExtractFileName(FTxName));
    SetLength(Data, 12 + Length(Name));
    Move(FTxID, Data[0], 4);
    Move(FTxSize, Data[4], 8);
    if Length(Name) > 0 then
      Move(Name[0], Data[12], Length(Name));
    FChannel.Post(mkFileOffer, Data);
    Note(Format('Sending %s (%s)...', [ExtractFileName(FTxName), SizeText(FTxSize)]),
      False);
  end;
  // Keep a modest number of pieces in flight; the channel paces the rest
  while (FTx <> nil) and (FChannel.Backlog < FileBacklog) do
  begin
    SetLength(Data, 4 + FileChunk);
    Move(FTxID, Data[0], 4);
    N := FTx.Read(Data[4], FileChunk);
    if N > 0 then
    begin
      SetLength(Data, 4 + N);
      FChannel.Post(mkFileData, Data);
      Inc(FTxDone, N);
    end;
    if (N < FileChunk) or (FTxDone >= FTxSize) then
    begin
      SetLength(Data, 4);
      Move(FTxID, Data[0], 4);
      FChannel.Post(mkFileEnd, Data);
      FreeAndNil(FTx);
      Inc(FFilesSent);
      Note('Sent ' + ExtractFileName(FTxName), False);
      if FForm <> nil then
        FForm.SetProgress('');
    end;
  end;
end;

procedure TSessionTools.GotFileOffer(const AData: TBytes);
var
  ID: Cardinal;
  Size: Int64;
  Name, Path, Base, Ext: string;
  N: Integer;
  F: TRxFile;
begin
  if Length(AData) < 12 then
    Exit;
  Move(AData[0], ID, 4);
  Move(AData[4], Size, 8);
  Name := TEncoding.UTF8.GetString(AData, 12, Length(AData) - 12);
  // Only a plain file name: never a path the sender chose
  Name := ExtractFileName(StringReplace(Name, '/', '\', [rfReplaceAll]));
  if (Name = '') or (Name = '.') or (Name = '..') then
    Name := 'file';
  Path := TPath.Combine(ReceiveFolder, Name);
  Base := TPath.GetFileNameWithoutExtension(Name);
  Ext := ExtractFileExt(Name);
  N := 2;
  while FileExists(Path) do
  begin
    Path := TPath.Combine(ReceiveFolder, Format('%s (%d)%s', [Base, N, Ext]));
    Inc(N);
  end;
  F := TRxFile.Create;
  F.Path := Path;
  F.Size := Size;
  try
    F.Stream := TFileStream.Create(Path, fmCreate);
  except
    on E: Exception do
    begin
      F.Free;
      Note('Could not save ' + Name + ': ' + E.Message);
      Exit;
    end;
  end;
  FRx.AddOrSetValue(ID, F);
  Note(Format('Receiving %s (%s)...', [Name, SizeText(Size)]));
end;

procedure TSessionTools.GotFileData(const AData: TBytes);
var
  ID: Cardinal;
  F: TRxFile;
begin
  if Length(AData) < 4 then
    Exit;
  Move(AData[0], ID, 4);
  if not FRx.TryGetValue(ID, F) or (F.Stream = nil) then
    Exit;
  if Length(AData) > 4 then
    try
      F.Stream.WriteBuffer(AData[4], Length(AData) - 4);
    except
      on E: Exception do
      begin
        // Disk full or the like: give up on this file. Raising here would hit
        // every following piece too, inside the network receive loop.
        FreeAndNil(F.Stream);
        System.SysUtils.DeleteFile(F.Path);
        Note('Could not save ' + ExtractFileName(F.Path) + ': ' + E.Message);
        FRx.Remove(ID);  // frees F; its later pieces and end are ignored
        Exit;
      end;
    end;
  Inc(F.Done, Length(AData) - 4);
  if (FForm <> nil) and (TThread.GetTickCount64 - FLastProgress > 250) then
  begin
    FLastProgress := TThread.GetTickCount64;
    if F.Size > 0 then
      FForm.SetProgress(Format('Receiving %d%%', [F.Done * 100 div F.Size]));
  end;
end;

procedure TSessionTools.GotFileEnd(const AData: TBytes; ACancelled: Boolean);
var
  ID: Cardinal;
  F: TRxFile;
  Name: string;
begin
  if Length(AData) < 4 then
    Exit;
  Move(AData[0], ID, 4);
  if not FRx.TryGetValue(ID, F) then
    Exit;
  FreeAndNil(F.Stream);
  Name := ExtractFileName(F.Path);
  if ACancelled then
  begin
    System.SysUtils.DeleteFile(F.Path);
    Note('Cancelled: ' + Name);
  end
  else
  begin
    Inc(FFilesReceived);
    Note('Received ' + Name + ' (in Downloads\Reach Out)');
  end;
  FRx.Remove(ID);  // frees F
  if FForm <> nil then
    FForm.SetProgress('');
end;

procedure TSessionTools.Tick;
begin
  PumpFiles;
  ReportProgress;
  // Host: fresh little pictures of the screens every 1.5 s while the helper
  // shows them (and not while a file transfer fills the link)
  if not FIsViewer and FThumbsOn and (Length(FMonitors) > 1) and
     (TThread.GetTickCount64 - FLastThumbs >= ThumbEveryMs) and
     (FChannel.Backlog < 8) then
  begin
    FLastThumbs := TThread.GetTickCount64;
    try
      SendThumbs;
    except
      // a failed little picture is simply skipped
    end;
  end;
  if (FTx <> nil) and (FForm <> nil) and (FTxSize > 0) and
     (TThread.GetTickCount64 - FLastProgress > 250) then
  begin
    FLastProgress := TThread.GetTickCount64;
    FForm.SetProgress(Format('Sending %d%%', [FTxDone * 100 div FTxSize]));
  end;
end;

procedure TSessionTools.SendProfile;
var
  Ini: TIniFile;
  Name, Company, Email, Phone, PicPath: string;
  Pic: TPicture;
  Bmp: TBitmap;
  W, H, Row: Integer;
  Raw, Zipped, Data: TBytes;
  Sz: Word;
  HasPic: Boolean;

  function Clean(const S: string): string;
  begin
    Result := StringReplace(S, '|', '/', [rfReplaceAll]);
  end;

begin
  // Settings > Profile, saved in %APPDATA%\Reach\Reach.ini
  Ini := TIniFile.Create(IncludeTrailingPathDelimiter(
    GetEnvironmentVariable('APPDATA')) + 'Reach\Reach.ini');
  try
    Name := Ini.ReadString('Profile', 'Name', GetEnvironmentVariable('USERNAME'));
    Company := Ini.ReadString('Profile', 'Company', '');
    Email := Ini.ReadString('Profile', 'Email', '');
    Phone := Ini.ReadString('Profile', 'Phone', '');
    PicPath := Ini.ReadString('Profile', 'Picture', '');
  finally
    Ini.Free;
  end;
  // The picture, scaled to at most 96 x 96, as plain BGR rows
  Raw := nil;
  W := 0;
  H := 0;
  if (PicPath <> '') and FileExists(PicPath) then
  begin
    Pic := TPicture.Create;
    Bmp := TBitmap.Create;
    try
      try
        Pic.LoadFromFile(PicPath);
        if (Pic.Width > 0) and (Pic.Height > 0) then
        begin
          if Pic.Width >= Pic.Height then
          begin
            W := 96;
            H := Max(1, Round(96 * Pic.Height / Pic.Width));
          end
          else
          begin
            H := 96;
            W := Max(1, Round(96 * Pic.Width / Pic.Height));
          end;
          Bmp.PixelFormat := pf24bit;
          Bmp.SetSize(W, H);
          SetStretchBltMode(Bmp.Canvas.Handle, HALFTONE);
          SetBrushOrgEx(Bmp.Canvas.Handle, 0, 0, nil);
          Bmp.Canvas.StretchDraw(Rect(0, 0, W, H), Pic.Graphic);
          SetLength(Raw, W * H * 3);
          for Row := 0 to H - 1 do
            Move(Bmp.ScanLine[Row]^, Raw[Row * W * 3], W * 3);
        end;
      except
        Raw := nil;  // not a picture we can read: send the name only
      end;
    finally
      Bmp.Free;
      Pic.Free;
    end;
  end;
  HasPic := Length(Raw) > 0;
  FChannel.PostText(mkProfile, Clean(Name) + '|' + Clean(Company) + '|' +
    Clean(Email) + '|' + Clean(Phone) + '|' + IntToStr(Ord(HasPic)));
  if HasPic then
  begin
    ZCompress(Raw, Zipped);
    SetLength(Data, 4 + Length(Zipped));
    Sz := W;
    Move(Sz, Data[0], 2);
    Sz := H;
    Move(Sz, Data[2], 2);
    Move(Zipped[0], Data[4], Length(Zipped));
    FChannel.PostBytes(mkProfilePic, Data);
  end;
end;

procedure TSessionTools.GotProfilePic(const AData: TBytes);
var
  W, H, Row: Integer;
  Sz: Word;
  Raw: TBytes;
begin
  if Length(AData) > 4 then
  begin
    Move(AData[0], Sz, 2);
    W := Sz;
    Move(AData[2], Sz, 2);
    H := Sz;
    if (W > 0) and (H > 0) and (W <= 256) and (H <= 256) then
      try
        ZDecompress(Copy(AData, 4, Length(AData) - 4), Raw);
        if Length(Raw) = W * H * 3 then
        begin
          if FHelperPic = nil then
            FHelperPic := TBitmap.Create;
          FHelperPic.PixelFormat := pf24bit;
          FHelperPic.SetSize(W, H);
          for Row := 0 to H - 1 do
            Move(Raw[Row * W * 3], FHelperPic.ScanLine[Row]^, W * 3);
        end;
      except
        FreeAndNil(FHelperPic);  // damaged: show the name only
      end;
  end;
  FProfileDone := True;
  if Assigned(FOnProfile) then
    FOnProfile(Self);
end;

procedure TSessionTools.ReportProgress;
begin
  if not Assigned(FOnSendProgress) then
    Exit;
  if FTx <> nil then
  begin
    if TThread.GetTickCount64 - FLastSendProgress < 150 then
      Exit;
    FLastSendProgress := TThread.GetTickCount64;
    FProgressShown := True;
    FOnSendProgress(Self, ExtractFileName(FTxName), FTxDone, FTxSize,
      FSendQueue.Count);
  end
  else if FProgressShown and (FSendQueue.Count = 0) then
  begin
    FProgressShown := False;
    FOnSendProgress(Self, '', 0, 0, 0);  // done: hide the progress
  end;
end;

procedure TSessionTools.CancelSend;
var
  Data: TBytes;
begin
  FSendQueue.Clear;
  if FTx = nil then
    Exit;
  // The other PC deletes the part it already has
  SetLength(Data, 4);
  Move(FTxID, Data[0], 4);
  FChannel.Post(mkFileCancel, Data);
  FreeAndNil(FTx);
  Note('Cancelled sending ' + ExtractFileName(FTxName), False);
  if FForm <> nil then
    FForm.SetProgress('');
end;

function TSessionTools.Thumb(AIndex: Integer): TBitmap;
begin
  if (AIndex >= 0) and (AIndex < Length(FThumbs)) then
    Result := FThumbs[AIndex]
  else
    Result := nil;
end;

procedure TSessionTools.SendThumbs;
var
  I, W, H, Row: Integer;
  R: TRect;
  Bmp: TBitmap;
  DC: HDC;
  Raw, Zipped, Data: TBytes;
  Src: PByte;
  Hdr: array[0..4] of Byte;
  Sz: Word;
begin
  for I := 0 to High(FMonitors) do
  begin
    R := FMonitors[I];
    if (R.Width <= 0) or (R.Height <= 0) then
      Continue;
    W := ThumbWidth;
    H := Round(W * R.Height / R.Width);
    if H < 8 then
      H := 8;
    Bmp := TBitmap.Create;
    try
      Bmp.PixelFormat := pf24bit;
      Bmp.SetSize(W, H);
      DC := GetDC(0);
      try
        SetStretchBltMode(Bmp.Canvas.Handle, HALFTONE);
        SetBrushOrgEx(Bmp.Canvas.Handle, 0, 0, nil);
        StretchBlt(Bmp.Canvas.Handle, 0, 0, W, H, DC, R.Left, R.Top, R.Width,
          R.Height, SRCCOPY);
      finally
        ReleaseDC(0, DC);
      end;
      SetLength(Raw, W * H * 3);
      for Row := 0 to H - 1 do
      begin
        Src := Bmp.ScanLine[Row];
        Move(Src^, Raw[Row * W * 3], W * 3);
      end;
    finally
      Bmp.Free;
    end;
    ZCompress(Raw, Zipped);
    Hdr[0] := I;
    Sz := W;
    Move(Sz, Hdr[1], 2);
    Sz := H;
    Move(Sz, Hdr[3], 2);
    SetLength(Data, 5 + Length(Zipped));
    Move(Hdr[0], Data[0], 5);
    Move(Zipped[0], Data[5], Length(Zipped));
    FChannel.PostBytes(mkThumb, Data);
  end;
end;

procedure TSessionTools.GotThumb(const AData: TBytes);
var
  I, W, H, Row: Integer;
  Sz: Word;
  Raw: TBytes;
begin
  if Length(AData) < 6 then
    Exit;
  I := AData[0];
  Move(AData[1], Sz, 2);
  W := Sz;
  Move(AData[3], Sz, 2);
  H := Sz;
  if (W = 0) or (H = 0) or (W > 1024) or (H > 1024) then
    Exit;
  try
    ZDecompress(Copy(AData, 5, Length(AData) - 5), Raw);
  except
    Exit;
  end;
  if Length(Raw) <> W * H * 3 then
    Exit;
  if I >= Length(FThumbs) then
    SetLength(FThumbs, I + 1);
  if FThumbs[I] = nil then
  begin
    FThumbs[I] := TBitmap.Create;
    FThumbs[I].PixelFormat := pf24bit;
  end;
  FThumbs[I].SetSize(W, H);
  for Row := 0 to H - 1 do
    Move(Raw[Row * W * 3], FThumbs[I].ScanLine[Row]^, W * 3);
  FThumbs[I].Modified := True;
  if Assigned(FOnThumb) then
    FOnThumb(Self, I);
end;

{ Screens and restart }

procedure TSessionTools.GotMonitors(const AData: TBytes);
var
  N, I, L, T, W, H: Integer;
begin
  if not FIsViewer or (Length(AData) < 1) then
    Exit;
  N := AData[0];
  if Length(AData) < 1 + N * 17 then
    Exit;
  SetLength(FMonitors, N);
  for I := 0 to N - 1 do
  begin
    Move(AData[1 + I * 17], L, 4);
    Move(AData[5 + I * 17], T, 4);
    Move(AData[9 + I * 17], W, 4);
    Move(AData[13 + I * 17], H, 4);
    FMonitors[I] := Bounds(L, T, W, H);
    if AData[17 + I * 17] <> 0 then
      FPrimary := I;
  end;
  if Assigned(FOnMonitors) then
    FOnMonitors(Self);
end;

procedure TSessionTools.PickMonitor(AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < 256) then
    FChannel.Post(mkPickMonitor, TBytes.Create(Byte(AIndex)));
end;

function TSessionTools.GetRestartAsked: Boolean;
begin
  Result := FRestartAsked or FElevateAsked;
end;

procedure TSessionTools.RequestElevate;
begin
  FElevateAsked := True;
  FChannel.Post(mkElevate, nil);
end;

procedure TSessionTools.DoElevate;
begin
  // The Local System broker already provides admin-window support after consent.
  // Do not restart Reach or show UAC when that broker is available.
  if IsProcessElevated or PrivilegedDesktopAgentAvailable then
  begin
    FChannel.Post(mkElevateNo, TBytes.Create(1));
    Exit;
  end;
  // Without the service, the person here must approve elevation in Windows.
  Note('Your helper asks for administrator rights, so they can also work in ' +
    'admin windows. Click Yes in the Windows prompt to allow it.');
  if ShellExecute(0, 'runas', PChar(ParamStr(0)), nil, nil, SW_SHOWNORMAL) > 32 then
    TThread.ForceQueue(nil,
      procedure
      begin
        Application.MainForm.Close;  // the elevated Reach takes over
      end)
  else
  begin
    Note('Admin rights not given.');
    FChannel.Post(mkElevateNo, TBytes.Create(0));
  end;
end;

procedure TSessionTools.MarkRestartAsked;
begin
  FRestartAsked := True;
end;

procedure TSessionTools.RequestRestart;
begin
  FRestartAsked := True;
  FChannel.Post(mkRestart, nil);
end;

function EnableShutdownPrivilege: Boolean;
var
  Token: THandle;
  Tp: TTokenPrivileges;
  Dummy: DWORD;
begin
  Result := False;
  if not OpenProcessToken(GetCurrentProcess, TOKEN_ADJUST_PRIVILEGES or TOKEN_QUERY,
    Token) then
    Exit;
  try
    if not LookupPrivilegeValue(nil, 'SeShutdownPrivilege', Tp.Privileges[0].Luid) then
      Exit;
    Tp.PrivilegeCount := 1;
    Tp.Privileges[0].Attributes := SE_PRIVILEGE_ENABLED;
    Dummy := 0;
    Result := AdjustTokenPrivileges(Token, False, Tp, 0, nil, Dummy);
  finally
    CloseHandle(Token);
  end;
end;

procedure TSessionTools.DoRestart;
var
  Key: HKEY;
  Cmd: string;
begin
  Note('Your helper is restarting this PC. Reach Out starts again after you sign in.');
  // Start Reach once at the next sign-in, so the helper can connect again
  Cmd := '"' + Application.ExeName + '"';
  if RegCreateKeyEx(HKEY_CURRENT_USER,
    'Software\Microsoft\Windows\CurrentVersion\RunOnce', 0, nil, 0, KEY_SET_VALUE,
    nil, Key, nil) = ERROR_SUCCESS then
    try
      RegSetValueEx(Key, 'ReachOut', 0, REG_SZ, PChar(Cmd),
        (Length(Cmd) + 1) * SizeOf(Char));
    finally
      RegCloseKey(Key);
    end;
  EnableShutdownPrivilege;
  // As SYSTEM at the sign-in screen (ReachLogon) ExitWindowsEx only ends this
  // process's own logon session; restart the PC the way services do
  if IsLocalSystemProcess then
    InitiateSystemShutdownEx(nil, nil, 0, True, True, ShutdownReasonPlanned)
  else
    ExitWindowsEx(EWX_REBOOT or EWX_FORCEIFHUNG,
      ShutdownReasonPlanned);
end;

{ Report }

procedure TSessionTools.WriteReport;
var
  F: TextFile;
  Path, Role, Name: string;
  IsNew: Boolean;
begin
  // One line per session, for an overview or billing. Semicolons, so it opens
  // in Excel with Dutch/European settings as columns.
  try
    Path := SessionReportFile;
    ForceDirectories(ExtractFilePath(Path));
    IsNew := not FileExists(Path);
    AssignFile(F, Path);
    if IsNew then
      Rewrite(F)
    else
      Append(F);
    try
      if IsNew then
        WriteLn(F, 'Start;End;Minutes;Role;Partner ID;Partner;Remote PC;' +
          'Files sent;Files received;Chat messages');
      if FIsViewer then
        Role := 'Helper'
      else
        Role := 'Helped';
      Name := StringReplace(FPartnerName, ';', ',', [rfReplaceAll]);
      WriteLn(F, Format('%s;%s;%d;%s;%s;%s;%s;%d;%d;%d', [
        FormatDateTime('yyyy-mm-dd hh:nn', FStart),
        FormatDateTime('yyyy-mm-dd hh:nn', Now),
        Round((Now - FStart) * 24 * 60), Role, FPartnerID, Name,
        StringReplace(FRemoteInfo, ';', ',', [rfReplaceAll]),
        FFilesSent, FFilesReceived, FChats]));
    finally
      CloseFile(F);
    end;
  except
    // the report must never get in the way of ending a session
  end;
end;

end.
