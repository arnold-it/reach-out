unit ReachSession;

{ One screen sharing session on top of a connected TReachClient.
  On the PC being helped (host) it asks View only / Allow control / Deny,
  then captures the screen about 10 times a second, replays the helper's
  input only when control was allowed, and shows an always-on-top bar with
  Pause and Stop.
  On the helper's PC (viewer) it opens the viewer window.
  Create it when the client connects and free it when the client
  disconnects. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.SyncObjs,
  System.UITypes, System.Generics.Collections, Winapi.MMSystem, Vcl.Graphics, Vcl.ExtCtrls, Vcl.Dialogs, Vcl.Forms, IdGlobal,
  ReachNet, ReachFrames, ReachCapture, ReachViewer, ReachConsent, ReachTools, ReachMF, ReachAudio;

type
  /// Lets queued work see whether its session was freed in the meantime.
  ISessionGuard = interface
    ['{6B0C2E1D-7E4A-4C49-9A51-3C1F0E9D2A47}']
    function IsAlive: Boolean;
    procedure Kill;
  end;

  /// Helper: one whole IT check answer from the helped PC (ReachProbe format).
  TProbeResultEvent = procedure(Sender: TObject; const AText: string) of object;
  /// Helper: output of a script on the helped PC (ReachScripts). AKind is
  /// start, out, reconnect, done (AText = exit code) or err.
  TScriptOutputEvent = procedure(Sender: TObject; const AId, AKind,
    AText: string) of object;

  TReachSession = class
  private
    FClient: TReachClient;
    FIsViewer: Boolean;
    FGuard: ISessionGuard;
    // Host
    FCapturer: TScreenCapturer;
    FFrameTx: TFrameWindowSender;  // one frame in flight, or several (capPipeline)
    FInputRx: TInputReceiver;
    FUnattended: Boolean;    // owner allowed sessions without the consent prompt
    FAllowed: Boolean;
    FMode: Byte;             // modeViewOnly or modeControl, as the person chose
    FWantFull: Boolean;
    FCaptureTimer: TTimer;
    FSendTimer: TTimer;
    FTxLock: TCriticalSection;  // guards FFrameTx (harmless now all runs on the main thread)
    FModeTicks: Integer;
    FStopBar: TStopBar;
    FWasSecure: Boolean;     // last known "secure desktop up" state, for the viewer
    FFrameStarted: UInt64;   // tick when the frame in flight began
    FOldWallpaper: string;   // wallpaper to put back when the session ends
    FWallpaperCleared: Boolean;
    FFramesSent: Int64;      // frames the host has started sending (diagnostics)
    FInputsRx: Int64;        // input packets the host has received (diagnostics)
    FHeldDown: TInputEvent;  // a press on Reach's own window, held for its release
    FHasHeldDown: Boolean;
    FLastCapture: Cardinal;  // timeGetTime of the last capture, for the fps cap
    FFineTimers: Boolean;    // timeBeginPeriod(1) is active for this session
    // 60 or 30 frames a second, chosen by what the link and this PC manage
    // (CheckFrameRate): 60 first, 30 when frames pile up or encoding is slow
    F60: Boolean;
    FRateWhy: string;        // CheckFrameRate's last look, for the heartbeat line
    FFrameGapMs: Cardinal;   // at least this long between two captures
    F60Since: UInt64;        // when 60 last started
    FRetry60At: UInt64;      // at 30: not back to 60 before this tick
    FRetryDelayMs: Cardinal; // how long to stay at 30 after the next drop
    FBad60, FGood30: Integer;  // checks in a row that call for a change
    FStatStart: UInt64;      // this measurement began
    FStatAcked: Integer;     // frames the viewer confirmed
    FStatWanted: Integer;    // capture ticks that were due
    FStatBlocked: Integer;   // ... of which found no room (frames in flight)
    FStatCaptures: Integer;  // captures that gave a frame
    FStatEncodeMs: Cardinal; // their capture + encode time together
    FStatGrabMs: Cardinal;   // of that, taking the picture off the screen
    // Both sides: chat, clipboard, files, screens, restart (ReachTools)
    FChannel: TMsgChannel;
    FTools: TSessionTools;
    FChanTimer: TTimer;
    // H.264 video instead of picture tiles, when both PCs can (ReachMF)
    FVideoWanted: Boolean;   // host: the helper's PC can show H.264
    FVideoFailed: Boolean;   // host: no encoder here; stay with tiles
    FOnSecureDesktop: Boolean;  // host: UAC / sign-in screen up; tiles meanwhile
    FEncoder: TH264Encoder;
    FEncW, FEncH: Integer;
    FDecoder: TH264Decoder;  // viewer
    FDecW, FDecH: Integer;
    // Sound from the helped PC (ReachAudio)
    FAudioOn: Boolean;       // host: the helper wants the sound (not muted)
    FAudioFailed: Boolean;   // host: nothing to record here
    FAudioCap: TLoopbackCapture;
    FAudioSeq: Cardinal;
    FPlayer: TAudioPlayer;   // viewer
    FPlayerFailed: Boolean;
    FMuted: Boolean;
    FLastEdgeSwitch: UInt64; // viewer: when the mouse last moved us to another screen
    // Helped PC: wait a moment for the helper's profile before asking the person
    FConsentTimer: TTimer;
    FConsentStarted: Boolean;
    FEarly: TList<TChannelMsg>;  // messages that came before the person allowed
    FOnHelperInfo: TNotifyEvent;
    FOnAllowed: TNotifyEvent;
    FKeepWallpaper: Boolean; // helped PC: the helper wants to see the background
    // Viewer
    FViewer: TViewerForm;
    FViewerCaption: string;
    FViewerMode: Integer;    // last PKT_MODE from the host, -1 before any
    FViewerAdmin: Integer;   // its admin byte: 1 admin windows ready, 0 not, -1 unknown
    FInfoMode: string;       // last mode text on the session bar (ViewerInfo)
    FFrameRx: TFrameReceiver;        // PKT_FRAME_CHUNK: an older helped PC
    FFrameRx2: TFrameWindowReceiver; // PKT_FRAME_CHUNK2: several frames at once
    FInputTx: TInputSender;
    FGotFrame: Boolean;
    FViewerTimer: TTimer;
    FViewerTicks: Integer;
    FNackTimer: TTimer;      // quick check for a stalled frame (NackTimer)
    FLastFrameTick: UInt64;  // when the viewer last got a complete picture
    // Sign-in screen support (ReachLogon)
    FTicket: string;         // host: the restart ticket the helper showed (hex)
    FRestartMsg: TChannelMsg; // host: the restart, held until the ticket is out
    FRestartTimer: TTimer;
    FLeaveTimer: TTimer;     // helper: the other PC restarts, leave in a moment
    FHandedOver: Boolean;    // helper: someone signed in there (mkLogonHandover)
    FRestartAt: UInt64;
    FRestartTicketDone: Boolean;  // host: the ticket step of a restart is over
    FRestartScript: TProc;   // host: instead of the restart, start this script
    FScriptReconnect: Boolean;  // helper: a script drops the connection on purpose
    FCtrlDown, FAltDown: Boolean;  // host: for Ctrl+Alt+End = Ctrl+Alt+Del
    // IT checks (ReachProbe on the helped PC, ReachItMenu on the helper's)
    FProbeIn: TBytes;        // parts of a request / answer so far
    FOnProbeResult: TProbeResultEvent;
    FOnProbeGone: TNotifyEvent;
    FScriptIn: TBytes;       // parts of a script / its output so far
    FOnScriptOutput: TScriptOutputEvent;
    FOnScriptGone: TNotifyEvent;
    procedure ProbeMsg(const AMsg: TChannelMsg);
    procedure ScriptMsg(const AMsg: TChannelMsg);
    procedure StartTicketWait;
    procedure PrepareRestart(const AMsg: TChannelMsg);
    procedure MakeRestartTicket;
    procedure RestartTimer(Sender: TObject);
    procedure RestartTicketMsg(const AMsg: TChannelMsg);
    procedure LeaveTimer(Sender: TObject);
    procedure SendStoredTicket;
    procedure SendCtrlAltDel;
    procedure ClearWallpaper;
    procedure RestoreWallpaper;
    procedure Send(const AData: TIdBytes);
    procedure ClientData(Sender: TObject; const AData: TIdBytes);
    procedure HostData(const AData: TIdBytes);
    procedure HostReplay(const AEvent: TInputEvent);
    procedure ViewerData(const AData: TIdBytes);
    procedure AskPermission;
    function CurrentMode: Byte;
    procedure SendMode;
    procedure CapturePass;   // one capture tick
    procedure TryCapture(AFromAck: Boolean);
    procedure CheckFrameRate;
    procedure SetFrameRate(A60: Boolean; const AWhy: string);
    procedure ShowFrame(const ABlob: TBytes);
    procedure SendPass;      // drain the current frame's chunks
    procedure CaptureTimer(Sender: TObject);
    procedure SendTimer(Sender: TObject);
    procedure ViewerTimer(Sender: TObject);
    procedure NackTimer(Sender: TObject);
    procedure ViewerInfo(const AMode: string);
    procedure ViewerInput(AKind: Byte; AX, AY: SmallInt; AData: Integer);
    procedure ViewerClosed(Sender: TObject);
    procedure DisconnectLater;
    procedure ChanTimer(Sender: TObject);
    procedure ViewerChat(Sender: TObject);
    procedure ViewerSendFiles(Sender: TObject; const AFiles: TArray<string>);
    procedure ViewerPickScreen(Sender: TObject; AIndex: Integer);
    procedure ViewerRestart(Sender: TObject);
    procedure ToolsMonitors(Sender: TObject);
    procedure ToolsPickMonitor(Sender: TObject; const AArea: TRect);
    function GetRestartAsked: Boolean;
    function CaptureBlob: TBytes;
    procedure ShowVideo(const ABlob: TBytes);
    procedure VideoUnavailable;
    procedure SendAudio;
    procedure PlayAudio(const AData: TIdBytes);
    procedure ViewerMute(Sender: TObject; AValue: Boolean);
    procedure ViewerShowThumbs(Sender: TObject; AValue: Boolean);
    procedure ViewerCancelSend(Sender: TObject);
    procedure ViewerEdge(Sender: TObject; ADir: Integer; AFracY: Double);
    procedure ChannelMsg(const Msg: TChannelMsg);
    procedure ViewerElevate(Sender: TObject);
    procedure ToolsProfile(Sender: TObject);
    procedure ConsentTimer(Sender: TObject);
    procedure StartConsent;
    function HelperTitle: string;
    function GetHelperName: string;
    function GetHelperPicture: TBitmap;
    procedure ToolsThumb(Sender: TObject; AIndex: Integer);
    procedure ToolsSendProgress(Sender: TObject; const AName: string;
      ADone, ATotal: Int64; ALeft: Integer);
  public
    constructor Create(AClient: TReachClient; AIsViewer: Boolean;
      AUnattended: Boolean = False);
    destructor Destroy; override;
    /// Opens the chat and files window.
    procedure ShowTools;
    /// The helper asked the other PC to restart: reconnect when it is back.
    property RestartAsked: Boolean read GetRestartAsked;
    /// Helped PC: the helper's name and picture (nil = none), once they arrive;
    /// OnHelperInfo fires then.
    property HelperName: string read GetHelperName;
    property HelperPicture: TBitmap read GetHelperPicture;
    property OnHelperInfo: TNotifyEvent read FOnHelperInfo write FOnHelperInfo;
    /// Helped PC: the person allowed the session (or it is unattended).
    property OnAllowed: TNotifyEvent read FOnAllowed write FOnAllowed;
    /// Sign-in screen copy: tells the helper it leaves because someone signed
    /// in, so the helper's Reach Out reconnects to the person's own copy.
    procedure SendLogonHandover;
    /// Chat, file and command messages not yet delivered to the other PC.
    function Backlog: Integer;
    /// Helper: sends an IT check request ('<id> TAB <command> [TAB <arg>]');
    /// the answer comes to OnProbeResult.
    procedure SendProbe(const ARequest: string);
    /// Helper: True for the helper's side of a session.
    function IsViewer: Boolean;
    /// The connection to the server this session runs on (its license level:
    /// Pro features such as the IT menu).
    property Client: TReachClient read FClient;
    /// The other PC's ID as shown ('123 456 789').
    function PartnerLabel: string;
    property OnProbeResult: TProbeResultEvent read FOnProbeResult write FOnProbeResult;
    /// Helper: runs a script on the helped PC (full control needed there);
    /// output comes to OnScriptOutput.
    procedure SendScript(const AId: string; AAdmin, AReconnect: Boolean;
      const AName, AText: string);
    /// Helper: stops a script started with SendScript.
    procedure StopRemoteScript(const AId: string);
    /// Helper: the connection drops because of a script (network reset);
    /// Reach Out connects again by itself.
    property ScriptReconnect: Boolean read FScriptReconnect;
    /// Helper: the sign-in screen copy on the other PC left because someone
    /// signed in there; that person's Reach Out is back within seconds.
    property HandedOver: Boolean read FHandedOver;
    property OnScriptOutput: TScriptOutputEvent read FOnScriptOutput write FOnScriptOutput;
    /// Fires while the session is freed, so script windows let go of it.
    property OnScriptGone: TNotifyEvent read FOnScriptGone write FOnScriptGone;
    /// Fires while the session is freed, so an IT window lets go of it.
    property OnProbeGone: TNotifyEvent read FOnProbeGone write FOnProbeGone;
  end;

type
  /// When set, a new helper viewer window is handed to this instead of being
  /// shown on its own, so the main window can put it in a tab. The handler
  /// takes over showing the window.
  TViewerHostProc = reference to procedure(AViewer: TViewerForm; const ACaption: string);

var
  /// Helper: move to the other PC's next screen when the mouse pushes against the
  /// left or right edge of the picture (Options menu; saved in Reach.ini).
  GEdgeSwitch: Boolean = True;
  /// Helper: ask the helped PC to hide its desktop background during the session
  /// (much less to send, so faster); Settings > General.
  GHideWallpaper: Boolean = True;
  /// Set by the main window to collect viewer windows into tabs; nil = each
  /// session opens its own window.
  GViewerHost: TViewerHostProc = nil;

type
  TRestartTicketCheck = function(const ATicketHex: string; AConsume: Boolean): Boolean;
  TRestartTicketSave = function(const ATicketHex: string): Boolean;
  TLogonPrepare = procedure(AClient: TReachClient);
  TLogonSas = function: Boolean;

var
  /// Sign-in screen support, set up by ReachLogon. GLogonMode: this copy runs
  /// as SYSTEM at the Windows sign-in screen; it never asks for consent and
  /// only lets in a helper with a valid restart ticket (or unattended).
  GLogonMode: Boolean = False;
  /// True when ATicketHex is the restart ticket this PC made; AConsume uses it up.
  GCheckRestartTicket: TRestartTicketCheck = nil;
  /// Keeps a new restart ticket (its hash, for 15 minutes) for the sign-in screen.
  GSaveRestartTicket: TRestartTicketSave = nil;
  /// Hands the server, kept ID and license to the sign-in screen client now.
  GPrepareLogon: TLogonPrepare = nil;
  /// Ctrl+Alt+Del on this PC (the service calls SendSAS).
  GSendSas: TLogonSas = nil;

type
  /// Output of a script run on the helped PC: AKind is out, done or err.
  TScriptOutputProc = reference to procedure(const AKind, AText: string);
  TProbeRunFunc = function(const ARequest: string; ACanAct: Boolean): string;
  TScriptStartProc = procedure(const AId: string; AAdmin: Boolean;
    const AText: string; const AOnOutput: TScriptOutputProc);
  TScriptStopProc = procedure(const AId: string);

var
  /// IT checks and scripts on the helped PC. Set by the Pro units ReachProbe
  /// and ReachScripts (Source\Pro) when they are built in; nil in the open
  /// (free) build, which then tells the helper these are not available.
  GProbeRun: TProbeRunFunc = nil;
  GScriptStart: TScriptStartProc = nil;
  GScriptStop: TScriptStopProc = nil;

implementation

uses
  System.IniFiles, System.StrUtils, ReachCrypto;

const
  RestartLeaveMs = 2500;      // helper: close the session this long after "restarting"
  RestartGraceMs = 3000;      // helped PC: at most this long to get the ticket out
  RestartPinWaitMs = 5000;    // helped PC: at most this long for the kept ID
  LogonTicketWaitMs = 10000;  // sign-in screen: wait this long for the ticket
  TicketKeepMs = 20 * 60 * 1000;  // helper: keep a restart ticket this long

type
  TStoredTicket = record
    Ticket: TBytes;
    Expires: UInt64;
  end;

var
  // Helper: restart tickets per helped PC ID (sign-in screen after a restart)
  GRestartTickets: TDictionary<string, TStoredTicket>;

const
  // Look for changes ~120 times a second; Gap60Ms/Gap30Ms set the real rate.
  // A WM_TIMER only fires on the system clock tick: at the default 15.6 ms
  // tick a 16 ms timer comes every 31 ms (~30 frames a second at most), an
  // 8 ms one every 15.6 ms, so 60 still works when Windows ignores
  // timeBeginPeriod (Windows 11 does for a minimized program).
  CaptureIntervalMs = 8;
  // A new frame starts as soon as there is room (the last one is confirmed,
  // or with capPipeline fewer than MaxFramesInFlight are moving), but no
  // sooner than this after the one before: ~60 or ~30 a second
  Gap60Ms = 14;
  Gap30Ms = 30;
  // CheckFrameRate: every 2 s it looks at what happened. A look with fewer
  // than MinJudgeCaptures frames (a still screen, typing in Word) says
  // nothing either way: a few key frames are slow and would mislead. At 60 two
  // bad looks in a row (more than a quarter of the due captures found no
  // room, or a capture + encode took over 13 ms) go to 30; at 30 two clean
  // looks go back to 60, at the earliest after the retry time (6 s, doubling
  // up to 30 s; back to 6 s once 60 has held for 30 s)
  FpsCheckMs = 2000;
  MinJudgeCaptures = 20;
  BlockedTooMuch = 0.25;
  BlockedClean = 0.05;
  EncodeTooSlowMs = 13;
  EncodeCleanMs = 11;
  FirstRetry60Ms = 6000;
  MaxRetry60Ms = 30000;
  Steady60Ms = 30000;
  SendIntervalMs = 10;      // 40 chunks / 10 ms ~= 4.8 MB/s, gentle on the buffers
  BurstChunks = 40;         // too many at once overruns the receive buffer and
                            // triggers a resend storm (the window-move hang)
  ViewerIntervalMs = 100;
  NackCheckMs = 10;       // how often the viewer looks for a stalled frame
  NackQuietMs = 20;       // no chunk this long while a frame is incomplete: NACK
  ChanIntervalMs = 10;      // chat/clipboard/file messages: send and resend
  ProfileWaitMs = 2000;     // helped PC: wait this long for the helper's profile
  EdgeCooldownMs = 700;     // after an edge switch, no other one this soon
  EdgeSlack = 16;           // screens this close count as next to each other
  ModeEveryTicks = 200;     // repeat PKT_MODE every ~1.6 s in case it got lost
  HeartbeatTicks = 250;     // a host line in the log every ~2 s
  StuckFrameMs = 2000;      // a frame that will not complete is abandoned, then a
                            // fresh full frame is captured, so nothing hangs

type
  TSessionGuard = class(TInterfacedObject, ISessionGuard)
  private
    FAlive: Boolean;
  public
    constructor Create;
    function IsAlive: Boolean;
    procedure Kill;
  end;

constructor TSessionGuard.Create;
begin
  inherited Create;
  FAlive := True;
end;

function TSessionGuard.IsAlive: Boolean;
begin
  Result := FAlive;
end;

procedure TSessionGuard.Kill;
begin
  FAlive := False;
end;

function NewTimer(AInterval: Cardinal; AHandler: TNotifyEvent): TTimer;
begin
  Result := TTimer.Create(nil);
  Result.Enabled := False;
  Result.Interval := AInterval;
  Result.OnTimer := AHandler;
end;

/// Appends a timestamped line to %APPDATA%\Reach\Reach.log. Used to find where a
/// freeze happens: a long gap between lines shows the main thread was stuck, and
/// the last line before the gap says what it was doing.
procedure DiagLog(const S: string);
var
  F: TextFile;
  Path: string;
begin
  try
    Path := IncludeTrailingPathDelimiter(GetEnvironmentVariable('APPDATA')) +
      'Reach\Reach.log';
    AssignFile(F, Path);
    if FileExists(Path) then
      Append(F)
    else
      Rewrite(F);
    try
      WriteLn(F, FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + '  [sess] ' + S);
    finally
      CloseFile(F);
    end;
  except
    // diagnostics must never get in the way
  end;
end;

/// Changes the desktop wallpaper on a short background thread, so the broadcast
/// Windows sends to every window can never freeze Reach's own window.
procedure SetWallpaperAsync(const APath: string);
begin
  TThread.CreateAnonymousThread(
    procedure
    var
      P: string;
    begin
      P := APath;
      SystemParametersInfo(SPI_SETDESKWALLPAPER, 0, PChar(P), SPIF_SENDCHANGE);
    end).Start;
end;

{ TReachSession }

constructor TReachSession.Create(AClient: TReachClient; AIsViewer: Boolean;
  AUnattended: Boolean = False);
begin
  inherited Create;
  FClient := AClient;
  FIsViewer := AIsViewer;
  FUnattended := AUnattended;
  FGuard := TSessionGuard.Create;
  FClient.OnData := ClientData;
  // Windows timers normally tick in ~16 ms steps, so a 10 ms send timer really
  // ran every 16 ms and a 5 ms receive timer the same. 1 ms steps for the length
  // of the session make every loop run at its real speed: a smoother picture.
  FFineTimers := timeBeginPeriod(1) = TIMERR_NOERROR;

  if FIsViewer then
  begin
    FViewerMode := -1;
    FViewerAdmin := -1;
    FFrameRx := TFrameReceiver.Create;
    FFrameRx2 := TFrameWindowReceiver.Create;
    FInputTx := TInputSender.Create;
    FViewerCaption := 'Reach Out - ' + FormatReachID(FClient.PartnerID) +
      ' - check number ' + FClient.CheckNumber;
    FViewer := TViewerForm.CreateViewer(FViewerCaption + ' - waiting for permission');
    ViewerInfo('waiting for permission');
    FViewer.OnInput := ViewerInput;
    FViewer.OnUserClose := ViewerClosed;
    FViewer.OnChat := ViewerChat;
    FViewer.OnSendFiles := ViewerSendFiles;
    FViewer.OnPickScreen := ViewerPickScreen;
    FViewer.OnRestart := ViewerRestart;
    if Assigned(GViewerHost) then
      GViewerHost(FViewer, FormatReachID(FClient.PartnerID))  // into a tab
    else
      FViewer.Show;         // its own window
    FLastFrameTick := TThread.GetTickCount64;
    FViewerTimer := NewTimer(ViewerIntervalMs, ViewerTimer);
    FViewerTimer.Enabled := True;
    // Asks for lost chunks as soon as a frame stalls (the host waits for that
    // before it sends the next frame; on Wi-Fi the 100 ms tick cost frames)
    FNackTimer := NewTimer(NackCheckMs, NackTimer);
    FNackTimer.Enabled := True;
    Send(MakePacket(PKT_WANT_FULL));
  end
  else
  begin
    FCapturer := TScreenCapturer.Create;
    // One frame at a time until the helper's PC says it takes more (mkCaps)
    FFrameTx := TFrameWindowSender.Create;
    FFrameTx.MaxInFlight := MaxFramesInFlight;
    F60 := True;
    FFrameGapMs := Gap60Ms;
    F60Since := TThread.GetTickCount64;
    FRetryDelayMs := FirstRetry60Ms;
    FInputRx := TInputReceiver.Create;
    FTxLock := TCriticalSection.Create;
    // Wait briefly for the helper's name and picture, so the question can show
    // them (StartConsent; ToolsProfile asks at once when they arrive)
    FEarly := TList<TChannelMsg>.Create;
    FConsentTimer := NewTimer(ProfileWaitMs, ConsentTimer);
    // At the sign-in screen nobody can answer: wait for the helper's restart
    // ticket instead (it normally comes first), and leave the wallpaper alone
    if GLogonMode then
    begin
      FKeepWallpaper := True;
      if not FUnattended then
        FConsentTimer.Interval := LogonTicketWaitMs;
    end;
    FConsentTimer.Enabled := True;
  end;
  // Chat, clipboard, files, screens and restart, on both sides
  FChannel := TMsgChannel.Create;
  FTools := TSessionTools.Create(FChannel, FIsViewer, FClient.PartnerID,
    FClient.PartnerName);
  if FIsViewer then
  begin
    FTools.OnMonitors := ToolsMonitors;
    FTools.OnThumb := ToolsThumb;
    FTools.OnSendProgress := ToolsSendProgress;
    FViewer.OnMute := ViewerMute;
    FViewer.OnShowThumbs := ViewerShowThumbs;
    FViewer.OnGetThumb := FTools.Thumb;
    FViewer.OnCancelSend := ViewerCancelSend;
    FViewer.OnEdge := ViewerEdge;
    FViewer.OnElevate := ViewerElevate;
  end
  else
  begin
    FTools.OnPickMonitor := ToolsPickMonitor;
    FTools.OnProfile := ToolsProfile;
  end;
  FChanTimer := NewTimer(ChanIntervalMs, ChanTimer);
  FChanTimer.Enabled := True;
  // Back after restarting that PC: show its restart ticket first, so it lets
  // us in at the sign-in screen (and after the sign-in) without asking
  if FIsViewer then
    SendStoredTicket;
  // Tell the helped PC whether we can show H.264 video (it decides to use it),
  // and that we take several frames in flight
  if FIsViewer then
    try
      FChannel.Post(mkCaps, TBytes.Create(Byte(capPipeline or
        (Ord(MFAvailable) * capH264))));
    except
      FChannel.Post(mkCaps, TBytes.Create(capPipeline));
    end;
  // And ask for the other PC's sound
  if FIsViewer then
  begin
    FChannel.Post(mkAudio, TBytes.Create(1));
    FTools.SendProfile;  // my name and picture, for the person being helped
    FChannel.Post(mkWallpaper, TBytes.Create(Byte(Ord(GHideWallpaper))));
  end;
  DiagLog(Format('session created (viewer=%s)', [BoolToStr(FIsViewer, True)]));
end;

destructor TReachSession.Destroy;
begin
  DiagLog('destroy begin');
  if Assigned(FOnProbeGone) then
    FOnProbeGone(Self);
  FOnProbeResult := nil;
  FOnScriptOutput := nil;
  if Assigned(FOnScriptGone) then
    FOnScriptGone(Self);
  FOnScriptGone := nil;
  if not FIsViewer and FAllowed then
    SetPrivilegedInputAllowed(False);
  FGuard.Kill;
  FRestartTimer.Free;
  FLeaveTimer.Free;
  FClient.OnData := nil;
  FChanTimer.Free;
  FConsentTimer.Free;
  FEarly.Free;
  FTools.Free;      // also writes the session report
  FChannel.Free;
  FEncoder.Free;
  FDecoder.Free;
  FAudioCap.Free;
  FPlayer.Free;
  FCaptureTimer.Free;
  FSendTimer.Free;
  RestoreWallpaper;  // put the person's wallpaper back
  FViewerTimer.Free;
  FNackTimer.Free;
  DiagLog('destroy: freeing viewer/capturer');
  if FViewer <> nil then
    FViewer.FreeSafely;  // not under its open Send files / Restart dialog
  FStopBar.Free;
  FCapturer.Free;
  FFrameTx.Free;
  FInputRx.Free;
  FFrameRx.Free;
  FFrameRx2.Free;
  FInputTx.Free;
  FTxLock.Free;
  if FFineTimers then
    timeEndPeriod(1);
  DiagLog('destroy end');
  inherited;
end;

procedure TReachSession.Send(const AData: TIdBytes);
begin
  if Length(AData) > 0 then
    FClient.SendData(AData);
end;

procedure TReachSession.DisconnectLater;
var
  G: ISessionGuard;
  C: TReachClient;
begin
  // Disconnecting frees this session, so never do it from inside its own events
  G := FGuard;
  C := FClient;
  TThread.ForceQueue(nil,
    procedure
    begin
      if G.IsAlive then
        C.Disconnect;
    end);
end;

procedure TReachSession.ClearWallpaper;
var
  Buf: array[0..MAX_PATH] of Char;
begin
  // Blanking the desktop wallpaper during a session makes the picture far cheaper
  // to send: a plain background compresses to almost nothing, so a minimize or a
  // redraw after a UAC prompt is small instead of a full photo. Restored at the
  // end.
  FillChar(Buf, SizeOf(Buf), 0);
  if SystemParametersInfo(SPI_GETDESKWALLPAPER, Length(Buf), @Buf[0], 0) then
    FOldWallpaper := Buf
  else
    FOldWallpaper := '';
  FWallpaperCleared := True;
  SetWallpaperAsync('');  // off the main thread
end;

procedure TReachSession.RestoreWallpaper;
begin
  if not FWallpaperCleared then
    Exit;
  FWallpaperCleared := False;
  SetWallpaperAsync(FOldWallpaper);
end;

procedure TReachSession.AskPermission;
var
  G: ISessionGuard;
  Answer: TConsentAnswer;
  Msg: TChannelMsg;
begin
  G := FGuard;
  if FUnattended then
    // This PC's owner turned on unattended access, so the session starts without
    // the question.
    Answer := caControl
  else if GLogonMode then
  begin
    // The sign-in screen: nobody here to ask. Only the helper who restarted
    // this PC, with the ticket it was given, gets in.
    if (FTicket <> '') and Assigned(GCheckRestartTicket) and
      GCheckRestartTicket(FTicket, False) then
      Answer := caControl
    else
    begin
      DiagLog('sign-in screen: no valid restart ticket, session refused');
      Answer := caDeny;
    end;
  end
  else if (FTicket <> '') and Assigned(GCheckRestartTicket) and
    GCheckRestartTicket(FTicket, True) then
  begin
    // The helper who restarted this PC, back after the sign-in: no question
    // (the ticket is used up now)
    DiagLog('restart ticket accepted after the sign-in');
    Answer := caControl;
  end
  else
    Answer := AskConsent(HelperTitle, FClient.PeerAddress, FClient.CheckNumber,
      FTools.HelperPicture);
  if not G.IsAlive then
    Exit;  // the partner left while the question was open
  case Answer of
    caControl:
      FMode := modeControl;
    caViewOnly:
      FMode := modeViewOnly;
  else
    DisconnectLater;
    Exit;
  end;
  FAllowed := True;
  // Reach remains responsible for the relay, peer identity and consent. The
  // preinstalled service only performs the local input/capture operations that
  // this explicitly allowed session cannot do at higher integrity.
  SetPrivilegedInputAllowed(True);
  FWantFull := True;
  SendMode;
  if Assigned(FOnAllowed) then
    FOnAllowed(Self);  // e.g. the main window gets out of the way
  FTools.Announce;  // tell the helper this PC's name and screens
  // What the helper sent before the person allowed it (e.g. a chat line)
  for Msg in FEarly do
    ChannelMsg(Msg);
  FEarly.Clear;

  // The always-on-top Stop bar is gone: it fought elevated windows for z-order
  // and froze the app when an admin window opened during a session. The person
  // ends a session with the Disconnect button in the main Reach window instead.
  if not FKeepWallpaper then
    ClearWallpaper;

  FCaptureTimer := NewTimer(CaptureIntervalMs, CaptureTimer);
  FSendTimer := NewTimer(SendIntervalMs, SendTimer);
  FCaptureTimer.Enabled := True;
  FSendTimer.Enabled := True;
end;

function TReachSession.CurrentMode: Byte;
begin
  if (FStopBar <> nil) and FStopBar.Paused then
    Result := modePaused
  else
    Result := FMode;
end;

function SessWtsQuery(hServer: THandle; SessionId: DWORD; InfoClass: Integer;
  out ppBuffer: Pointer; out pBytesReturned: DWORD): BOOL; stdcall;
  external 'wtsapi32.dll' name 'WTSQuerySessionInformationW';
procedure SessWtsFree(pMemory: Pointer); stdcall;
  external 'wtsapi32.dll' name 'WTSFreeMemory';

/// This process runs in a session that is disconnected (a Remote Desktop
/// session whose window was closed): Windows does not draw its desktop.
function RdpSessionDisconnected: Boolean;
const
  CurrentSession = DWORD($FFFFFFFF);
  InfoConnectState = 8;
  StateDisconnected = 4;
var
  Buf: Pointer;
  Len: DWORD;
begin
  Result := False;
  Buf := nil;
  if SessWtsQuery(0, CurrentSession, InfoConnectState, Buf, Len) and (Buf <> nil) then
    try
      Result := (Len >= SizeOf(Integer)) and (PInteger(Buf)^ = StateDisconnected);
    finally
      SessWtsFree(Buf);
    end;
end;

procedure TReachSession.SendMode;
var
  P: TIdBytes;
  AdminReady: Boolean;
begin
  // [PKT_MODE][mode][1 if admin windows are available][1 if a UAC/sign-in prompt is up]
  // The LocalSystem desktop broker provides admin-window access without making
  // the full Reach client run elevated or prompting for UAC.
  SetLength(P, 4);
  P[0] := PKT_MODE;
  P[1] := CurrentMode;
  AdminReady := IsProcessElevated or PrivilegedDesktopAgentAvailable;
  P[2] := Ord(AdminReady);
  FWasSecure := not UserDesktopActive;
  P[3] := Ord(FWasSecure);
  // 2: this Reach Out runs in a Remote Desktop session whose window is closed;
  // Windows draws no picture then (an older helper shows no banner for it)
  if RdpSessionDisconnected then
    P[3] := 2;
  Send(P);
end;

procedure TReachSession.ClientData(Sender: TObject; const AData: TIdBytes);
var
  Msg: TChannelMsg;
begin
  if Length(AData) = 0 then
    Exit;
  // Chat, clipboard, files and commands
  if (AData[0] = PKT_MSG) or (AData[0] = PKT_MSG_ACK) then
  begin
    if AData[0] = PKT_MSG_ACK then
      FChannel.HandleAck(AData)
    else
      for Msg in FChannel.HandleMsg(AData) do
        if FIsViewer or FAllowed or (Msg.Kind in [mkCaps, mkAudio, mkProfile,
          mkProfilePic, mkWallpaper, mkRestartTicket]) then
          ChannelMsg(Msg)
        else
          // Before the person allows the session only the helper's profile and
          // settings are taken; everything else waits until then
          FEarly.Add(Msg);
    Exit;
  end;
  if FIsViewer then
    ViewerData(AData)
  else
    HostData(AData);
end;

procedure TReachSession.ChannelMsg(const Msg: TChannelMsg);
begin
  // Sign-in screen support
  if Msg.Kind = mkRestartTicket then
  begin
    RestartTicketMsg(Msg);
    Exit;
  end;
  if Msg.Kind = mkLogonHandover then
  begin
    if FIsViewer then
    begin
      FTools.MarkRestartAsked;  // reconnect once the person's Reach Out runs
      FHandedOver := True;
      ViewerInfo('signed in - reconnecting');
    end;
    Exit;
  end;
  // As SYSTEM at the sign-in screen: no chat, clipboard, files or elevation
  if not FIsViewer and GLogonMode and (Msg.Kind in [mkChat, mkClipboard,
    mkFileOffer, mkFileData, mkFileEnd, mkFileCancel, mkElevate]) then
    Exit;
  if Msg.Kind = mkCaps then
  begin
    // The helper's PC says whether it can show H.264 video, and whether it
    // takes several frames in flight (an older one, or the Mac, takes one)
    if not FIsViewer and (Length(Msg.Data) >= 1) then
    begin
      FVideoWanted := (Msg.Data[0] and capH264) <> 0;
      FTxLock.Enter;
      try
        FFrameTx.Legacy := (Msg.Data[0] and capPipeline) = 0;  // a change cancels
      finally
        FTxLock.Leave;
      end;
      FWantFull := True;
      DiagLog(Format('helper can show H.264: %s, several frames in flight: %s',
        [BoolToStr(FVideoWanted, True), BoolToStr(not FFrameTx.Legacy, True)]));
    end;
  end
  else if Msg.Kind = mkWallpaper then
  begin
    // The helper's choice: plain black desktop (faster) or the person's own
    if not FIsViewer and (Length(Msg.Data) >= 1) then
    begin
      FKeepWallpaper := Msg.Data[0] = 0;
      if FAllowed then
        if FKeepWallpaper then
          RestoreWallpaper
        else if not FWallpaperCleared then
          ClearWallpaper;
    end;
  end
  else if Msg.Kind = mkAudio then
  begin
    // The helper turned the sound on or off (mute)
    if not FIsViewer and (Length(Msg.Data) >= 1) then
    begin
      FAudioOn := Msg.Data[0] <> 0;
      if not FAudioOn then
        FreeAndNil(FAudioCap);
    end;
  end
  else if Msg.Kind in [mkProbe, mkProbeResult] then
    ProbeMsg(Msg)
  else if Msg.Kind in [mkScript, mkScriptOut, mkScriptStop] then
    ScriptMsg(Msg)
  // A restart needs full control, not view only; first a restart ticket for
  // the sign-in screen goes to the helper
  else if not FIsViewer and (Msg.Kind = mkRestart) and
    (CurrentMode = modeControl) then
    PrepareRestart(Msg)
  else if FIsViewer or not (Msg.Kind in [mkRestart, mkElevate]) or
    (CurrentMode = modeControl) then
    FTools.HandleMessage(Msg);
end;

procedure TReachSession.ToolsProfile(Sender: TObject);
begin
  // The helper's name and picture are here: ask the person now (instead of
  // waiting for ProfileWaitMs), and show them in the main window
  StartConsent;
  if Assigned(FOnHelperInfo) then
    FOnHelperInfo(Self);
end;

procedure TReachSession.ConsentTimer(Sender: TObject);
begin
  StartConsent;  // no profile came in time: ask with what we know
end;

procedure TReachSession.StartConsent;
var
  G: ISessionGuard;
begin
  if FIsViewer or FConsentStarted then
    Exit;
  FConsentStarted := True;
  FConsentTimer.Enabled := False;
  // Ask outside the network event that got us here
  G := FGuard;
  TThread.ForceQueue(nil,
    procedure
    begin
      if G.IsAlive then
        AskPermission;
    end);
end;

function TReachSession.HelperTitle: string;
begin
  // "Arnold Jonker, Jonker IT", or the name the server knows when no profile came
  Result := FTools.HelperName;
  if Result = '' then
    Result := FClient.PartnerName
  else if FTools.HelperCompany <> '' then
    Result := Result + ', ' + FTools.HelperCompany;
end;

function TReachSession.GetHelperName: string;
begin
  Result := FTools.HelperName;
end;

function TReachSession.GetHelperPicture: TBitmap;
begin
  Result := FTools.HelperPicture;
end;

{ Host }

procedure TReachSession.HostData(const AData: TIdBytes);
var
  Ms: Cardinal;
  Room: Boolean;
begin
  if not FAllowed then
    Exit;
  case AData[0] of
    PKT_FRAME_ACK:
      begin
        FTxLock.Enter;
        try
          if FFrameTx.HandleAck(AData, Ms) then
            Inc(FStatAcked);
          Room := FFrameTx.CanStart;
        finally
          FTxLock.Leave;
        end;
        // The helper has the whole frame: send the next one right away instead
        // of waiting for the next capture tick
        if Room then
          TryCapture(True);
      end;
    PKT_FRAME_NACK:
      begin
        FTxLock.Enter;
        try
          FFrameTx.HandleNack(AData);
        finally
          FTxLock.Leave;
        end;
      end;
    PKT_WANT_FULL:
      FWantFull := True;
    PKT_INPUT:
    begin
      Inc(FInputsRx);
      if CurrentMode = modeControl then
        Send(FInputRx.HandleInput(AData, HostReplay))
      else
        // View only or paused: acknowledge, so the helper stops resending,
        // but never apply
        Send(FInputRx.HandleInput(AData,
          procedure(const AEvent: TInputEvent)
          begin
          end));
    end;
  end;
end;

function WindowFromPhysicalPointReach(APoint: TPoint): HWND; stdcall;
  external user32 name 'WindowFromPhysicalPoint';

/// True when the screen point (real pixels) is on one of Reach's own windows.
function IsOwnWindowAt(AX, AY: Integer): Boolean;
var
  Wnd: HWND;
  Pid: DWORD;
  P: TPoint;
begin
  P.X := AX;
  P.Y := AY;
  Wnd := WindowFromPhysicalPointReach(P);
  Pid := 0;
  if Wnd <> 0 then
    GetWindowThreadProcessId(Wnd, @Pid);
  Result := (Wnd <> 0) and (Pid = GetCurrentProcessId);
end;

procedure TReachSession.HostReplay(const AEvent: TInputEvent);
begin
  // Ctrl+Alt+End from the helper means Ctrl+Alt+Del here (the helper's own
  // Windows keeps the real Ctrl+Alt+Del for itself)
  if AEvent.Kind in [ikKeyDown, ikKeyUp] then
    case AEvent.Data of
      VK_CONTROL, VK_LCONTROL, VK_RCONTROL:
        FCtrlDown := AEvent.Kind = ikKeyDown;
      VK_MENU, VK_LMENU, VK_RMENU:
        FAltDown := AEvent.Kind = ikKeyDown;
      VK_END:
        if FCtrlDown and FAltDown then
        begin
          if AEvent.Kind = ikKeyDown then
            SendCtrlAltDel;
          Exit;  // not passed on as End
        end;
    end;
  // A press on Reach's own window (its minimize, close or title bar) makes
  // Windows wait for the release inside Reach's own main thread. But that thread
  // is also the one that receives and replays the helper's input, so the release
  // never came: the session froze until Windows gave up (~30 s). So a press on
  // our own window is held back and replayed together with its release.
  case AEvent.Kind of
    ikMouseDown:
      if IsOwnWindowAt(AEvent.X + SharedOrigin.X, AEvent.Y + SharedOrigin.Y) then
      begin
        FHeldDown := AEvent;
        FHasHeldDown := True;
        Exit;
      end;
    ikMouseMove:
      if FHasHeldDown then
        Exit;  // dragging on our own window: wait for the release
    ikMouseUp:
      if FHasHeldDown then
      begin
        FHasHeldDown := False;
        ReplayInput(FHeldDown);  // press and release now arrive together
      end;
  end;
  ReplayInput(AEvent);
end;

procedure TReachSession.CapturePass;
var
  Secure: Boolean;
begin
  Inc(FModeTicks);
  if FModeTicks mod HeartbeatTicks = 0 then  // ~ every 2 s, to spot a freeze gap
    DiagLog(Format('host heartbeat tick=%d sent=%d inputs=%d inflight=%d fps=%d mode=%d [%s] (%s)',
      [FModeTicks, FFramesSent, FInputsRx, FFrameTx.Count, 30 + 30 * Ord(F60),
       CurrentMode, FCapturer.Diag, FRateWhy]));
  CheckFrameRate;
  Secure := not UserDesktopActive;
  // Just came back from a UAC prompt or the sign-in/lock screen: the whole screen
  // was redrawn, so take one clean full picture and drop any half-sent frame.
  if FWasSecure and not Secure then
  begin
    FWantFull := True;
    FTxLock.Enter;
    try
      if FFrameTx.InFlight then
        FFrameTx.Cancel;
    finally
      FTxLock.Leave;
    end;
  end;
  // Tell the viewer at once when the secure screen appears or goes away, so its
  // banner is timely; otherwise refresh the mode every 2 s
  if (FModeTicks mod ModeEveryTicks = 0) or (Secure <> FWasSecure) then
    SendMode;
  TryCapture(False);
end;

procedure TReachSession.TryCapture(AFromAck: Boolean);
var
  Blob: TBytes;
  DoCapture: Boolean;
  T0: Cardinal;
begin
  if CurrentMode = modePaused then
    Exit;
  // Also right after a confirmed frame: ~60 (or ~30) frames a second at most
  if timeGetTime - FLastCapture < FFrameGapMs then
    Exit;

  // Decide whether to grab a new picture: only when there is room (no frame
  // in flight, or with capPipeline fewer than MaxFramesInFlight), or when the
  // oldest one has been stuck too long (then abandon them all and resync).
  FTxLock.Enter;
  try
    if FFrameTx.InFlight and
       (TThread.GetTickCount64 - FFrameTx.OldestStarted > StuckFrameMs) then
    begin
      FFrameTx.Cancel;
      FWantFull := True;
      DoCapture := True;
    end
    else
      DoCapture := FFrameTx.CanStart;
  finally
    FTxLock.Leave;
  end;
  // For CheckFrameRate: a due capture that found no room means the link (or
  // the helper's PC) cannot keep up with this rate
  if not AFromAck then
  begin
    Inc(FStatWanted);
    if not DoCapture then
      Inc(FStatBlocked);
  end;
  if not DoCapture then
    Exit;

  T0 := timeGetTime;
  FLastCapture := T0;
  Blob := CaptureBlob;
  FWantFull := False;
  if Length(Blob) > 0 then
  begin
    Inc(FStatCaptures);
    Inc(FStatEncodeMs, timeGetTime - T0);
    FTxLock.Enter;
    try
      FFrameTx.Start(Blob);
      FFrameStarted := TThread.GetTickCount64;
      Inc(FFramesSent);
    finally
      FTxLock.Leave;
    end;
    SendPass;
  end;
end;

procedure TReachSession.CheckFrameRate;
var
  Tick, Elapsed: UInt64;
  Blocked, Encode, Grab: Double;
  Why: string;
begin
  // Host, every FpsCheckMs: can the link and this PC keep up with 60 frames a
  // second? Only frames that were really due count, so a still screen (no
  // frames at all) never looks bad, and it may go back to 60 meanwhile.
  Tick := TThread.GetTickCount64;
  if FStatStart = 0 then
  begin
    FStatStart := Tick;
    Exit;
  end;
  Elapsed := Tick - FStatStart;
  if Elapsed < FpsCheckMs then
    Exit;
  if FStatWanted > 0 then
    Blocked := FStatBlocked / FStatWanted
  else
    Blocked := 0;
  if FStatCaptures > 0 then
  begin
    Encode := FStatEncodeMs / FStatCaptures;
    Grab := FStatGrabMs / FStatCaptures;
  end
  else
  begin
    Encode := 0;
    Grab := 0;
  end;
  Why := Format('%d frames confirmed in %d ms, %d%% of due captures found no room, ' +
    'capture + encode %.1f ms (screen grab %.1f ms)', [FStatAcked, Integer(Elapsed),
    Round(Blocked * 100), Encode, Grab]);
  FRateWhy := Why;
  if FStatCaptures < MinJudgeCaptures then
    // Too few frames to tell: keep the rate and the counts as they are
  else if F60 then
  begin
    if (Blocked > BlockedTooMuch) or (Encode > EncodeTooSlowMs) then
      Inc(FBad60)
    else
      FBad60 := 0;
    if FBad60 >= 2 then
    begin
      SetFrameRate(False, Why);
      // Try 60 again later, each time a little later
      FRetry60At := Tick + FRetryDelayMs;
      FRetryDelayMs := FRetryDelayMs * 2;
      if FRetryDelayMs > MaxRetry60Ms then
        FRetryDelayMs := MaxRetry60Ms;
    end
    else if Tick - F60Since > Steady60Ms then
      FRetryDelayMs := FirstRetry60Ms;  // 60 holds: a later drop waits short again
  end
  else
  begin
    if (Blocked < BlockedClean) and (Encode < EncodeCleanMs) and (Tick >= FRetry60At) then
      Inc(FGood30)
    else
      FGood30 := 0;
    if FGood30 >= 2 then
      SetFrameRate(True, Why);
  end;
  FStatStart := Tick;
  FStatAcked := 0;
  FStatWanted := 0;
  FStatBlocked := 0;
  FStatCaptures := 0;
  FStatEncodeMs := 0;
  FStatGrabMs := 0;
end;

procedure TReachSession.SetFrameRate(A60: Boolean; const AWhy: string);
begin
  F60 := A60;
  FBad60 := 0;
  FGood30 := 0;
  if A60 then
  begin
    FFrameGapMs := Gap60Ms;
    F60Since := TThread.GetTickCount64;
  end
  else
    FFrameGapMs := Gap30Ms;
  // The video encoder is made again for the new rate, starting with a key
  // frame (the frames still in flight are of the old one and come first)
  FreeAndNil(FEncoder);
  DiagLog(Format('frame rate now %d a second (%s)', [30 + 30 * Ord(A60), AWhy]));
end;

procedure TReachSession.SendPass;
var
  Pkts: TArray<TIdBytes>;
  P: TIdBytes;
begin
  FTxLock.Enter;
  try
    Pkts := FFrameTx.NextPackets(BurstChunks);
  finally
    FTxLock.Leave;
  end;
  for P in Pkts do
    Send(P);
end;

procedure TReachSession.CaptureTimer(Sender: TObject);
begin
  try
    CapturePass;
  except
    // a failed capture must not stop the timer loop
  end;
end;

procedure TReachSession.SendTimer(Sender: TObject);
begin
  try
    SendPass;
  except
  end;
end;

function TReachSession.CaptureBlob: TBytes;
var
  Bits: PByte;
  Stride, W, H, Kbps: Integer;
  Key: Boolean;
  Frame: TBytes;
  T0: Cardinal;
  Hdr: array[0..4] of Byte;
  Sz: Word;
begin
  Result := nil;
  Key := False;
  // H.264 video when the helper's PC can show it and this PC can encode it;
  // otherwise (or if anything about it fails) the picture tiles as before
  if FVideoWanted and not FVideoFailed then
  begin
    // Secure-desktop pictures (UAC, sign-in screen) are captured by ReachService
    // and come back as tiles: the normal Reach process cannot see them. Tiles
    // only while that screen is up; back on the normal desktop, video again,
    // starting with a key frame.
    if UserDesktopActive = FOnSecureDesktop then
    begin
      FOnSecureDesktop := not FOnSecureDesktop;
      FWantFull := True;  // a full tile picture, or a key frame, after the switch
      if FOnSecureDesktop then
        DiagLog('secure desktop: tiles through the support service')
      else
        DiagLog('normal desktop again: H.264 video');
    end;
  end;
  if FVideoWanted and not FVideoFailed and not FOnSecureDesktop then
  begin
    T0 := timeGetTime;
    if not FCapturer.CaptureVideo(FWantFull, Bits, Stride, W, H) then
      Exit;  // nothing changed (or no picture this instant): nothing to send
    Inc(FStatGrabMs, timeGetTime - T0);
    Key := FWantFull;
    if (FEncoder = nil) or (W <> FEncW) or (H <> FEncH) then
    begin
      FreeAndNil(FEncoder);
      // About 0.12 bit per pixel at 30 frames a second: 7.5 Mbit/s at 1080p;
      // at 60 0.08 (each frame differs less from the one before): 10 Mbit/s.
      // Made again when CheckFrameRate changes the rate.
      if F60 then
        Kbps := Round(W * H * 60 * 0.08 / 1000)
      else
        Kbps := Round(W * H * 30 * 0.12 / 1000);
      if Kbps < 2000 then
        Kbps := 2000;
      if Kbps > 20000 then
        Kbps := 20000;
      try
        FEncoder := TH264Encoder.Create(W, H, 30 + 30 * Ord(F60), Kbps);
        FEncW := W;
        FEncH := H;
        Key := True;
        DiagLog('H.264 encoder: ' + FEncoder.EncoderName);
      except
        on E: Exception do
        begin
          DiagLog('No H.264 encoder, using tiles: ' + E.Message);
          FVideoFailed := True;
          FWantFull := True;  // the tiles start with a full picture
        end;
      end;
    end;
  end;
  if FVideoWanted and not FVideoFailed and not FOnSecureDesktop then
  begin
    try
      Frame := FEncoder.Encode(Bits, Stride, Key);
    except
      on E: Exception do
      begin
        DiagLog('H.264 encode failed, using tiles: ' + E.Message);
        FreeAndNil(FEncoder);
        FVideoFailed := True;
        FWantFull := True;
        Frame := nil;
      end;
    end;
  end;
  if FVideoWanted and not FVideoFailed and not FOnSecureDesktop then
  begin
    if Length(Frame) = 0 then
      Exit;
    Hdr[0] := fmtH264;
    Sz := W;
    Move(Sz, Hdr[1], 2);
    Sz := H;
    Move(Sz, Hdr[3], 2);
    SetLength(Result, 5 + Length(Frame));
    Move(Hdr[0], Result[0], 5);
    Move(Frame[0], Result[5], Length(Frame));
    Exit;
  end;
  Frame := FCapturer.CaptureUpdate(FWantFull);
  if Length(Frame) = 0 then
    Exit;
  SetLength(Result, 1 + Length(Frame));
  Result[0] := fmtTiles;
  Move(Frame[0], Result[1], Length(Frame));
end;

procedure TReachSession.ShowVideo(const ABlob: TBytes);
var
  W, H: Word;
  Bits: PByte;
  Stride: Integer;
begin
  if Length(ABlob) < 6 then
    Exit;
  Move(ABlob[1], W, 2);
  Move(ABlob[3], H, 2);
  if (FDecoder = nil) or (W <> FDecW) or (H <> FDecH) then
  begin
    FreeAndNil(FDecoder);
    try
      FDecoder := TH264Decoder.Create(W, H);
      FDecW := W;
      FDecH := H;
    except
      on E: Exception do
      begin
        DiagLog('No H.264 decoder: ' + E.Message);
        VideoUnavailable;
        Exit;
      end;
    end;
  end;
  FViewer.VideoTarget(W, H, Bits, Stride);
  try
    if FDecoder.Decode(Copy(ABlob, 5, Length(ABlob) - 5), Bits, Stride) then
      FViewer.VideoDone;
  except
    on E: Exception do
    begin
      DiagLog('H.264 decode failed: ' + E.Message);
      VideoUnavailable;
    end;
  end;
end;

procedure TReachSession.SendAudio;
var
  Packet: TBytes;
  P: TIdBytes;
begin
  // Host: pass on what the speakers play, while the helper is listening
  if not FAudioOn or FAudioFailed then
    Exit;
  if FAudioCap = nil then
    try
      FAudioCap := TLoopbackCapture.Create;
      DiagLog('sound: recording the speakers');
    except
      on E: Exception do
      begin
        DiagLog('no sound to send: ' + E.Message);
        FAudioFailed := True;
        Exit;
      end;
    end;
  try
    for Packet in FAudioCap.Poll do
    begin
      Inc(FAudioSeq);
      SetLength(P, 5 + Length(Packet));
      P[0] := PKT_AUDIO;
      Move(FAudioSeq, P[1], 4);
      Move(Packet[0], P[5], Length(Packet));
      Send(P);
    end;
  except
    on E: Exception do
    begin
      // e.g. the playback device was unplugged: set it up again next time
      DiagLog('sound stopped: ' + E.Message);
      FreeAndNil(FAudioCap);
    end;
  end;
end;

procedure TReachSession.PlayAudio(const AData: TIdBytes);
begin
  // Viewer: play the other PC's sound unless muted
  if FMuted or FPlayerFailed or (Length(AData) <= 5) then
    Exit;
  if FPlayer = nil then
    try
      FPlayer := TAudioPlayer.Create;
    except
      on E: Exception do
      begin
        DiagLog('cannot play sound: ' + E.Message);
        FPlayerFailed := True;
        FChannel.Post(mkAudio, TBytes.Create(0));  // no use sending it
        Exit;
      end;
    end;
  FPlayer.Play(Copy(TBytes(AData), 5, Length(AData) - 5));
end;

procedure TReachSession.ViewerMute(Sender: TObject; AValue: Boolean);
begin
  FMuted := AValue;
  if FMuted and (FPlayer <> nil) then
    FPlayer.Clear;
  // Muted: the other PC stops sending, which also saves the bandwidth
  FChannel.Post(mkAudio, TBytes.Create(Byte(Ord(not FMuted))));
end;

procedure TReachSession.ViewerShowThumbs(Sender: TObject; AValue: Boolean);
begin
  FChannel.Post(mkThumbsOn, TBytes.Create(Byte(Ord(AValue))));
end;

procedure TReachSession.ViewerEdge(Sender: TObject; ADir: Integer; AFracY: Double);
var
  Mons: TArray<TRect>;
  Cur: TRect;
  I, Best, AbsY, Dist, BestDist: Integer;
begin
  // The helper pushes the mouse against the left or right edge of the picture:
  // go on to the other PC's screen on that side, as if the screens were one
  // desktop. Uses the real layout of the other PC's screens.
  if not GEdgeSwitch or (TThread.GetTickCount64 - FLastEdgeSwitch < EdgeCooldownMs) then
    Exit;
  Mons := FTools.Monitors;
  I := FViewer.CurrentScreen;
  if (Length(Mons) < 2) or (I < 0) or (I >= Length(Mons)) then
    Exit;
  Cur := Mons[I];
  AbsY := Cur.Top + Round(AFracY * (Cur.Height - 1));
  Best := -1;
  BestDist := MaxInt;
  for I := 0 to High(Mons) do
  begin
    if I = FViewer.CurrentScreen then
      Continue;
    // Must lie on that side (touching or close), nearest wins; a screen at the
    // same height as the mouse is preferred over one above or below it
    if ADir > 0 then
    begin
      if Mons[I].Left < Cur.Right - EdgeSlack then
        Continue;
      Dist := Mons[I].Left - Cur.Right;
    end
    else
    begin
      if Mons[I].Right > Cur.Left + EdgeSlack then
        Continue;
      Dist := Cur.Left - Mons[I].Right;
    end;
    if (AbsY < Mons[I].Top) or (AbsY >= Mons[I].Bottom) then
      Inc(Dist, 100000);
    if Dist < BestDist then
    begin
      BestDist := Dist;
      Best := I;
    end;
  end;
  if Best < 0 then
    Exit;  // no screen on that side
  FLastEdgeSwitch := TThread.GetTickCount64;
  FViewer.SelectScreen(Best);
  FTools.PickMonitor(Best);
  FViewer.WarpToEdge(ADir, AFracY);
end;

procedure TReachSession.ViewerElevate(Sender: TObject);
begin
  FTools.RequestElevate;
end;

procedure TReachSession.ViewerCancelSend(Sender: TObject);
begin
  FTools.CancelSend;
end;

procedure TReachSession.ToolsThumb(Sender: TObject; AIndex: Integer);
begin
  FViewer.ThumbChanged(AIndex);
end;

procedure TReachSession.ToolsSendProgress(Sender: TObject; const AName: string;
  ADone, ATotal: Int64; ALeft: Integer);
begin
  FViewer.SetTransfer(AName, ADone, ATotal, ALeft);
end;

procedure TReachSession.VideoUnavailable;
begin
  // Ask the helped PC to go back to picture tiles, starting with a full picture
  FreeAndNil(FDecoder);
  FChannel.Post(mkCaps, TBytes.Create(capPipeline));
  Send(MakePacket(PKT_WANT_FULL));
end;

{ Viewer }

procedure TReachSession.ShowFrame(const ABlob: TBytes);
begin
  if Length(ABlob) = 0 then
    Exit;
  try
    if ABlob[0] = fmtH264 then
      ShowVideo(ABlob)
    else
      FViewer.ShowUpdate(Copy(ABlob, 1, Length(ABlob) - 1));
    FGotFrame := True;
    FLastFrameTick := TThread.GetTickCount64;
  except
    // A broken update leaves the picture unreliable: start over
    FGotFrame := False;
    Send(MakePacket(PKT_WANT_FULL));
  end;
end;

procedure TReachSession.ViewerData(const AData: TIdBytes);
var
  Caption: string;
  Blob: TBytes;
  Reply: TIdBytes;
  Complete: Boolean;
begin
  case AData[0] of
    PKT_FRAME_CHUNK:
      begin
        Complete := FFrameRx.HandleChunk(AData, Blob, Reply);
        Send(Reply);
        if Complete then
          ShowFrame(Blob);
      end;
    PKT_FRAME_CHUNK2:
      begin
        // Several frames in flight: those now complete and in order (the ACK
        // goes out first, so the host can send on while we decode)
        for Blob in FFrameRx2.HandleChunk(AData, Reply) do
        begin
          if Reply <> nil then
          begin
            Send(Reply);
            Reply := nil;
          end;
          ShowFrame(Blob);
        end;
        if Reply <> nil then
          Send(Reply);
      end;
    PKT_INPUT_ACK:
      FInputTx.HandleAck(AData);
    PKT_AUDIO:
      PlayAudio(AData);
    PKT_MODE:
      if Length(AData) >= 2 then
      begin
        FViewerMode := AData[1];
        // Admin windows already available (elevated or the support service):
        // no Admin rights button, a quiet "Admin" on the info line instead.
        // An older host sends no such byte: keep the button.
        if Length(AData) >= 3 then
          FViewerAdmin := Ord(AData[2] = 1)
        else
          FViewerAdmin := -1;
        FViewer.SetAdminReady(FViewerAdmin);
        case FViewerMode of
          modeControl:
            Caption := ' - you have control';
          modeViewOnly:
            Caption := ' - view only';
        else
          Caption := ' - paused by the other person';
        end;
        ViewerInfo(Copy(Caption, 4, MaxInt));  // the bar's partner line
        if (Length(AData) >= 3) and (AData[2] = 1) then
          Caption := Caption + ' (admin windows available)'
        else if FViewerMode = modeControl then
          Caption := Caption + ' (admin windows not available: ask them to click ' +
            '"Allow admin tasks")';
        if FViewer.Caption <> FViewerCaption + Caption then
          FViewer.Caption := FViewerCaption + Caption;
        // A Windows security prompt on the other PC: tell the helper, since the
        // screen is frozen until the person there answers it
        if (Length(AData) >= 4) and (AData[3] = 2) then
          FViewer.SetNotice('No picture: the other PC is used through Remote ' +
            'Desktop and that Remote Desktop window is closed. Windows draws ' +
            'its screen again when someone connects with Remote Desktop.')
        else if (Length(AData) >= 4) and (AData[3] = 1) then
          FViewer.SetNotice('The other PC is on a Windows security screen (a sign-in '
            + 'or lock screen, or a UAC prompt). Its screen can''t be shown until '
            + 'someone there signs in or answers the prompt.')
        else
          FViewer.SetNotice('');
      end;
  end;
end;

procedure TReachSession.ViewerTimer(Sender: TObject);
var
  Nack: TIdBytes;
begin
  Inc(FViewerTicks);
  if FViewerTicks mod 20 = 0 then  // ~ every 2 s
    DiagLog(Format('viewer heartbeat tick=%d, since last picture=%d ms',
      [FViewerTicks, Integer(TThread.GetTickCount64 - FLastFrameTick)]));
  // Until the first picture arrives, keep asking (the host may still be
  // waiting for its user to answer)
  if not FGotFrame and (FViewerTicks mod 10 = 0) then
    Send(MakePacket(PKT_WANT_FULL));
  // Keep asking for any chunks still missing in the current frame. Without this
  // the viewer only asks when it happens to get the last chunk, so if that one
  // was lost (likely on a big frame, e.g. minimizing a window) it waited and the
  // picture froze for many seconds.
  // Free version: the time left in a free session, once a second on the bar
  if (FViewerTicks mod 10 = 0) and (FClient.FreeSecondsLeft >= 0) then
    ViewerInfo(FInfoMode);
  if FFrameRx.PendingNack(Nack, NackQuietMs) then
    Send(Nack);
  for Nack in FFrameRx2.PendingNacks(NackQuietMs) do
    Send(Nack);
  // Resend input the host has not confirmed yet
  Send(FInputTx.Packet);
end;

procedure TReachSession.ViewerInfo(const AMode: string);
var
  Route: string;
  Left: Integer;
begin
  // Left on the session bar: the other PC's ID, and under it the check
  // number, whether the link is direct or through the server, and the mode
  FInfoMode := AMode;
  if FViewer = nil then
    Exit;
  if FClient.ViaRelay and (FClient.RelaySpeedLimit > 0) then
    // Relay 1.6: free version on both PCs: the relay passes the data on slowly
    Route := 'through the server, limited speed (full speed with Pro)'
  else if FClient.ViaRelay then
    Route := 'through the server'
  else
    Route := 'direct';
  // Free version: a free session shows the time it has left
  Left := FClient.FreeSecondsLeft;
  if Left >= 0 then
    Route := Route + '  ' + #$00B7 + '  ' + Format('free server, %d:%.2d left',
      [Left div 60, Left mod 60]);
  FViewer.SetSessionInfo(FormatReachID(FClient.PartnerID),
    'Check ' + FClient.CheckNumber + '  ' + #$00B7 + '  ' + Route + '  ' + #$00B7 +
    '  ' + AMode + IfThen(FViewerAdmin = 1, '  ' + #$00B7 + '  Admin', ''));
end;

procedure TReachSession.NackTimer(Sender: TObject);
var
  Nack: TIdBytes;
begin
  // No chunk for NackQuietMs while a frame is incomplete: ask now
  if (FFrameRx <> nil) and FFrameRx.PendingNack(Nack, NackQuietMs) then
    Send(Nack);
  if FFrameRx2 <> nil then
    for Nack in FFrameRx2.PendingNacks(NackQuietMs) do
      Send(Nack);
end;

procedure TReachSession.ViewerInput(AKind: Byte; AX, AY: SmallInt; AData: Integer);
begin
  // Only send input when the other person allowed control
  if FViewerMode <> modeControl then
    Exit;
  FInputTx.Add(AKind, AX, AY, AData);
  Send(FInputTx.Packet);
end;

procedure TReachSession.ViewerClosed(Sender: TObject);
begin
  DisconnectLater;
end;

{ Tools: chat, clipboard, files, screens, restart }

procedure TReachSession.ChanTimer(Sender: TObject);
var
  P: TIdBytes;
begin
  try
    // Before the person allows the session the helped PC only acknowledges
    // (the helper's profile); nothing of this PC is shared yet
    if FIsViewer or FAllowed then
      FTools.Tick;
    for P in FChannel.Poll do
      Send(P);
    if not FIsViewer and FAllowed then
      SendAudio;
  except
    // a failed file read or send must not stop the timer
  end;
end;

procedure TReachSession.ShowTools;
begin
  FTools.ShowTools;
end;

function TReachSession.GetRestartAsked: Boolean;
begin
  Result := FTools.RestartAsked;
end;

procedure TReachSession.ViewerChat(Sender: TObject);
begin
  FTools.ShowTools;
end;

procedure TReachSession.ViewerSendFiles(Sender: TObject; const AFiles: TArray<string>);
begin
  // Sent right away; the progress (with Cancel) shows in the tool bar
  FTools.SendFiles(AFiles);
end;

procedure TReachSession.ViewerPickScreen(Sender: TObject; AIndex: Integer);
begin
  FTools.PickMonitor(AIndex);
end;

procedure TReachSession.ViewerRestart(Sender: TObject);
begin
  FTools.RequestRestart;
end;

{ Sign-in screen support (ReachLogon) }

procedure TReachSession.PrepareRestart(const AMsg: TChannelMsg);
begin
  if (FRestartTimer <> nil) and FRestartTimer.Enabled then
    Exit;  // already restarting
  FRestartMsg := AMsg;
  FRestartScript := nil;
  StartTicketWait;
end;

procedure TReachSession.StartTicketWait;
var
  Ini: TIniFile;
  Secret: string;
begin
  FRestartTicketDone := False;
  DiagLog(Format('restart asked: ID kept already %s, sign-in screen support %s',
    [BoolToStr(FClient.IDPinned, True), BoolToStr(Assigned(GSaveRestartTicket), True)]));
  // The helper must find this PC again after the restart, so its ID has to
  // stay the same: when "Keep this ID" is off, turn it on now (the same way
  // the switch does: a secret in Reach.ini; the main window saves the kept ID
  // when the server confirms it, and claims it again after the restart)
  if not FClient.IDPinned and Assigned(GSaveRestartTicket) and not GLogonMode then
    try
      Ini := TIniFile.Create(IncludeTrailingPathDelimiter(
        GetEnvironmentVariable('APPDATA')) + 'Reach\Reach.ini');
      try
        Secret := Ini.ReadString('ID', 'Secret', '');
        if Length(Secret) <> 64 then
        begin
          Secret := BytesToHex(RandomBytes(32));
          Ini.WriteString('ID', 'Secret', Secret);
        end;
      finally
        Ini.Free;
      end;
      FClient.PinID('', Secret);
      DiagLog('restart: keeping this ID so the helper finds it again');
    except
      on E: Exception do
        DiagLog('restart: could not keep the ID: ' + E.Message);
    end;
  // Wait for the server to confirm the kept ID (at most RestartPinWaitMs),
  // then make the ticket and restart once it is delivered
  FRestartAt := TThread.GetTickCount64 + RestartPinWaitMs;
  if FRestartTimer = nil then
    FRestartTimer := NewTimer(100, RestartTimer);
  FRestartTimer.Enabled := True;
end;

procedure TReachSession.MakeRestartTicket;
var
  Ticket: TBytes;
  Sent: Boolean;
begin
  // With a kept ID and the support service, the helper may reconnect at the
  // sign-in screen: a one-time ticket for this helper only, valid 15 minutes.
  // Without them the restart works as before.
  Sent := False;
  if not FClient.IDPinned then
    DiagLog('restart: no kept ID, so no sign-in screen access')
  else if Assigned(GSaveRestartTicket) then
    try
      if Assigned(GPrepareLogon) then
        GPrepareLogon(FClient);
      Ticket := RandomBytes(32);
      if GSaveRestartTicket(BytesToHex(Ticket)) then
      begin
        FChannel.Post(mkRestartTicket, Ticket);
        Sent := True;
        DiagLog('restart ticket made for the sign-in screen');
      end
      else
        DiagLog('no restart ticket: the support service did not take it');
    except
      on E: Exception do
        DiagLog('restart ticket failed: ' + E.Message);
    end;
  // No ticket: still tell the helper that the restart starts now (an empty
  // one), so it closes the session at once instead of showing a still picture
  if not Sent then
    FChannel.Post(mkRestartTicket, nil);
end;

procedure TReachSession.RestartTimer(Sender: TObject);
var
  Start: TProc;
begin
  if not FRestartTicketDone then
  begin
    // Waiting for the kept ID
    if not FClient.IDPinned and (TThread.GetTickCount64 < FRestartAt) then
      Exit;
    if not FClient.IDPinned then
      DiagLog('restart: the server did not confirm the kept ID in time');
    FRestartTicketDone := True;
    MakeRestartTicket;
    FRestartAt := TThread.GetTickCount64 + RestartGraceMs;
    Exit;
  end;
  // Restart once the ticket is delivered (at most RestartGraceMs)
  if (FChannel.Backlog > 0) and (TThread.GetTickCount64 < FRestartAt) then
    Exit;
  FRestartTimer.Enabled := False;
  if Assigned(FRestartScript) then
  begin
    // A script that drops the network: the ticket is out, start it now
    Start := FRestartScript;
    FRestartScript := nil;
    Start();
  end
  else
    FTools.HandleMessage(FRestartMsg);  // restarts Windows
end;

procedure TReachSession.RestartTicketMsg(const AMsg: TChannelMsg);
var
  Stored: TStoredTicket;
begin
  if FIsViewer then
  begin
    // Only after this helper asked for the restart (or a script that does it)
    if not FTools.RestartAsked then
      Exit;
    if Length(AMsg.Data) = 32 then
    begin
      // The other PC restarts: keep its ticket to show when we reconnect
      if GRestartTickets = nil then
        GRestartTickets := TDictionary<string, TStoredTicket>.Create;
      Stored.Ticket := Copy(AMsg.Data);
      Stored.Expires := TThread.GetTickCount64 + TicketKeepMs;
      GRestartTickets.AddOrSetValue(FClient.PartnerID, Stored);
      DiagLog('restart ticket kept for ' + FClient.PartnerID);
    end
    else if Length(AMsg.Data) <> 0 then
      Exit;
    // The restart starts now (an empty ticket says so without one): no still
    // picture of a PC that is shutting down. Say so, then close this session;
    // the main window waits for that PC and connects again by itself.
    if FViewer <> nil then
      FViewer.SetNotice('The other computer is restarting. Reach Out ' +
        'connects again by itself when it is back.');
    if FLeaveTimer = nil then
      FLeaveTimer := NewTimer(RestartLeaveMs, LeaveTimer);
    FLeaveTimer.Enabled := True;
  end
  else if Length(AMsg.Data) = 32 then
  begin
    FTicket := BytesToHex(AMsg.Data);
    if GLogonMode then
      StartConsent;  // decide now instead of waiting
  end;
end;

procedure TReachSession.LeaveTimer(Sender: TObject);
begin
  FLeaveTimer.Enabled := False;
  DiagLog('the other PC restarts: closing this session, waiting for it');
  DisconnectLater;
end;

procedure TReachSession.SendStoredTicket;
var
  Stored: TStoredTicket;
begin
  if (GRestartTickets = nil) or
    not GRestartTickets.TryGetValue(FClient.PartnerID, Stored) then
    Exit;
  if TThread.GetTickCount64 >= Stored.Expires then
  begin
    GRestartTickets.Remove(FClient.PartnerID);
    Exit;
  end;
  FChannel.Post(mkRestartTicket, Stored.Ticket);
  DiagLog('restart ticket shown to ' + FClient.PartnerID);
end;

procedure TReachSession.SendCtrlAltDel;
begin
  if Assigned(GSendSas) and GSendSas() then
    DiagLog('Ctrl+Alt+Del sent (Ctrl+Alt+End from the helper)')
  else
    DiagLog('Ctrl+Alt+Del not possible here (no support service, or ' +
      'Windows does not allow software Ctrl+Alt+Del)');
end;

procedure TReachSession.SendLogonHandover;
begin
  if not FIsViewer then
    FChannel.Post(mkLogonHandover, nil);
end;

function TReachSession.Backlog: Integer;
begin
  Result := FChannel.Backlog;
end;

procedure TReachSession.SendProbe(const ARequest: string);
begin
  if FIsViewer then
    FChannel.PostText(mkProbe, ARequest);
end;

function TReachSession.IsViewer: Boolean;
begin
  Result := FIsViewer;
end;

function TReachSession.PartnerLabel: string;
begin
  Result := FormatReachID(FClient.PartnerID);
end;

procedure TReachSession.ProbeMsg(const AMsg: TChannelMsg);
var
  Text, Id: string;
  CanAct: Boolean;
  G: ISessionGuard;
begin
  FProbeIn := FProbeIn + AMsg.Data;
  if AMsg.More then
    Exit;
  Text := TEncoding.UTF8.GetString(FProbeIn);
  FProbeIn := nil;
  if FIsViewer then
  begin
    if (AMsg.Kind = mkProbeResult) and Assigned(FOnProbeResult) then
      FOnProbeResult(Self, Text);
    Exit;
  end;
  if AMsg.Kind <> mkProbe then
    Exit;
  // Helped PC: gather in the background, answer on the main thread
  Id := Copy(Text, 1, Pos(#9, Text + #9) - 1);
  if GLogonMode then
  begin
    FChannel.PostText(mkProbeResult, Id + #9'error'#9'ERR'#9 +
      'IT checks are not available at the Windows sign-in screen.');
    Exit;
  end;
  if CurrentMode = modePaused then
  begin
    FChannel.PostText(mkProbeResult, Id + #9'error'#9'ERR'#9 +
      'The person paused the session.');
    Exit;
  end;
  if not Assigned(GProbeRun) then
  begin
    FChannel.PostText(mkProbeResult, Id + #9'error'#9'ERR'#9 +
      'IT checks are not part of this Reach Out (they come with Reach Out Pro).');
    Exit;
  end;
  CanAct := CurrentMode = modeControl;
  DiagLog('IT check: ' + StringReplace(Text, #9, ' ', [rfReplaceAll]));
  G := FGuard;
  TThread.CreateAnonymousThread(
    procedure
    var
      Answer: string;
    begin
      try
        Answer := GProbeRun(Text, CanAct);
      except
        on E: Exception do
          Answer := Id + #9'error'#9'ERR'#9 + E.Message;
      end;
      TThread.Queue(nil,
        procedure
        begin
          if G.IsAlive and (Answer <> '') then
            FChannel.PostText(mkProbeResult, Answer);
        end);
    end).Start;
end;

{ IT scripts (ReachScripts runs them on the helped PC) }

procedure TReachSession.SendScript(const AId: string; AAdmin, AReconnect: Boolean;
  const AName, AText: string);
const
  RunAs: array[Boolean] of string = ('user', 'admin');
begin
  if FIsViewer then
    FChannel.PostText(mkScript, AId + #9 + RunAs[AAdmin] + #9 +
      IntToStr(Ord(AReconnect)) + #9 + StringReplace(AName, #9, ' ',
      [rfReplaceAll]) + #10 + AText);
end;

procedure TReachSession.StopRemoteScript(const AId: string);
begin
  if FIsViewer then
    FChannel.PostText(mkScriptStop, AId);
end;

procedure TReachSession.ScriptMsg(const AMsg: TChannelMsg);
var
  Text, Head, Body, Id: string;
  Parts: TArray<string>;
  Admin, Reconnect: Boolean;
  P: Integer;
  G: ISessionGuard;
  Output: TScriptOutputProc;
  Start: TProc;
begin
  if AMsg.Kind = mkScriptStop then
  begin
    if not FIsViewer and Assigned(GScriptStop) then
      GScriptStop(TEncoding.UTF8.GetString(AMsg.Data));
    Exit;
  end;
  FScriptIn := FScriptIn + AMsg.Data;
  if AMsg.More then
    Exit;
  Text := TEncoding.UTF8.GetString(FScriptIn);
  FScriptIn := nil;
  if FIsViewer then
  begin
    if AMsg.Kind <> mkScriptOut then
      Exit;
    Parts := Text.Split([#9], 3);
    if Length(Parts) < 2 then
      Exit;
    if Parts[1] = 'reconnect' then
    begin
      // The helped PC loses the network now: connect again afterwards
      FScriptReconnect := True;
      FTools.MarkRestartAsked;
    end;
    if Assigned(FOnScriptOutput) then
      if Length(Parts) = 3 then
        FOnScriptOutput(Self, Parts[0], Parts[1], Parts[2])
      else
        FOnScriptOutput(Self, Parts[0], Parts[1], '');
    Exit;
  end;
  if AMsg.Kind <> mkScript then
    Exit;
  // Helped PC
  P := Pos(#10, Text);
  if P = 0 then
    Exit;
  Head := Copy(Text, 1, P - 1);
  Body := Copy(Text, P + 1, MaxInt);
  Parts := Head.Split([#9], 4);
  if Length(Parts) < 4 then
    Exit;
  Id := Parts[0];
  Admin := Parts[1] = 'admin';
  Reconnect := Parts[2] = '1';
  if GLogonMode then
  begin
    FChannel.PostText(mkScriptOut, Id + #9'err'#9 +
      'Scripts are not available at the Windows sign-in screen.');
    Exit;
  end;
  if not Assigned(GScriptStart) then
  begin
    FChannel.PostText(mkScriptOut, Id + #9'err'#9 +
      'Scripts are not part of this Reach Out (they come with Reach Out Pro).');
    Exit;
  end;
  if CurrentMode <> modeControl then
  begin
    FChannel.PostText(mkScriptOut, Id + #9'err'#9 +
      'A script needs full control. The person allowed view only, or paused the session.');
    Exit;
  end;
  DiagLog('script started by the helper: ' + Parts[3] + IfThen(Admin, ' (admin)', ''));
  G := FGuard;
  Output :=
    procedure(const AKind, AText: string)
    begin
      if G.IsAlive then
        FChannel.PostText(mkScriptOut, Id + #9 + AKind + #9 + AText);
    end;
  Start :=
    procedure
    begin
      if not G.IsAlive then
        Exit;
      if Reconnect then
        FChannel.PostText(mkScriptOut, Id + #9'reconnect'#9);
      GScriptStart(Id, Admin, Body, Output);
    end;
  FChannel.PostText(mkScriptOut, Id + #9'start'#9 + Parts[3]);
  if Reconnect then
  begin
    // The connection drops: like a restart, first keep this PC's ID and give
    // the helper a ticket so it gets back in without asking the person again
    if (FRestartTimer <> nil) and FRestartTimer.Enabled then
    begin
      FChannel.PostText(mkScriptOut, Id + #9'err'#9 +
        'Busy with a restart or another network script.');
      Exit;
    end;
    FRestartScript := Start;
    StartTicketWait;
  end
  else
    Start();
end;

procedure TReachSession.ToolsMonitors(Sender: TObject);
begin
  FViewer.SetScreens(Length(FTools.Monitors), FTools.PrimaryMonitor);
end;

procedure TReachSession.ToolsPickMonitor(Sender: TObject; const AArea: TRect);
begin
  // The helper picked another screen: share that one from now on
  FTxLock.Enter;
  try
    if FFrameTx.InFlight then
      FFrameTx.Cancel;
  finally
    FTxLock.Leave;
  end;
  FCapturer.SetArea(AArea);
  FWantFull := True;
end;

initialization

finalization
  GRestartTickets.Free;

end.
