unit ReachBook;

{ Synced address book: the helper's saved PCs (IDs and their names), kept the
  same on all of the helper's own PCs through the relay.

  The PCs share a sync code (64 hex digits). A PC joins with a short pairing
  code (XXXX-XXXX, valid 10 minutes) that carries the sync code through the
  relay encrypted with a key made from the short code (BOOKPAIR), or with the
  long code itself (older versions). The key and the relay's name for the
  short code both come from one slow PBKDF2 of it, so not even whoever runs
  the relay can find the code by trying them all while it is valid. The book
  is encrypted here with a key made from the sync code (AES-256-GCM); the
  relay files it under a different hash of the code, so the relay can neither
  read the book nor work out the key.

  Merging, not "the newest wins": per saved PC this PC remembers when it was
  last added or helped again (to keep the newest first) and when its name was
  last changed, plus a tombstone for every PC that was forgotten (kept 30
  days). A book that arrives is merged with this PC's own list: the PCs of
  both sides, each name from the side that changed it last, forgotten PCs
  left out unless they were used again later. When the merge differs from
  what the relay has, it goes back up, so every PC ends up with the same list.

  Book text, one line each (older Reach Out versions read only the first kind
  and skip the others):
    <rawid>=<name>            a saved PC
    @<rawid>=<used>,<named>   its stamps (milliseconds since 1970, UTC)
    ~<rawid>=<forgotten>      a forgotten PC
  This PC's own bookkeeping (stamps, tombstones, and whether the relay has
  confirmed this PC's last change) is kept in %APPDATA%\Reach\BookSync.txt;
  the sync code and the version in Reach.ini [Book] Secret and Stamp. The
  code is written there encrypted for the Windows user (DPAPI), like the
  license key, because it opens the synced list.
  Wire format (BOOKPUT / BOOKGET / BOOKPAIR, in parts of at most 900 base64
  characters): see Reach Relay\PROTOCOL.md. }

interface

uses
  System.SysUtils, System.Classes, System.Generics.Collections, ReachNet;

type
  TBookEvent = procedure(Sender: TObject; ALines: TStrings; AStamp: Int64) of object;
  TBookTextEvent = procedure(Sender: TObject; const AText: string) of object;

  /// Where pairing with another PC stands: offering a code (Add another PC)
  /// or joining with one (Join with a code).
  TBookPairState = (bpNone, bpOffering, bpOffered, bpJoining, bpJoined, bpFailed);

  /// What this PC knows about one saved PC.
  TBookEntry = record
    Name: string;
    Used: Int64;    // added or helped again (ms since 1970, UTC)
    Named: Int64;   // name last changed (0 = never named here)
  end;

  TBookSync = class
  private
    FClient: TReachClient;      // not owned
    FSecret: string;            // the sync code; '' = sync is off
    FStamp: Int64;              // version of the book we have
    FIniFile: string;           // Reach.ini: [Book] Secret and Stamp
    FStateFile: string;         // BookSync.txt: stamps and forgotten PCs
    FStateBook: string;         // the book BookSync.txt belongs to (a short hash)
    FImport: Boolean;           // a new book: take the list over as it is
    FLocal: TStrings;           // the main window's list, "rawid=name"; not owned
    FKnown: TDictionary<string, TBookEntry>;  // the list as last seen, by raw ID
    FOrder: TStringList;        // the raw IDs of FKnown, newest first
    FGone: TDictionary<string, Int64>;        // forgotten raw ID -> when
    // Download in progress
    FInStamp: Int64;
    FInParts: TArray<string>;
    FFetchCmd: string;          // BOOKGET waiting for its answer ('' = none)
    FFetchNext: UInt64;         // ask again at this tick
    FFetchTries: Integer;
    FLegacyAsked: Boolean;      // looked under the old name (books of older builds)
    FLegacyPending: Boolean;    // that answer is still to come
    FNewFormat: Boolean;        // this book lives under the new name: never look
                                // under the old one (that would show the code)
    FNextPoll: UInt64;          // next regular look for changes from the other PCs
    FFastPollUntil: UInt64;     // look more often until then (just paired a PC)
    FQuietUntil: UInt64;        // just switched codes (or names): answers to an
                                // earlier question may still come in until then;
                                // they are ignored and the next question waits
    FPending: Boolean;          // the relay may not have this PC's list: a change
                                // it has not confirmed, or a damaged list. The
                                // next book from the relay is then merged even
                                // when it is not newer (kept in BookSync.txt)
    // Upload in progress
    FOutStamp: Int64;
    FOutParts: TArray<string>;
    FOutAcked: TArray<Boolean>;
    FOutUntil: UInt64;          // give up resending after this tick
    FOutNext: UInt64;           // next resend of unacknowledged parts
    FUploadRetryAt: UInt64;     // an upload got no answer: try again then (0 = no)
    // For the windows
    FLastSync: TDateTime;
    FLastError: string;
    FRefused: Boolean;          // the server syncs only with a paid license
    FLastStatus: string;
    // Pairing
    FPairState: TBookPairState;
    FPairCode: string;          // XXXX-XXXX while offering
    FPairID: string;            // the relay's name for the code (32 hex)
    FPairKey: TBytes;
    FPairBlob: string;          // the encrypted sync code, base64
    FPairUntil: UInt64;         // offer or lookup ends at this tick
    FPairNext: UInt64;          // next resend
    FPairTries: Integer;
    FPairMessage: string;
    FOnBook: TBookEvent;
    FOnUploaded: TNotifyEvent;
    FOnEmpty: TNotifyEvent;
    FOnRefused: TNotifyEvent;
    FOnPaired: TNotifyEvent;
    FOnPairFailed: TBookTextEvent;
    FOnStatus: TNotifyEvent;
    function Key: TBytes;
    function WireSecret: string;
    function CanSend: Boolean;
    function PollInterval: UInt64;
    function NextStamp: Int64;
    function Encode(ALines: TStrings): string;
    function Decode(const AText: string; ALines: TStrings): Boolean;
    procedure BuildBookLines(ALines: TStrings);
    function EncodeState: string;
    procedure SendState(AStamp: Int64);
    procedure SendParts(AOnlyMissing: Boolean);
    procedure StartFetch(const ACommand: string);
    procedure SendFetch;
    /// Notes what the helper did on this PC since the list was last seen.
    /// True when the list looks damaged (see DamagedMinGone).
    function TrackLocal(AList: TStrings; ARecordGone: Boolean): Boolean;
    procedure TakeBook(ALines: TStrings; AStamp: Int64; AForceUpload: Boolean);
    procedure LoadState;
    procedure SaveState;
    procedure SaveIni;
    function IniNewName: string;
    procedure MarkNewFormat;
    procedure SetError(const AText: string);
    procedure NotifyStatus;
    procedure SendPairCommand;
    procedure PairFail(const AText: string);
    procedure PairReply(const AParts: TArray<string>);
    function OpenPairBlob(const ABlob: string; out ASecret: string): Boolean;
    procedure JoinBook(const ASecret: string);
    procedure BookReply(Sender: TObject; const AText: string);
  public
    constructor Create(AClient: TReachClient);
    destructor Destroy; override;
    /// Turns sync on with this code (or off with ''). AStamp is the version of
    /// the book this PC has now (saved in Reach.ini).
    procedure SetSecret(const ASecret: string; AStamp: Int64);
    /// The main window's list of saved PCs ("rawid=name", newest first; not
    /// owned). A book that arrives is merged with it before OnBook fires.
    procedure SetLocal(AList: TStrings);
    /// Asks the relay for the book; a newer one arrives (merged) in OnBook.
    procedure Fetch;
    /// Uploads ALines ("rawid=name" per line) as a new version; returns its stamp.
    function Upload(ALines: TStrings): Int64;
    /// Call about once a second: resends, retries and the regular look for
    /// changes made on the other PCs.
    procedure Tick;
    /// Turns sync on with a new sync code (saved in Reach.ini).
    procedure TurnOn;
    /// Turns sync off on this PC (the list itself stays).
    procedure TurnOff;
    /// Joins the book of this long sync code (older versions copy it by hand).
    /// AFresh: the code was just made on this PC (never used by an older
    /// version), so it is never looked up under its old name, which would show
    /// the code to the relay. False when it is not a sync code.
    function UseSecret(const ASecret: string; AFresh: Boolean = False): Boolean;
    /// Offers this PC's sync code to another PC: turns sync on if needed and
    /// returns a code 'XXXX-XXXX' to type there, valid 10 minutes. False (with
    /// the reason in PairMessage) when it cannot start.
    function StartPairing(out ACode: string): Boolean;
    /// Joins the book of the PC that shows ACode. The result comes in OnPaired
    /// or OnPairFailed (and PairState / PairMessage).
    procedure JoinWithCode(const ACode: string);
    /// Stops showing a code or waiting for one.
    procedure CancelPairing;
    /// Seconds the code shown is still valid (0 = none).
    function PairSecondsLeft: Integer;
    /// One line for the window, e.g. 'Sync is on. Last synced 12:04, 14 PCs.'
    function StatusText: string;
    function IsOn: Boolean;
    /// Number of saved PCs.
    function Count: Integer;
    property Secret: string read FSecret;
    property Stamp: Int64 read FStamp;
    /// Last time the relay answered about the book (0 = not yet).
    property LastSync: TDateTime read FLastSync;
    /// Why the last sync did not work ('' = it did).
    property LastError: string read FLastError;
    /// The server syncs only with a paid (Pro) license.
    property Refused: Boolean read FRefused;
    property PairState: TBookPairState read FPairState;
    property PairCode: string read FPairCode;
    property PairMessage: string read FPairMessage;
    /// Where [Book] Secret and Stamp are saved (default %APPDATA%\Reach\Reach.ini).
    property IniFile: string read FIniFile write FIniFile;
    /// A newer book came from the relay, already merged with this PC's list:
    /// take it over and save AStamp.
    property OnBook: TBookEvent read FOnBook write FOnBook;
    /// The relay stored our upload.
    property OnUploaded: TNotifyEvent read FOnUploaded write FOnUploaded;
    /// The relay has no book for this code yet (upload ours to start it).
    property OnEmpty: TNotifyEvent read FOnEmpty write FOnEmpty;
    /// The server only syncs for a paid license (fires once until it works again).
    property OnRefused: TNotifyEvent read FOnRefused write FOnRefused;
    /// JoinWithCode worked: this PC now syncs with the other one.
    property OnPaired: TNotifyEvent read FOnPaired write FOnPaired;
    /// Pairing did not work; AText says why in plain words.
    property OnPairFailed: TBookTextEvent read FOnPairFailed write FOnPairFailed;
    /// StatusText (or the pairing state) changed.
    property OnStatus: TNotifyEvent read FOnStatus write FOnStatus;
  end;

/// A new random sync code.
function NewBookSecret: string;
/// True for a well-formed sync code (64 hex digits).
function IsBookSecret(const AText: string): Boolean;
/// A stamp for a new version: milliseconds since 1970 (UTC).
function NewBookStamp: Int64;
/// A pairing code as typed ('abcd-efgh', 'ABCD EFGH') as 8 capitals, or ''
/// when it is not a valid code.
function NormalizePairCode(const AText: string): string;
/// The sync code as Reach.ini keeps it: encrypted for this Windows user
/// (DPAPI, "dpapi:" + base64). '' stays ''.
function ProtectBookSecret(const ASecret: string): string;
/// The sync code from Reach.ini: "dpapi:..." decrypted, or the plain code an
/// older version saved; '' when it cannot be read (another user or PC).
function UnprotectBookSecret(const AStored: string): string;

implementation

uses
  Winapi.Windows, System.ZLib, System.NetEncoding, System.DateUtils, System.Math,
  System.IniFiles, ReachCrypto;

const
  PartChars = 900;          // base64 characters per BOOKPUT part
  MaxParts = 16;
  ResendMs = 2000;
  UploadGiveUpMs = 30000;
  UploadRetryMs = 60000;    // an upload got no answer: try again after this
  FetchRetryMs = 8000;      // a BOOKGET got no answer: ask again after this
  FetchMaxTries = 4;
  WaitConnectMs = 3000;     // not connected: look again after this
  PollMs = 5 * 60 * 1000;   // regular look for changes from the other PCs
  FastPollMs = 15000;       // ... while another PC is being paired
  RateBackoffMs = 10000;    // the relay said ERR BOOK_RATE
  NonceSize = 12;
  TagSize = 16;
  GoneDays = 30;            // how long a forgotten PC is remembered as forgotten
  MaxEntries = 200;         // saved PCs in one book
  MaxGone = 300;            // forgotten PCs in one book
  MaxNameChars = 80;
  PairAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  // no 0/O, 1/I: easy to read out
  PairValidMs = 10 * 60 * 1000;
  PairResendMs = 4000;
  PairMaxTries = 5;
  JoinResendMs = 6000;      // a GET is answered once only: wait well before asking again
  JoinMaxTries = 3;
  JoinGiveUpMs = 30000;
  PairIterations = 100000;
  SwitchQuietMs = 2000;     // after a change of code: late answers about the old one
  LegacyQuietMs = 1500;     // before looking under the old name (see BookReply)
  // A list that lost at least this many PCs, and more than a quarter, at once
  // while none was added or helped again is damaged, not edited (the helper
  // forgets one PC at a time)
  DamagedMinGone = 4;
  // The sync code in Reach.ini (DPAPI, as ReachKeyStore does for the license)
  DpapiPrefix = 'dpapi:';
  CRYPTPROTECT_UI_FORBIDDEN = $1;

type
  TDataBlob = record
    cbData: DWORD;
    pbData: PByte;
  end;
  PDataBlob = ^TDataBlob;

function CryptProtectData(pDataIn: PDataBlob; szDataDescr: PWideChar;
  pOptionalEntropy: PDataBlob; pvReserved: Pointer; pPromptStruct: Pointer;
  dwFlags: DWORD; pDataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptProtectData';
function CryptUnprotectData(pDataIn: PDataBlob; ppszDataDescr: Pointer;
  pOptionalEntropy: PDataBlob; pvReserved: Pointer; pPromptStruct: Pointer;
  dwFlags: DWORD; pDataOut: PDataBlob): BOOL; stdcall;
  external 'crypt32.dll' name 'CryptUnprotectData';

function Ticks: UInt64;
begin
  Result := TThread.GetTickCount64;
end;

function NewBookSecret: string;
begin
  Result := LowerCase(BytesToHex(RandomBytes(32)));
end;

function IsBookSecret(const AText: string): Boolean;
var
  C: Char;
begin
  Result := Length(AText) = 64;
  if Result then
    for C in AText do
      if not CharInSet(C, ['0'..'9', 'a'..'f', 'A'..'F']) then
        Exit(False);
end;

function NewBookStamp: Int64;
begin
  Result := MilliSecondsBetween(TTimeZone.Local.ToUniversalTime(Now), UnixDateDelta);
end;

function NormalizePairCode(const AText: string): string;
var
  C: Char;
begin
  Result := '';
  for C in UpperCase(AText) do
    if Pos(C, PairAlphabet) > 0 then
      Result := Result + C
    else if not CharInSet(C, [' ', '-', #9]) then
      Exit('');  // a character no code has
  if Length(Result) <> 8 then
    Result := '';
end;

function Base64NoBreaks: TBase64Encoding;
begin
  // The default TNetEncoding.Base64 breaks lines every 76 characters; the relay
  // wants one unbroken string per part
  Result := TBase64Encoding.Create(0);
end;

/// Ties the encrypted sync code to Reach Out: another program of the same
/// Windows user that does not know this cannot simply decrypt it.
function SecretEntropy: TBytes;
begin
  Result := TEncoding.UTF8.GetBytes('Reach Out sync code v1');
end;

function ProtectBookSecret(const ASecret: string): string;
var
  InB, OutB, Ent: TDataBlob;
  Plain, Cipher, Entropy: TBytes;
  B64: TBase64Encoding;
begin
  Result := '';
  if ASecret = '' then
    Exit;
  Plain := TEncoding.UTF8.GetBytes(ASecret);
  Entropy := SecretEntropy;
  InB.cbData := Length(Plain);
  InB.pbData := @Plain[0];
  Ent.cbData := Length(Entropy);
  Ent.pbData := @Entropy[0];
  OutB.cbData := 0;
  OutB.pbData := nil;
  if not CryptProtectData(@InB, nil, @Ent, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, @OutB) or
     (OutB.pbData = nil) then
    Exit(ASecret);  // DPAPI not available: readable, as older versions kept it
  try
    SetLength(Cipher, OutB.cbData);
    if OutB.cbData > 0 then
      Move(OutB.pbData^, Cipher[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  B64 := Base64NoBreaks;
  try
    Result := DpapiPrefix + B64.EncodeBytesToString(Cipher);
  finally
    B64.Free;
  end;
end;

function UnprotectBookSecret(const AStored: string): string;
var
  Raw: string;
  InB, OutB, Ent: TDataBlob;
  Cipher, Plain, Entropy: TBytes;
  B64: TBase64Encoding;
begin
  Result := '';
  Raw := Trim(AStored);
  if not Raw.StartsWith(DpapiPrefix, True) then
    Exit(Raw);  // plain text from an older Reach Out (or nothing)
  try
    B64 := Base64NoBreaks;
    try
      Cipher := B64.DecodeStringToBytes(Copy(Raw, Length(DpapiPrefix) + 1, MaxInt));
    finally
      B64.Free;
    end;
  except
    Exit;  // damaged: as if there were no code
  end;
  if Length(Cipher) = 0 then
    Exit;
  Entropy := SecretEntropy;
  InB.cbData := Length(Cipher);
  InB.pbData := @Cipher[0];
  Ent.cbData := Length(Entropy);
  Ent.pbData := @Entropy[0];
  OutB.cbData := 0;
  OutB.pbData := nil;
  // Fails for another Windows user or on another PC (a copied profile)
  if not CryptUnprotectData(@InB, nil, @Ent, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, @OutB) or
     (OutB.pbData = nil) then
    Exit;
  try
    SetLength(Plain, OutB.cbData);
    if OutB.cbData > 0 then
      Move(OutB.pbData^, Plain[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  Result := Trim(TEncoding.UTF8.GetString(Plain));
end;

/// A saved PC's ID as the main window keeps it: 9 digits.
function IsRawID(const AText: string): Boolean;
var
  C: Char;
begin
  Result := Length(AText) = 9;
  if Result then
    for C in AText do
      if not CharInSet(C, ['0'..'9']) then
        Exit(False);
end;

/// A name as it can be kept in a "rawid=name" line.
function CleanName(const AText: string): string;
var
  I: Integer;
begin
  Result := AText;
  for I := 1 to Length(Result) do
    if (Result[I] < ' ') or (Result[I] = '=') then
      Result[I] := ' ';
  Result := Trim(Result);
  if Length(Result) > MaxNameChars then
    Result := Trim(Copy(Result, 1, MaxNameChars));
end;

/// The key that carries the sync code from one PC to the other (AKey) and the
/// relay's name for the code (AID, 32 hex), from one slow PBKDF2 of the code:
/// bytes 0-31 are the key (the same as a 32-byte PBKDF2), bytes 32-47 the
/// name. Every 32-byte block of PBKDF2 costs the full count of iterations, so
/// neither can be found quickly by trying all 2^40 codes - not even by
/// whoever runs the relay and sees the names. (A fast hash as the name would
/// give the code away within minutes, and with it the sync code.)
procedure PairKeys(const ACode: string; out AKey: TBytes; out AID: string);
var
  K: TBytes;
begin
  K := Pbkdf2Sha256(ACode, TextBytes('reach-book-pair'), PairIterations, 48);
  AKey := Copy(K, 0, 32);
  AID := BytesToHex(Copy(K, 32, 16));
end;

/// A short name for the book BookSync.txt belongs to ('' = sync off).
function BookTag(const ASecret: string): string;
begin
  if ASecret = '' then
    Result := ''
  else
    Result := Copy(BytesToHex(Sha256(TextBytes('ReachBookState:' + ASecret))), 1, 16);
end;

/// Drops the oldest tombstones until at most AMax are left.
procedure TrimGone(AGone: TDictionary<string, Int64>; AMax: Integer);
var
  Pair: TPair<string, Int64>;
  OldestID: string;
  Oldest: Int64;
begin
  if AMax < 0 then
    AMax := 0;
  while AGone.Count > AMax do
  begin
    OldestID := '';
    Oldest := High(Int64);
    for Pair in AGone do
      if (OldestID = '') or (Pair.Value < Oldest) then
      begin
        Oldest := Pair.Value;
        OldestID := Pair.Key;
      end;
    if OldestID = '' then
      Break;
    AGone.Remove(OldestID);
  end;
end;

/// Reads a book's lines: the saved PCs (in their order), their stamps and the
/// forgotten PCs. Lines it does not know are skipped (newer versions).
procedure ParseBook(ALines: TStrings; AEntries: TDictionary<string, TBookEntry>;
  AGone: TDictionary<string, Int64>; AOrder: TStrings);
var
  I, P, C: Integer;
  Line, Head, Value, ID: string;
  E: TBookEntry;
  G, Old: Int64;
begin
  // First the saved PCs and the forgotten ones...
  for I := 0 to ALines.Count - 1 do
  begin
    Line := ALines[I];
    P := Pos('=', Line);
    if P < 2 then
      Continue;
    Head := Trim(Copy(Line, 1, P - 1));
    Value := Copy(Line, P + 1, MaxInt);
    if Head = '' then
      Continue;
    if Head[1] = '~' then
    begin
      ID := Copy(Head, 2, MaxInt);
      G := StrToInt64Def(Trim(Value), 0);
      if IsRawID(ID) and (G > 0) and
         (not AGone.TryGetValue(ID, Old) or (Old < G)) then
        AGone.AddOrSetValue(ID, G);
    end
    else if IsRawID(Head) and not AEntries.ContainsKey(Head) then
    begin
      E.Name := CleanName(Value);
      E.Used := 0;
      E.Named := 0;
      AEntries.Add(Head, E);
      AOrder.Add(Head);
    end;
  end;
  // ...then their stamps (a book of an older version has none: 0)
  for I := 0 to ALines.Count - 1 do
  begin
    Line := ALines[I];
    if (Line = '') or (Line[1] <> '@') then
      Continue;
    P := Pos('=', Line);
    if P < 3 then
      Continue;
    ID := Copy(Line, 2, P - 2);
    if not AEntries.TryGetValue(ID, E) then
      Continue;
    Value := Copy(Line, P + 1, MaxInt);
    C := Pos(',', Value);
    if C = 0 then
      Continue;
    E.Used := Max(Int64(0), StrToInt64Def(Copy(Value, 1, C - 1), 0));
    E.Named := Max(Int64(0), StrToInt64Def(Copy(Value, C + 1, MaxInt), 0));
    AEntries[ID] := E;
  end;
end;

/// The same text for the same content, whatever the order: to see whether a
/// merge changed anything.
function CanonicalText(AEntries: TDictionary<string, TBookEntry>;
  AGone: TDictionary<string, Int64>): string;
var
  L: TStringList;
  E: TPair<string, TBookEntry>;
  G: TPair<string, Int64>;
begin
  L := TStringList.Create;
  try
    for E in AEntries do
      L.Add(Format('%s=%s'#9'%d'#9'%d', [E.Key, E.Value.Name, E.Value.Used,
        E.Value.Named]));
    for G in AGone do
      L.Add(Format('~%s=%d', [G.Key, G.Value]));
    L.Sort;
    Result := L.Text;
  finally
    L.Free;
  end;
end;

{ TBookSync }

constructor TBookSync.Create(AClient: TReachClient);
var
  Dir: string;
begin
  inherited Create;
  FClient := AClient;
  FKnown := TDictionary<string, TBookEntry>.Create;
  FGone := TDictionary<string, Int64>.Create;
  FOrder := TStringList.Create;
  Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('APPDATA')) + 'Reach\';
  FIniFile := Dir + 'Reach.ini';
  FStateFile := Dir + 'BookSync.txt';
  LoadState;
  FNextPoll := Ticks + PollMs;
  if FClient <> nil then
    FClient.OnBook := BookReply;
end;

destructor TBookSync.Destroy;
begin
  if FClient <> nil then
    FClient.OnBook := nil;
  FKnown.Free;
  FGone.Free;
  FOrder.Free;
  inherited;
end;

function TBookSync.Key: TBytes;
begin
  Result := Sha256(TextBytes('ReachBook:' + FSecret));
end;

function TBookSync.WireSecret: string;
begin
  // What the relay files the book under. Not the sync code itself: the key
  // above is made from the code, so the relay must never see the code
  Result := LowerCase(BytesToHex(Sha256(TextBytes('ReachBookID:' + FSecret))));
end;

function TBookSync.CanSend: Boolean;
begin
  // Only once the relay has our license: before that it would take us for a
  // free PC and refuse the book (ERR BOOK_PRO) on a server that syncs for Pro
  Result := (FClient <> nil) and FClient.RelaySecure and FClient.Licensed;
end;

function TBookSync.PollInterval: UInt64;
begin
  if FFastPollUntil > Ticks then
    Result := FastPollMs
  else
    Result := PollMs;
end;

function TBookSync.NextStamp: Int64;
begin
  Result := NewBookStamp;
  if Result <= FStamp then
    Result := FStamp + 1;
end;

function TBookSync.IsOn: Boolean;
begin
  Result := FSecret <> '';
end;

function TBookSync.Count: Integer;
begin
  if FLocal <> nil then
    Result := FLocal.Count
  else
    Result := FKnown.Count;
end;

procedure TBookSync.SetLocal(AList: TStrings);
begin
  // Compared with what was known only at the next fetch or upload: by then the
  // sync code is set, so a PC forgotten while Reach Out was closed counts
  FLocal := AList;
end;

procedure TBookSync.SetSecret(const ASecret: string; AStamp: Int64);
var
  NewSecret, Tag: string;
begin
  NewSecret := LowerCase(Trim(ASecret));
  if not IsBookSecret(NewSecret) then
    NewSecret := '';
  Tag := BookTag(NewSecret);
  if Tag <> FStateBook then
  begin
    // Another book (or none): what was known and forgotten before belongs to
    // the old one. This PC's list is taken over as it is.
    FKnown.Clear;
    FOrder.Clear;
    FGone.Clear;
    FStateBook := Tag;
    FImport := True;
    // (the first fetch takes whatever the relay has for it: version 0)
    FPending := False;
    TrackLocal(FLocal, False);
    SaveState;
  end;
  // Another code: answers to questions about the old one may still be on
  // their way and must not count for the new one
  if NewSecret <> FSecret then
    FQuietUntil := Ticks + SwitchQuietMs;
  FSecret := NewSecret;
  FStamp := AStamp;
  FInParts := nil;
  FOutParts := nil;
  FOutAcked := nil;
  FOutStamp := 0;  // a late "stored" about the old code matches nothing
  FFetchCmd := '';
  FLegacyAsked := False;
  FLegacyPending := False;
  // Already moved to the new name (marked in Reach.ini for this very code)?
  FNewFormat := (NewSecret <> '') and (IniNewName = Tag);
  FUploadRetryAt := 0;
  FRefused := False;
  FLastError := '';
  FLastSync := 0;
  FNextPoll := Ticks + PollMs;
  NotifyStatus;
end;

procedure TBookSync.SaveIni;
var
  Ini: TIniFile;
begin
  if FIniFile = '' then
    Exit;
  try
    ForceDirectories(ExtractFilePath(FIniFile));
    Ini := TIniFile.Create(FIniFile);
    try
      // Encrypted for this Windows user: the code opens the synced list
      Ini.WriteString('Book', 'Secret', ProtectBookSecret(FSecret));
      Ini.WriteString('Book', 'Stamp', IntToStr(FStamp));
      // Which code's book lives under the new name (see FNewFormat)
      if FNewFormat then
        Ini.WriteString('Book', 'NewName', BookTag(FSecret))
      else
        Ini.WriteString('Book', 'NewName', '');
    finally
      Ini.Free;
    end;
  except
    // A read-only profile: sync still works until Reach Out closes
  end;
end;

function TBookSync.IniNewName: string;
var
  Ini: TIniFile;
begin
  Result := '';
  if (FIniFile = '') or not FileExists(FIniFile) then
    Exit;
  try
    Ini := TIniFile.Create(FIniFile);
    try
      Result := Ini.ReadString('Book', 'NewName', '');
    finally
      Ini.Free;
    end;
  except
    Result := '';
  end;
end;

procedure TBookSync.MarkNewFormat;
begin
  if FNewFormat or (FSecret = '') then
    Exit;
  FNewFormat := True;
  SaveIni;
end;

procedure TBookSync.LoadState;
var
  L: TStringList;
  I, C1, C2: Integer;
  Line, ID, Value: string;
  E: TBookEntry;
  G: Int64;
begin
  FKnown.Clear;
  FOrder.Clear;
  FGone.Clear;
  FStateBook := '';
  FImport := True;
  FPending := False;
  if (FStateFile = '') or not FileExists(FStateFile) then
    Exit;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(FStateFile, TEncoding.UTF8);
    except
      Exit;  // unreadable: start afresh, the list itself is in Reach.ini
    end;
    for I := 0 to L.Count - 1 do
    begin
      Line := L[I];
      if Line.StartsWith('book=') then
        FStateBook := Trim(Copy(Line, 6, MaxInt))
      else if Line.StartsWith('pending=') then
        FPending := Trim(Copy(Line, 9, MaxInt)) = '1'
      else if (Length(Line) > 11) and (Line[1] = '@') and (Line[11] = '=') then
      begin
        // @<rawid>=<used>,<named>,<name>
        ID := Copy(Line, 2, 9);
        Value := Copy(Line, 12, MaxInt);
        C1 := Pos(',', Value);
        if C1 = 0 then
          Continue;
        C2 := Pos(',', Value, C1 + 1);
        if C2 = 0 then
          Continue;
        E.Used := Max(Int64(0), StrToInt64Def(Copy(Value, 1, C1 - 1), 0));
        E.Named := Max(Int64(0), StrToInt64Def(Copy(Value, C1 + 1, C2 - C1 - 1), 0));
        E.Name := CleanName(Copy(Value, C2 + 1, MaxInt));
        if IsRawID(ID) and not FKnown.ContainsKey(ID) then
        begin
          FKnown.Add(ID, E);
          FOrder.Add(ID);
        end;
      end
      else if (Length(Line) > 11) and (Line[1] = '~') and (Line[11] = '=') then
      begin
        // ~<rawid>=<forgotten>
        ID := Copy(Line, 2, 9);
        G := StrToInt64Def(Copy(Line, 12, MaxInt), 0);
        if IsRawID(ID) and (G > 0) then
          FGone.AddOrSetValue(ID, G);
      end;
    end;
    FImport := FKnown.Count = 0;
  finally
    L.Free;
  end;
end;

procedure TBookSync.SaveState;
var
  L: TStringList;
  I: Integer;
  E: TBookEntry;
  Pair: TPair<string, Int64>;
  Tmp: string;
begin
  if FStateFile = '' then
    Exit;
  L := TStringList.Create;
  try
    L.Add('book=' + FStateBook);
    // (older versions skip this line)
    if FPending then
      L.Add('pending=1');
    for I := 0 to FOrder.Count - 1 do
      if FKnown.TryGetValue(FOrder[I], E) then
        L.Add(Format('@%s=%d,%d,%s', [FOrder[I], E.Used, E.Named, E.Name]));
    for Pair in FGone do
      L.Add(Format('~%s=%d', [Pair.Key, Pair.Value]));
    // Written beside it first, then moved over it: a crash halfway leaves the
    // old file, never half a file
    Tmp := FStateFile + '.tmp';
    try
      ForceDirectories(ExtractFilePath(FStateFile));
      L.WriteBOM := False;
      L.SaveToFile(Tmp, TEncoding.UTF8);
      if not MoveFileEx(PChar(Tmp), PChar(FStateFile),
        MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
        System.SysUtils.DeleteFile(Tmp);
    except
      // Disk full or no access: it is rebuilt from the list next time
    end;
  finally
    L.Free;
  end;
end;

function TBookSync.TrackLocal(AList: TStrings; ARecordGone: Boolean): Boolean;
var
  NowMs, Below: Int64;
  I, LastKept, GoneCount: Integer;
  ID, Nm: string;
  E: TBookEntry;
  NewKnown: TDictionary<string, TBookEntry>;
  NewOrder: TStringList;
  Changed, AddedOrMoved, Importing, Damaged: Boolean;
begin
  // Compares the main window's list with what was known and notes what the
  // helper did on this PC: added, renamed, helped again (moved to the top) or
  // forgotten.
  Result := False;
  if AList = nil then
    Exit;
  NowMs := NewBookStamp;
  Changed := False;
  AddedOrMoved := False;
  // A new book takes the list over as it is: no "just added" stamps, so the
  // shared list (names, forgotten PCs) wins where it knows better
  Importing := FImport and (FKnown.Count = 0);
  FImport := False;
  NewKnown := TDictionary<string, TBookEntry>.Create;
  NewOrder := TStringList.Create;
  try
    for I := 0 to AList.Count - 1 do
    begin
      ID := Trim(AList.Names[I]);
      if not IsRawID(ID) or NewKnown.ContainsKey(ID) then
        Continue;
      Nm := CleanName(AList.ValueFromIndex[I]);
      if FKnown.TryGetValue(ID, E) then
      begin
        if E.Name <> Nm then
        begin
          E.Name := Nm;
          E.Named := NowMs;
          Changed := True;
        end;
      end
      else
      begin
        E.Name := Nm;
        if Importing then
        begin
          E.Used := AList.Count - I;  // keeps the order, older than anything real
          E.Named := 0;
        end
        else
        begin
          // New on this PC, or back after it was forgotten
          E.Used := NowMs;
          if Nm <> '' then
            E.Named := NowMs
          else
            E.Named := 0;
          AddedOrMoved := True;
        end;
        FGone.Remove(ID);
        Changed := True;
      end;
      NewKnown.Add(ID, E);
      NewOrder.Add(ID);
    end;
    // Newest first: one that stands above a more recently used one was moved
    // to the top (helped again)
    Below := -1;
    for I := NewOrder.Count - 1 downto 0 do
    begin
      E := NewKnown[NewOrder[I]];
      if E.Used < Below then
      begin
        E.Used := Max(NowMs, Below + 1);
        NewKnown[NewOrder[I]] := E;
        Changed := True;
        AddedOrMoved := True;
      end;
      Below := E.Used;
    end;
    // Gone from the list. Dropping off the end while another one came in at
    // the top is the list keeping only the most recent ones, not forgetting:
    // no tombstone, so the other PCs keep it.
    LastKept := -1;
    GoneCount := 0;
    for I := 0 to FOrder.Count - 1 do
      if NewKnown.ContainsKey(FOrder[I]) then
        LastKept := I
      else
        Inc(GoneCount);
    // Many PCs gone at once while none was added or helped again: the helper
    // forgets one PC at a time, so this is a damaged list (Reach.ini half
    // written, or edited by hand), not a decision. No tombstones - they would
    // take these PCs off all the other PCs too - and the relay's copy is
    // merged at the next fetch, which brings them back.
    Damaged := ARecordGone and not AddedOrMoved and (GoneCount >= DamagedMinGone) and
      (GoneCount * 4 > FOrder.Count);
    if Damaged then
      FPending := True;
    Result := Damaged;
    for I := 0 to FOrder.Count - 1 do
    begin
      ID := FOrder[I];
      if NewKnown.ContainsKey(ID) then
        Continue;
      Changed := True;
      if ARecordGone and not Damaged and not (AddedOrMoved and (I > LastKept)) then
        FGone.AddOrSetValue(ID, NowMs);
    end;
    if NewOrder.Text <> FOrder.Text then
      Changed := True;
    if Changed then
    begin
      FKnown.Free;
      FKnown := NewKnown;
      NewKnown := nil;
      FOrder.Assign(NewOrder);
    end;
  finally
    NewKnown.Free;
    NewOrder.Free;
  end;
  if Changed then
    SaveState;
end;

function TBookSync.Encode(ALines: TStrings): string;
var
  Plain, Zipped, Nonce, Tag, Cipher: TBytes;
  Gcm: TGcmKey;
  B64: TBase64Encoding;
begin
  Plain := TEncoding.UTF8.GetBytes(ALines.Text);
  ZCompress(Plain, Zipped);
  Nonce := RandomBytes(NonceSize);
  Gcm := TGcmKey.Create(Key);
  try
    Cipher := Gcm.Encrypt(Nonce, nil, Zipped, Tag);
  finally
    Gcm.Free;
  end;
  B64 := Base64NoBreaks;
  try
    Result := B64.EncodeBytesToString(ConcatBytes([Nonce, Tag, Cipher]));
  finally
    B64.Free;
  end;
end;

function TBookSync.Decode(const AText: string; ALines: TStrings): Boolean;
var
  All, Nonce, Tag, Cipher, Zipped, Plain: TBytes;
  Gcm: TGcmKey;
  B64: TBase64Encoding;
begin
  Result := False;
  try
    B64 := Base64NoBreaks;
    try
      All := B64.DecodeStringToBytes(AText);
    finally
      B64.Free;
    end;
    if Length(All) < NonceSize + TagSize then
      Exit;
    Nonce := Copy(All, 0, NonceSize);
    Tag := Copy(All, NonceSize, TagSize);
    Cipher := Copy(All, NonceSize + TagSize, Length(All) - NonceSize - TagSize);
    Gcm := TGcmKey.Create(Key);
    try
      if not Gcm.Decrypt(Nonce, nil, Cipher, Tag, Zipped) then
        Exit;  // made with another sync code
    finally
      Gcm.Free;
    end;
    ZDecompress(Zipped, Plain);
    ALines.Text := TEncoding.UTF8.GetString(Plain);
    Result := True;
  except
    Result := False;  // damaged: ignore it
  end;
end;

procedure TBookSync.BuildBookLines(ALines: TStrings);
var
  I: Integer;
  E: TBookEntry;
  G: TPair<string, Int64>;
begin
  ALines.Clear;
  // The saved PCs first, as older versions read them
  for I := 0 to FOrder.Count - 1 do
    if FKnown.TryGetValue(FOrder[I], E) then
      ALines.Add(FOrder[I] + '=' + E.Name);
  for I := 0 to FOrder.Count - 1 do
    if FKnown.TryGetValue(FOrder[I], E) then
      ALines.Add(Format('@%s=%d,%d', [FOrder[I], E.Used, E.Named]));
  for G in FGone do
    ALines.Add(Format('~%s=%d', [G.Key, G.Value]));
end;

function TBookSync.EncodeState: string;
var
  Lines: TStringList;
  Attempt: Integer;
  Trimmed: Boolean;
begin
  Result := '';
  Trimmed := False;
  Lines := TStringList.Create;
  try
    for Attempt := 1 to 6 do
    begin
      BuildBookLines(Lines);
      Result := Encode(Lines);
      if (Length(Result) + PartChars - 1) div PartChars <= MaxParts then
        Break;
      Result := '';
      // Too big for the relay: let go of the oldest half of the forgotten PCs
      if FGone.Count = 0 then
        Break;
      TrimGone(FGone, FGone.Count div 2);
      Trimmed := True;
    end;
  finally
    Lines.Free;
  end;
  if Trimmed then
    SaveState;
end;

procedure TBookSync.SendState(AStamp: Int64);
var
  Text: string;
  N, I: Integer;
begin
  FUploadRetryAt := 0;
  // Until the relay confirms it, this version counts as not uploaded. Kept
  // in BookSync.txt, so after a restart (or a refusal) the next fetch still
  // merges the relay's copy with it and sends the result.
  if not FPending then
  begin
    FPending := True;
    SaveState;
  end;
  Text := EncodeState;
  if Text = '' then
  begin
    FOutParts := nil;
    FOutAcked := nil;
    SetError('The list of saved PCs is too long to sync.');
    Exit;
  end;
  N := (Length(Text) + PartChars - 1) div PartChars;
  FOutStamp := AStamp;
  SetLength(FOutParts, N);
  SetLength(FOutAcked, N);
  for I := 0 to N - 1 do
  begin
    FOutParts[I] := Copy(Text, I * PartChars + 1, PartChars);
    FOutAcked[I] := False;
  end;
  FOutUntil := Ticks + UploadGiveUpMs;
  SaveIni;  // the version this PC has now, also when the main window does not save it
  SendParts(False);
end;

procedure TBookSync.SendParts(AOnlyMissing: Boolean);
var
  I: Integer;
  Wire: string;
begin
  FOutNext := Ticks + ResendMs;
  if not CanSend then
    Exit;  // not connected yet: Tick sends them later
  Wire := WireSecret;
  for I := 0 to High(FOutParts) do
    if not (AOnlyMissing and FOutAcked[I]) then
      FClient.SendBookCommand(Format('BOOKPUT %s %d %d %d %s',
        [Wire, FOutStamp, I, Length(FOutParts), FOutParts[I]]));
end;

function TBookSync.Upload(ALines: TStrings): Int64;
begin
  if TrackLocal(ALines, FSecret <> '') and (FSecret <> '') then
  begin
    // A damaged list must not replace the relay's copy: merge with that copy
    // first (the merge goes up by itself when it differs)
    Result := FStamp;
    Fetch;
    Exit;
  end;
  Result := NextStamp;
  FStamp := Result;
  if FSecret <> '' then
    SendState(Result);
end;

procedure TBookSync.Fetch;
begin
  if FSecret = '' then
    Exit;
  TrackLocal(FLocal, True);
  if FLegacyPending then
  begin
    // A fresh question interrupts the look under the old name: look again later
    FLegacyPending := False;
    FLegacyAsked := False;
  end;
  StartFetch('BOOKGET ' + WireSecret);
end;

procedure TBookSync.StartFetch(const ACommand: string);
begin
  FFetchCmd := ACommand;
  FFetchTries := 0;
  SendFetch;
end;

procedure TBookSync.SendFetch;
begin
  if Ticks < FQuietUntil then
    FFetchNext := FQuietUntil  // late answers to an earlier question pass first
  else if CanSend and FClient.SendBookCommand(FFetchCmd) then
  begin
    Inc(FFetchTries);
    FFetchNext := Ticks + FetchRetryMs;
  end
  else
    FFetchNext := Ticks + WaitConnectMs;  // not connected: no try used up
end;

procedure TBookSync.TakeBook(ALines: TStrings; AStamp: Int64; AForceUpload: Boolean);
var
  Remote, Merged: TDictionary<string, TBookEntry>;
  RemoteGone, MergedGone: TDictionary<string, Int64>;
  RemoteOrder, Candidates, Lines: TStringList;
  Ids: TArray<string>;
  L, R, E: TBookEntry;
  HasL, HasR, Differs: Boolean;
  G, Limit, NewStamp, NowMs, Used: Int64;
  GonePair: TPair<string, Int64>;
  I, J: Integer;
  ID: string;
begin
  // Changes made on this PC that were not uploaded yet count too
  TrackLocal(FLocal, FSecret <> '');
  NowMs := NewBookStamp;
  Remote := TDictionary<string, TBookEntry>.Create;
  RemoteGone := TDictionary<string, Int64>.Create;
  RemoteOrder := TStringList.Create;
  Merged := TDictionary<string, TBookEntry>.Create;
  MergedGone := TDictionary<string, Int64>.Create;
  Candidates := TStringList.Create;
  Lines := TStringList.Create;
  try
    ParseBook(ALines, Remote, RemoteGone, RemoteOrder);

    // The saved PCs of both sides; each name from the side that changed it
    // last (the same moment: the arriving book, which is the newer one)
    for I := 0 to FOrder.Count - 1 do
      Candidates.Add(FOrder[I]);
    for I := 0 to RemoteOrder.Count - 1 do
      if not FKnown.ContainsKey(RemoteOrder[I]) then
        Candidates.Add(RemoteOrder[I]);
    for I := 0 to Candidates.Count - 1 do
    begin
      ID := Candidates[I];
      HasL := FKnown.TryGetValue(ID, L);
      HasR := Remote.TryGetValue(ID, R);
      if HasL and HasR then
      begin
        E.Used := Max(L.Used, R.Used);
        if R.Named > L.Named then
          E.Name := R.Name
        else if L.Named > R.Named then
          E.Name := L.Name
        else if R.Name <> '' then
          E.Name := R.Name
        else
          E.Name := L.Name;
        E.Named := Max(L.Named, R.Named);
      end
      else if HasL then
        E := L
      else if HasR then
        E := R
      else
        Continue;
      Merged.AddOrSetValue(ID, E);
    end;

    // The forgotten PCs of both sides (the latest moment counts)
    for GonePair in FGone do
      MergedGone.AddOrSetValue(GonePair.Key, GonePair.Value);
    for GonePair in RemoteGone do
      if not MergedGone.TryGetValue(GonePair.Key, G) or (GonePair.Value > G) then
        MergedGone.AddOrSetValue(GonePair.Key, GonePair.Value);
    // After 30 days every PC has seen it: let go
    Limit := NowMs - Int64(GoneDays) * 24 * 60 * 60 * 1000;
    for ID in MergedGone.Keys.ToArray do
      if MergedGone[ID] < Limit then
        MergedGone.Remove(ID);
    // Forgotten stays forgotten, unless the PC was helped again later
    for ID in MergedGone.Keys.ToArray do
      if Merged.TryGetValue(ID, E) then
      begin
        if E.Used > MergedGone[ID] then
          MergedGone.Remove(ID)
        else
          Merged.Remove(ID);
      end;

    // Newest first; the same moment keeps the order above (this PC's first)
    Ids := nil;
    for I := 0 to Candidates.Count - 1 do
      if Merged.ContainsKey(Candidates[I]) then
        Ids := Ids + [Candidates[I]];
    for I := 1 to High(Ids) do
    begin
      ID := Ids[I];
      Used := Merged[ID].Used;
      J := I - 1;
      while (J >= 0) and (Merged[Ids[J]].Used < Used) do
      begin
        Ids[J + 1] := Ids[J];
        Dec(J);
      end;
      Ids[J + 1] := ID;
    end;
    // Far too many: the least recently used go
    while Length(Ids) > MaxEntries do
    begin
      ID := Ids[High(Ids)];
      Merged.Remove(ID);
      MergedGone.AddOrSetValue(ID, NowMs);
      SetLength(Ids, Length(Ids) - 1);
    end;
    TrimGone(MergedGone, MaxGone);

    Differs := AForceUpload or
      (CanonicalText(Merged, MergedGone) <> CanonicalText(Remote, RemoteGone));
    if Differs then
    begin
      // The merge goes back to the relay as a new version
      NewStamp := NextStamp;
      if NewStamp <= AStamp then
        NewStamp := AStamp + 1;
    end
    else
      NewStamp := AStamp;

    // Take it over
    FKnown.Free;
    FKnown := Merged;
    Merged := nil;
    FGone.Free;
    FGone := MergedGone;
    MergedGone := nil;
    FOrder.Clear;
    for ID in Ids do
      FOrder.Add(ID);
    FStamp := NewStamp;
    FImport := False;
    // Not differing: the relay has exactly this list. Differing: it goes up
    // below and counts as not uploaded until the relay confirms it.
    FPending := Differs;
    SaveState;
    FLastSync := Now;
    FLastError := '';
    FRefused := False;
    for ID in Ids do
      Lines.Add(ID + '=' + FKnown[ID].Name);
    if Assigned(FOnBook) then
      FOnBook(Self, Lines, NewStamp);
    // (Unless the main window uploaded the merge itself from OnBook)
    if Differs and (FSecret <> '') and (FStamp = NewStamp) then
      SendState(NewStamp);
    NotifyStatus;
  finally
    Remote.Free;
    RemoteGone.Free;
    RemoteOrder.Free;
    Merged.Free;
    MergedGone.Free;
    Candidates.Free;
    Lines.Free;
  end;
end;

procedure TBookSync.Tick;
var
  T: UInt64;
begin
  T := Ticks;
  // Upload: resend lost parts; no answer at all: try again a minute later
  if Length(FOutParts) > 0 then
  begin
    if T > FOutUntil then
    begin
      FOutParts := nil;
      FOutAcked := nil;
      FUploadRetryAt := T + UploadRetryMs;
      if CanSend then
        SetError('The server did not confirm the last change; trying again in a minute.')
      else
        SetError('Waiting for the connection to the server.');
    end
    else if T >= FOutNext then
      SendParts(True);
  end
  else if (FUploadRetryAt <> 0) and (T >= FUploadRetryAt) then
  begin
    FUploadRetryAt := 0;
    if FSecret <> '' then
    begin
      // A new version: the list may have changed meanwhile
      TrackLocal(FLocal, True);
      FStamp := NextStamp;
      SendState(FStamp);
    end;
  end;

  // Download: ask again when the answer did not come
  if (FFetchCmd <> '') and (T >= FFetchNext) then
  begin
    if FFetchTries >= FetchMaxTries then
    begin
      FFetchCmd := '';
      FLegacyPending := False;
      FInParts := nil;
      FNextPoll := T + UploadRetryMs;
      SetError('The server did not answer; trying again later.');
    end
    else
      SendFetch;
  end;

  // Now and then: changes made on the other PCs
  if (FSecret <> '') and not FRefused and (FFetchCmd = '') and
     (Length(FOutParts) = 0) and (T >= FNextPoll) and CanSend then
  begin
    FNextPoll := T + PollInterval;
    Fetch;
  end;

  // Pairing: resend until the relay answers; codes run out
  if FPairState in [bpOffering, bpJoining] then
  begin
    if T >= FPairUntil then
    begin
      if FPairState = bpOffering then
        PairFail('The code has expired before the server confirmed it. Click Add ' +
          'another PC to try again.')
      else
        PairFail('The server did not answer. Check the connection and try again.');
    end
    else if T >= FPairNext then
    begin
      if ((FPairState = bpOffering) and (FPairTries >= PairMaxTries)) or
         ((FPairState = bpJoining) and (FPairTries >= JoinMaxTries)) then
        PairFail('The server did not answer. It may be an older version without ' +
          'pairing; use the long sync code instead.')
      else
        SendPairCommand;
    end;
  end
  else if (FPairState = bpOffered) and (T >= FPairUntil) then
  begin
    FPairState := bpNone;
    FPairCode := '';
    FPairKey := nil;
    FPairMessage := 'The code has expired. Click Add another PC for a new one.';
    NotifyStatus;
  end;
end;

procedure TBookSync.TurnOn;
begin
  SetSecret(NewBookSecret, 0);
  FNewFormat := True;  // a new code never had a book under the old name
  SaveIni;
  // Nothing is stored for a new code yet: OnEmpty uploads this PC's list
  Fetch;
end;

procedure TBookSync.TurnOff;
begin
  CancelPairing;
  SetSecret('', 0);
  SaveIni;
end;

function TBookSync.UseSecret(const ASecret: string; AFresh: Boolean = False): Boolean;
begin
  Result := IsBookSecret(Trim(ASecret));
  if not Result then
    Exit;
  CancelPairing;
  // Version 0: whatever the relay has for this code is taken (merged)
  SetSecret(Trim(ASecret), 0);
  // A code just made here never had a book under the old name: never look
  // there (that would show the code itself to the relay)
  if AFresh then
    FNewFormat := True;
  SaveIni;
  Fetch;
end;

function TBookSync.StartPairing(out ACode: string): Boolean;
var
  Raw, Nonce, Tag, Cipher: TBytes;
  Code: string;
  I: Integer;
  Gcm: TGcmKey;
  B64: TBase64Encoding;
begin
  ACode := '';
  Result := False;
  if not CanSend then
  begin
    PairFail('Reach Out is not connected to the server right now. Try again in a ' +
      'moment.');
    Exit;
  end;
  if FSecret = '' then
    TurnOn;
  // 8 characters from 32: 40 bits, and every byte maps without bias (256 / 32)
  Raw := RandomBytes(8);
  Code := '';
  for I := 0 to 7 do
    Code := Code + PairAlphabet[(Raw[I] and 31) + 1];
  try
    PairKeys(Code, FPairKey, FPairID);
    Nonce := RandomBytes(NonceSize);
    Gcm := TGcmKey.Create(FPairKey);
    try
      Cipher := Gcm.Encrypt(Nonce, nil, TextBytes(FSecret), Tag);
    finally
      Gcm.Free;
    end;
    B64 := Base64NoBreaks;
    try
      FPairBlob := B64.EncodeBytesToString(ConcatBytes([Nonce, Cipher, Tag]));
    finally
      B64.Free;
    end;
  except
    on E: Exception do
    begin
      PairFail('The code could not be made: ' + E.Message);
      Exit;
    end;
  end;
  FPairCode := Copy(Code, 1, 4) + '-' + Copy(Code, 5, 4);
  FPairState := bpOffering;
  FPairMessage := 'Getting the code ready...';
  FPairUntil := Ticks + PairValidMs;
  FPairTries := 0;
  SendPairCommand;
  // The other PC uploads the joined list soon: look for it more often
  FFastPollUntil := FPairUntil;
  FNextPoll := Ticks + FastPollMs;
  ACode := FPairCode;
  Result := True;
  NotifyStatus;
end;

procedure TBookSync.JoinWithCode(const ACode: string);
var
  Code: string;
begin
  Code := NormalizePairCode(ACode);
  if Code = '' then
  begin
    PairFail('That is not a valid code. A code has 8 letters and digits, like ' +
      'ABCD-EFGH.');
    Exit;
  end;
  if not CanSend then
  begin
    PairFail('Reach Out is not connected to the server right now. Try again in a ' +
      'moment.');
    Exit;
  end;
  try
    PairKeys(Code, FPairKey, FPairID);
  except
    on E: Exception do
    begin
      PairFail('The code could not be used: ' + E.Message);
      Exit;
    end;
  end;
  FPairCode := '';
  FPairBlob := '';
  FPairState := bpJoining;
  FPairMessage := 'Looking up the code...';
  FPairUntil := Ticks + JoinGiveUpMs;
  FPairTries := 0;
  SendPairCommand;
  NotifyStatus;
end;

procedure TBookSync.CancelPairing;
begin
  FPairState := bpNone;
  FPairCode := '';
  FPairKey := nil;
  FPairBlob := '';
  FPairMessage := '';
  FFastPollUntil := 0;
  NotifyStatus;
end;

function TBookSync.PairSecondsLeft: Integer;
var
  T: UInt64;
begin
  T := Ticks;
  if (FPairState in [bpOffering, bpOffered]) and (FPairUntil > T) then
    Result := Integer((FPairUntil - T) div 1000)
  else
    Result := 0;
end;

procedure TBookSync.SendPairCommand;
var
  Cmd: string;
begin
  case FPairState of
    bpOffering:
      begin
        Cmd := 'BOOKPAIR PUT ' + FPairID + ' ' + FPairBlob;
        FPairNext := Ticks + PairResendMs;
      end;
    bpJoining:
      begin
        Cmd := 'BOOKPAIR GET ' + FPairID;
        FPairNext := Ticks + JoinResendMs;
      end;
  else
    Exit;
  end;
  if CanSend and FClient.SendBookCommand(Cmd) then
    Inc(FPairTries)
  else
    FPairNext := Ticks + WaitConnectMs;
end;

procedure TBookSync.PairFail(const AText: string);
begin
  FPairState := bpFailed;
  FPairCode := '';
  FPairKey := nil;
  FPairBlob := '';
  FPairMessage := AText;
  NotifyStatus;
  if Assigned(FOnPairFailed) then
    FOnPairFailed(Self, AText);
end;

function TBookSync.OpenPairBlob(const ABlob: string; out ASecret: string): Boolean;
var
  All, Nonce, Cipher, Tag, Plain: TBytes;
  B64: TBase64Encoding;
  Gcm: TGcmKey;
begin
  // nonce (12) + ciphertext + tag (16), AES-256-GCM with the key from the code
  ASecret := '';
  Result := False;
  if Length(FPairKey) <> 32 then
    Exit;
  try
    B64 := Base64NoBreaks;
    try
      All := B64.DecodeStringToBytes(ABlob);
    finally
      B64.Free;
    end;
    if Length(All) <= NonceSize + TagSize then
      Exit;
    Nonce := Copy(All, 0, NonceSize);
    Cipher := Copy(All, NonceSize, Length(All) - NonceSize - TagSize);
    Tag := Copy(All, Length(All) - TagSize, TagSize);
    Gcm := TGcmKey.Create(FPairKey);
    try
      if not Gcm.Decrypt(Nonce, nil, Cipher, Tag, Plain) then
        Exit;
    finally
      Gcm.Free;
    end;
    ASecret := LowerCase(Trim(TEncoding.UTF8.GetString(Plain)));
    Result := IsBookSecret(ASecret);
  except
    Result := False;
  end;
end;

procedure TBookSync.JoinBook(const ASecret: string);
begin
  FPairKey := nil;
  if not SameText(ASecret, FSecret) then
  begin
    // Version 0: the other PC's book is newer and is merged with this list.
    // That PC runs this build, so its book already lives under the new name.
    SetSecret(ASecret, 0);
    FNewFormat := True;
    SaveIni;
  end;
  FPairState := bpJoined;
  FPairMessage := 'Done. This PC now keeps its saved PCs in sync with your other PC.';
  FFastPollUntil := Ticks + 2 * 60 * 1000;
  Fetch;
  NotifyStatus;
  if Assigned(FOnPaired) then
    FOnPaired(Self);
end;

procedure TBookSync.PairReply(const AParts: TArray<string>);
var
  NewSecret: string;
begin
  // BOOKPAIR OK <id> / BOOKPAIR DATA <id> <blob> / BOOKPAIR NONE <id> /
  // ERR BOOKPAIR_<reason>
  if AParts[0] = 'ERR' then
  begin
    if not (FPairState in [bpOffering, bpJoining]) then
      Exit;
    if AParts[1] = 'BOOKPAIR_PRO' then
      PairFail('Pairing your PCs needs a paid (Pro) license on this server.')
    else if AParts[1] = 'BOOKPAIR_RATE' then
      PairFail('Too many tries. Wait a minute and try again.')
    else if AParts[1] = 'BOOKPAIR_FULL' then
      PairFail('The server is busy. Try again in a few minutes.')
    else
      PairFail('The server refused the request (' + AParts[1] + ').');
    Exit;
  end;
  if (Length(AParts) < 3) or not SameText(AParts[2], FPairID) then
    Exit;  // an answer to an earlier attempt
  if (AParts[1] = 'OK') and (FPairState = bpOffering) then
  begin
    FPairState := bpOffered;
    FPairMessage := 'Ready. Type this code on your other PC.';
    NotifyStatus;
  end
  else if (AParts[1] = 'DATA') and (FPairState = bpJoining) and (Length(AParts) >= 4) then
  begin
    if OpenPairBlob(AParts[3], NewSecret) then
      JoinBook(NewSecret)
    else
      PairFail('The code did not unlock the sync data. Check the code and try again.');
  end
  else if (AParts[1] = 'NONE') and (FPairState = bpJoining) then
    PairFail('No PC is offering this code right now. Check the code: it works for ' +
      '10 minutes after "Add another PC" was clicked on your other PC, and only once.');
end;

procedure TBookSync.SetError(const AText: string);
begin
  FLastError := AText;
  NotifyStatus;
end;

procedure TBookSync.NotifyStatus;
var
  S: string;
begin
  S := StatusText + '|' + IntToStr(Ord(FPairState)) + '|' + FPairMessage;
  if S = FLastStatus then
    Exit;
  FLastStatus := S;
  if Assigned(FOnStatus) then
    FOnStatus(Self);
end;

function TBookSync.StatusText: string;
var
  When, PCs: string;
  N: Integer;
begin
  if FSecret = '' then
    Exit('Sync is off.');
  if FRefused then
    Exit('Sync is on, but this server syncs saved PCs only with a paid (Pro) license.');
  if FLastError <> '' then
    Exit('Sync is on. ' + FLastError);
  if FLastSync = 0 then
  begin
    if (FClient = nil) or not FClient.RelaySecure then
      Exit('Sync is on. Waiting for the server...');
    Exit('Sync is on. Syncing...');
  end;
  if Trunc(FLastSync) = Trunc(Now) then
    When := FormatDateTime('hh:nn', FLastSync)
  else
    When := FormatDateTime('d mmm hh:nn', FLastSync);
  N := Count;
  if N = 1 then
    PCs := '1 PC'
  else
    PCs := IntToStr(N) + ' PCs';
  Result := Format('Sync is on. Last synced %s, %s.', [When, PCs]);
end;

procedure TBookSync.BookReply(Sender: TObject; const AText: string);
var
  P: TArray<string>;
  Stamp: Int64;
  Part, Total, I: Integer;
  Lines: TStringList;
  Text: string;
  Legacy: Boolean;
begin
  P := AText.Split([' ']);
  if Length(P) < 2 then
    Exit;
  if (P[0] = 'BOOKPAIR') or ((P[0] = 'ERR') and P[1].StartsWith('BOOKPAIR')) then
  begin
    PairReply(P);
    Exit;
  end;
  if (P[0] = 'BOOKPART') and (Length(P) >= 4) and (P[1] = 'OK') then
  begin
    // BOOKPART OK <stamp> <part>
    Part := StrToIntDef(P[3], -1);
    if (StrToInt64Def(P[2], 0) = FOutStamp) and (Part >= 0) and
       (Part < Length(FOutAcked)) then
      FOutAcked[Part] := True;
  end
  else if (P[0] = 'BOOKPUT') and (Length(P) >= 3) and (P[1] = 'OK') then
  begin
    // BOOKPUT OK <stamp>: stored
    if (FOutStamp <> 0) and (StrToInt64Def(P[2], 0) = FOutStamp) then
    begin
      FOutParts := nil;
      FOutAcked := nil;
      FLastSync := Now;
      FLastError := '';
      FRefused := False;
      FNextPoll := Ticks + PollInterval;
      // The relay has this PC's list now
      if FPending then
      begin
        FPending := False;
        SaveState;
      end;
      MarkNewFormat;
      if Assigned(FOnUploaded) then
        FOnUploaded(Self);
      NotifyStatus;
    end;
  end
  else if (P[0] = 'ERR') and (P[1] = 'BOOK_OLDER') then
  begin
    // Another PC uploaded a newer book in the meantime: get that one; the
    // merge with it goes up again
    FOutParts := nil;
    FOutAcked := nil;
    Fetch;
  end
  else if (P[0] = 'ERR') and (P[1] = 'BOOK_PRO') then
  begin
    // Sync is part of the paid license on this server: stop trying
    FOutParts := nil;
    FOutAcked := nil;
    FFetchCmd := '';
    FLegacyPending := False;
    FUploadRetryAt := 0;
    FLastError := '';
    if not FRefused then
    begin
      FRefused := True;
      NotifyStatus;
      if Assigned(FOnRefused) then
        FOnRefused(Self);
    end;
  end
  else if (P[0] = 'ERR') and (P[1] = 'BOOK_RATE') then
  begin
    // Too many requests: slow down; resends and retries carry on afterwards
    FOutNext := Ticks + RateBackoffMs;
    if FFetchCmd <> '' then
      FFetchNext := Ticks + RateBackoffMs;
  end
  else if (P[0] = 'ERR') and (P[1] = 'BOOK_FULL') then
  begin
    FOutParts := nil;
    FOutAcked := nil;
    FUploadRetryAt := Ticks + 10 * UploadRetryMs;
    SetError('The server cannot store more synced lists right now.');
  end
  else if (P[0] = 'BOOK') and (Length(P) >= 5) then
  begin
    // BOOK <stamp> <part> <total> <base64>, or BOOK 0 0 0 - for none.
    // Only while a BOOKGET for the current code waits for its answer: a late
    // or repeated answer (about another code, or one already answered) must
    // not count - it would start the look under the old name with no code,
    // or have this PC's list replace the shared one.
    if (FSecret = '') or (FFetchCmd = '') or (Ticks < FQuietUntil) then
      Exit;
    Stamp := StrToInt64Def(P[1], 0);
    Part := StrToIntDef(P[2], -1);
    Total := StrToIntDef(P[3], 0);
    if Stamp = 0 then
    begin
      FFetchCmd := '';
      FInParts := nil;
      if (FSecret <> '') and not FLegacyAsked and not FNewFormat then
      begin
        // Nothing under the new name. Builds before this one filed the book
        // under the sync code itself: take that one over, once. (Never for a
        // code made by this build: the relay would see the code.) A repeated
        // answer about the new name may still be on its way: let it pass
        // first, so it is not taken for the answer about the old one.
        FLegacyAsked := True;
        FLegacyPending := True;
        FQuietUntil := Ticks + LegacyQuietMs;
        StartFetch('BOOKGET ' + FSecret);
        Exit;
      end;
      FLegacyPending := False;
      FLastSync := Now;
      FLastError := '';
      FRefused := False;
      FNextPoll := Ticks + PollInterval;
      NotifyStatus;
      if Assigned(FOnEmpty) then
        FOnEmpty(Self);  // no book on the relay yet
      Exit;
    end;
    if (Total < 1) or (Total > MaxParts) or (Part < 0) or (Part >= Total) then
      Exit;
    if (Stamp <> FInStamp) or (Length(FInParts) <> Total) then
    begin
      FInStamp := Stamp;
      FInParts := nil;
      SetLength(FInParts, Total);
    end;
    FInParts[Part] := P[4];
    for I := 0 to Total - 1 do
      if FInParts[I] = '' then
        Exit;  // more parts to come
    Text := string.Join('', FInParts);
    FInParts := nil;
    FFetchCmd := '';
    Legacy := FLegacyPending;
    FLegacyPending := False;
    FLastSync := Now;
    FLastError := '';
    FRefused := False;
    FNextPoll := Ticks + PollInterval;
    if not Legacy then
      MarkNewFormat;  // a book under the new name exists
    // We already have this one or a newer one - unless the relay may not have
    // this PC's list (an unconfirmed change, a damaged list): then it is
    // merged all the same, and the merge goes up when it differs
    if (Stamp <= FStamp) and not Legacy and not FPending then
    begin
      NotifyStatus;
      Exit;
    end;
    Lines := TStringList.Create;
    try
      if Decode(Text, Lines) then
        TakeBook(Lines, Stamp, Legacy)  // an old book is moved to the new name
      else
        SetError('The synced list could not be read (made with another sync code?).');
    finally
      Lines.Free;
    end;
  end;
end;

end.
