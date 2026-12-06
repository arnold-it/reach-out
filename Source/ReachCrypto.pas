unit ReachCrypto;

{ Cryptography for Reach and ReachRelay, on top of Windows CNG (bcrypt.dll),
  so nothing extra has to ship next to the exe. Needs Windows 10 or later.

  - AES-256-GCM for every encrypted packet
  - ECDH P-256 for fresh session keys (client <-> relay and PC <-> PC)
  - ECDSA P-256 for the relay's long-term identity key (pinned by clients)
  - SHA-256, HMAC-SHA-256 and HKDF to turn ECDH secrets into AES keys

  The second half of this unit holds the protocol pieces both programs must
  agree on: packet types, the encrypted packet layout and key derivation.
  See ReachRelay\PROTOCOL.md. }

interface

uses
  Winapi.Windows, System.SysUtils;

const
  EccPublicSize = 64;     // X || Y of a P-256 point, big-endian
  SignatureSize = 64;     // r || s
  GcmTagSize = 16;
  AesKeySize = 32;        // AES-256

  // First byte of every UDP datagram
  PKT_RELAY_HELLO   = $10;  // client -> relay: [type][ver][client eph:64][random:16]
  PKT_RELAY_WELCOME = $11;  // relay -> client: [type][ver][relay eph:64][relay key:64][sig:64]
  PKT_RELAY_DATA    = $12;  // either way: encrypted text command
  PKT_RELAY_RESET   = $13;  // relay -> client: "I do not know your session, handshake again"
  PKT_RELAY_FORWARD = $14;  // either way: [type][PEER_DATA packet], the relay passes it
                            // to the partner when no direct link works (still
                            // encrypted end to end; the relay cannot read it)
  PKT_PEER_DATA     = $C0;  // PC <-> PC: every packet of the direct link, encrypted

  ProtocolVersion = 1;
  RelayHelloSize = 2 + EccPublicSize + 16;
  RelayWelcomeSize = 2 + EccPublicSize + EccPublicSize + SignatureSize;

  ChannelHeaderSize = 9;  // [type][counter:8]
  ChannelOverhead = ChannelHeaderSize + GcmTagSize;

  // Nonce direction labels, so the two directions can never share a nonce
  LabelClientToRelay = 1;
  LabelRelayToClient = 2;
  LabelLowToHigh = 3;
  LabelHighToLow = 4;

type
  EReachCrypto = class(Exception);

  /// Ephemeral ECDH P-256 key pair. Make a new one for every session.
  TEcdhKey = class
  private
    FKey: Pointer;
    FPublic: TBytes;
  public
    constructor Create;
    destructor Destroy; override;
    /// The 32-byte shared secret with the other side's public key.
    /// Raises EReachCrypto when the public key is not a valid P-256 point.
    function SharedSecret(const APeerPublic: TBytes): TBytes;
    property PublicKey: TBytes read FPublic;
  end;

  /// ECDSA P-256 key: the relay's long-term identity.
  TEcdsaKey = class
  private
    FKey: Pointer;
    FPublic: TBytes;
  public
    constructor CreateNew;
    constructor CreateFromPrivateBlob(const ABlob: TBytes);
    constructor CreateFromPublic(const APublic: TBytes);
    destructor Destroy; override;
    /// CNG private key blob, to store the key in a file.
    function PrivateBlob: TBytes;
    /// SHA-256 of AData, signed.
    function Sign(const AData: TBytes): TBytes;
    function Verify(const AData, ASignature: TBytes): Boolean;
    property PublicKey: TBytes read FPublic;
  end;

  /// One AES-256-GCM key.
  TGcmKey = class
  private
    FKey: Pointer;
  public
    constructor Create(const AKey: TBytes);
    destructor Destroy; override;
    function Encrypt(const ANonce, AAad, APlain: TBytes; out ATag: TBytes): TBytes;
    function Decrypt(const ANonce, AAad, ACipher, ATag: TBytes;
      out APlain: TBytes): Boolean;
  end;

  /// Remembers which packet counters were already accepted, so a recorded
  /// packet cannot be played back. Tolerates 64 packets of reordering.
  TReplayWindow = record
  private
    FHighest: UInt64;
    FBits: UInt64;
  public
    function IsFresh(ACounter: UInt64): Boolean;
    procedure Mark(ACounter: UInt64);
  end;

  /// Both directions of an encrypted UDP conversation. Packets look like
  /// [type][counter:8][ciphertext][tag:16]; the header is authenticated too.
  TSecureChannel = class
  private
    FType: Byte;
    FSendKey: TGcmKey;
    FRecvKey: TGcmKey;
    FSendLabel: Cardinal;
    FRecvLabel: Cardinal;
    FSendCounter: UInt64;
    FWindow: TReplayWindow;
  public
    constructor Create(APacketType: Byte; const ASendKey, ARecvKey: TBytes;
      ASendLabel, ARecvLabel: Cardinal);
    destructor Destroy; override;
    function Seal(const APlain: TBytes): TBytes;
    /// False for anything forged, damaged, replayed or meant for another key.
    function Open(const APacket: TBytes; out APlain: TBytes): Boolean;
  end;

function RandomBytes(ACount: Integer): TBytes;
function RandomDigits(ACount: Integer): string;
function Sha256(const AData: TBytes): TBytes;
function HmacSha256(const AKey, AData: TBytes): TBytes;
function Hkdf(const ASalt, AIkm, AInfo: TBytes; ALength: Integer): TBytes;
/// PBKDF2 with HMAC-SHA-256, for storing passwords.
function Pbkdf2Sha256(const APassword: string; const ASalt: TBytes;
  AIterations: Cardinal; ALength: Integer): TBytes;
/// Compares in constant time, so timing does not reveal how much matched.
function SameBytesConstTime(const A, B: TBytes): Boolean;

function ConcatBytes(const AParts: array of TBytes): TBytes;
function TextBytes(const AText: string): TBytes;
function SameBytes(const A, B: TBytes): Boolean;
function CompareBytes(const A, B: TBytes): Integer;
function BytesToHex(const A: TBytes): string;
/// Empty when AHex is not valid hex.
function HexToBytes(const AHex: string): TBytes;

/// Short form of a public key for people to compare: "1A2B 3C4D 5E6F 7A8B".
function KeyFingerprint(const APublic: TBytes): string;

{ Protocol helpers shared by Reach and ReachRelay }

/// What the relay signs in its WELCOME, binding its key to this handshake.
function RelayTranscript(const AClientEph, AClientRandom, ARelayEph,
  ARelayKey: TBytes): TBytes;
procedure DeriveRelayKeys(const ASecret, AClientRandom: TBytes;
  out AClientToRelay, ARelayToClient: TBytes);
/// Keys for the direct PC-to-PC link. Both sides call this with their own and
/// the partner's public key and end up with matching send/receive keys.
procedure DerivePeerKeys(const ASecret, AMyPublic, APeerPublic: TBytes;
  out ASendKey, ARecvKey: TBytes; out ASendLabel, ARecvLabel: Cardinal);
/// 6-digit number both PCs show ("123 456"). If they differ, someone is in
/// the middle and the session must not be allowed.
function CheckNumber(const APublicA, APublicB: TBytes): string;

implementation

uses
  System.Math;

type
  NTSTATUS = Integer;

  BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO = record
    cbSize: ULONG;
    dwInfoVersion: ULONG;
    pbNonce: PByte;
    cbNonce: ULONG;
    pbAuthData: PByte;
    cbAuthData: ULONG;
    pbTag: PByte;
    cbTag: ULONG;
    pbMacContext: PByte;
    cbMacContext: ULONG;
    cbAAD: ULONG;
    cbData: UInt64;
    dwFlags: ULONG;
  end;

const
  bcryptdll = 'bcrypt.dll';

  BCRYPT_ECCPUBLIC_BLOB = 'ECCPUBLICBLOB';
  BCRYPT_ECCPRIVATE_BLOB = 'ECCPRIVATEBLOB';
  BCRYPT_KDF_RAW_SECRET = 'TRUNCATE';
  BCRYPT_ECDH_PUBLIC_P256_MAGIC = $314B4345;   // 'ECK1'
  BCRYPT_ECDSA_PUBLIC_P256_MAGIC = $31534345;  // 'ECS1'
  BCRYPT_ALG_HANDLE_HMAC_FLAG = $00000008;
  BCRYPT_USE_SYSTEM_PREFERRED_RNG = $00000002;
  BCRYPT_AUTH_MODE_INFO_VERSION = 1;

function BCryptOpenAlgorithmProvider(out phAlgorithm: Pointer;
  pszAlgId, pszImplementation: PWideChar; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptCloseAlgorithmProvider(hAlgorithm: Pointer; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptSetProperty(hObject: Pointer; pszProperty: PWideChar;
  pbInput: Pointer; cbInput: ULONG; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptGenRandom(hAlgorithm: Pointer; pbBuffer: Pointer; cbBuffer: ULONG;
  dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptHash(hAlgorithm: Pointer; pbSecret: Pointer; cbSecret: ULONG;
  pbInput: Pointer; cbInput: ULONG; pbOutput: Pointer; cbOutput: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptGenerateSymmetricKey(hAlgorithm: Pointer; out phKey: Pointer;
  pbKeyObject: Pointer; cbKeyObject: ULONG; pbSecret: Pointer; cbSecret: ULONG;
  dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptEncrypt(hKey: Pointer; pbInput: Pointer; cbInput: ULONG;
  pPaddingInfo: Pointer; pbIV: Pointer; cbIV: ULONG; pbOutput: Pointer;
  cbOutput: ULONG; var pcbResult: ULONG; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptDecrypt(hKey: Pointer; pbInput: Pointer; cbInput: ULONG;
  pPaddingInfo: Pointer; pbIV: Pointer; cbIV: ULONG; pbOutput: Pointer;
  cbOutput: ULONG; var pcbResult: ULONG; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptDestroyKey(hKey: Pointer): NTSTATUS; stdcall; external bcryptdll;
function BCryptGenerateKeyPair(hAlgorithm: Pointer; out phKey: Pointer;
  dwLength: ULONG; dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptFinalizeKeyPair(hKey: Pointer; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptExportKey(hKey: Pointer; hExportKey: Pointer; pszBlobType: PWideChar;
  pbOutput: Pointer; cbOutput: ULONG; var pcbResult: ULONG; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptImportKeyPair(hAlgorithm: Pointer; hImportKey: Pointer;
  pszBlobType: PWideChar; out phKey: Pointer; pbInput: Pointer; cbInput: ULONG;
  dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptSecretAgreement(hPrivKey: Pointer; hPubKey: Pointer;
  out phAgreedSecret: Pointer; dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptDeriveKey(hSharedSecret: Pointer; pwszKDF: PWideChar;
  pParameterList: Pointer; pbDerivedKey: Pointer; cbDerivedKey: ULONG;
  var pcbResult: ULONG; dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptDestroySecret(hSecret: Pointer): NTSTATUS; stdcall; external bcryptdll;
function BCryptSignHash(hKey: Pointer; pPaddingInfo: Pointer; pbInput: Pointer;
  cbInput: ULONG; pbOutput: Pointer; cbOutput: ULONG; var pcbResult: ULONG;
  dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;
function BCryptVerifySignature(hKey: Pointer; pPaddingInfo: Pointer; pbHash: Pointer;
  cbHash: ULONG; pbSignature: Pointer; cbSignature: ULONG; dwFlags: ULONG): NTSTATUS;
  stdcall; external bcryptdll;
function BCryptDeriveKeyPBKDF2(hPrf: Pointer; pbPassword: Pointer; cbPassword: ULONG;
  pbSalt: Pointer; cbSalt: ULONG; cIterations: UInt64; pbDerivedKey: Pointer;
  cbDerivedKey: ULONG; dwFlags: ULONG): NTSTATUS; stdcall; external bcryptdll;

var
  // Algorithm handles are opened once and may be shared between threads
  GAes, GSha256, GHmacSha256, GEcdh, GEcdsa: Pointer;

procedure Check(AStatus: NTSTATUS; const AWhat: string);
begin
  if AStatus < 0 then
    raise EReachCrypto.CreateFmt('%s failed (0x%.8x)', [AWhat, Cardinal(AStatus)]);
end;

function Alg(AHandle: Pointer; const AName: string): Pointer;
begin
  if AHandle = nil then
    raise EReachCrypto.Create(AName + ' is not available (Windows CNG)');
  Result := AHandle;
end;

procedure OpenAlgorithms;
const
  Gcm: string = 'ChainingModeGCM';
begin
  if BCryptOpenAlgorithmProvider(GAes, 'AES', nil, 0) >= 0 then
  begin
    if BCryptSetProperty(GAes, 'ChainingMode', PChar(Gcm),
      (Length(Gcm) + 1) * SizeOf(Char), 0) < 0 then
    begin
      BCryptCloseAlgorithmProvider(GAes, 0);
      GAes := nil;
    end;
  end
  else
    GAes := nil;
  if BCryptOpenAlgorithmProvider(GSha256, 'SHA256', nil, 0) < 0 then
    GSha256 := nil;
  if BCryptOpenAlgorithmProvider(GHmacSha256, 'SHA256', nil,
    BCRYPT_ALG_HANDLE_HMAC_FLAG) < 0 then
    GHmacSha256 := nil;
  if BCryptOpenAlgorithmProvider(GEcdh, 'ECDH_P256', nil, 0) < 0 then
    GEcdh := nil;
  if BCryptOpenAlgorithmProvider(GEcdsa, 'ECDSA_P256', nil, 0) < 0 then
    GEcdsa := nil;
end;

procedure CloseAlgorithms;

  procedure Close(var AHandle: Pointer);
  begin
    if AHandle <> nil then
      BCryptCloseAlgorithmProvider(AHandle, 0);
    AHandle := nil;
  end;

begin
  Close(GAes);
  Close(GSha256);
  Close(GHmacSha256);
  Close(GEcdh);
  Close(GEcdsa);
end;

{ ECC key blobs: [magic:4][cbKey:4][X:32][Y:32] (private blobs add [d:32]) }

function ExportPublic(AKey: Pointer): TBytes;
var
  Blob: TBytes;
  Len: ULONG;
begin
  Len := 0;
  Check(BCryptExportKey(AKey, nil, BCRYPT_ECCPUBLIC_BLOB, nil, 0, Len, 0),
    'BCryptExportKey');
  SetLength(Blob, Len);
  Check(BCryptExportKey(AKey, nil, BCRYPT_ECCPUBLIC_BLOB, @Blob[0], Len, Len, 0),
    'BCryptExportKey');
  if Len <> 8 + EccPublicSize then
    raise EReachCrypto.Create('Unexpected public key size');
  Result := Copy(Blob, 8, EccPublicSize);
end;

function ImportPublic(AAlg: Pointer; AMagic: Cardinal; const APublic: TBytes): Pointer;
var
  Blob: TBytes;
  KeyLen: Cardinal;
begin
  if Length(APublic) <> EccPublicSize then
    raise EReachCrypto.Create('Public key must be 64 bytes');
  SetLength(Blob, 8 + EccPublicSize);
  KeyLen := EccPublicSize div 2;
  Move(AMagic, Blob[0], 4);
  Move(KeyLen, Blob[4], 4);
  Move(APublic[0], Blob[8], EccPublicSize);
  Check(BCryptImportKeyPair(AAlg, nil, BCRYPT_ECCPUBLIC_BLOB, Result, @Blob[0],
    Length(Blob), 0), 'Importing public key');
end;

{ TEcdhKey }

constructor TEcdhKey.Create;
begin
  inherited Create;
  Check(BCryptGenerateKeyPair(Alg(GEcdh, 'ECDH P-256'), FKey, 256, 0),
    'BCryptGenerateKeyPair');
  Check(BCryptFinalizeKeyPair(FKey, 0), 'BCryptFinalizeKeyPair');
  FPublic := ExportPublic(FKey);
end;

destructor TEcdhKey.Destroy;
begin
  if FKey <> nil then
    BCryptDestroyKey(FKey);
  inherited;
end;

function TEcdhKey.SharedSecret(const APeerPublic: TBytes): TBytes;
var
  PeerKey, Secret: Pointer;
  Len: ULONG;
  I: Integer;
  B: Byte;
begin
  PeerKey := ImportPublic(Alg(GEcdh, 'ECDH P-256'), BCRYPT_ECDH_PUBLIC_P256_MAGIC,
    APeerPublic);
  try
    Check(BCryptSecretAgreement(FKey, PeerKey, Secret, 0), 'BCryptSecretAgreement');
    try
      Len := 0;
      Check(BCryptDeriveKey(Secret, BCRYPT_KDF_RAW_SECRET, nil, nil, 0, Len, 0),
        'BCryptDeriveKey');
      SetLength(Result, Len);
      Check(BCryptDeriveKey(Secret, BCRYPT_KDF_RAW_SECRET, nil, @Result[0], Len,
        Len, 0), 'BCryptDeriveKey');
      SetLength(Result, Len);
    finally
      BCryptDestroySecret(Secret);
    end;
  finally
    BCryptDestroyKey(PeerKey);
  end;
  // CNG returns the raw secret little-endian; use the usual big-endian order
  for I := 0 to Length(Result) div 2 - 1 do
  begin
    B := Result[I];
    Result[I] := Result[High(Result) - I];
    Result[High(Result) - I] := B;
  end;
end;

{ TEcdsaKey }

constructor TEcdsaKey.CreateNew;
begin
  inherited Create;
  Check(BCryptGenerateKeyPair(Alg(GEcdsa, 'ECDSA P-256'), FKey, 256, 0),
    'BCryptGenerateKeyPair');
  Check(BCryptFinalizeKeyPair(FKey, 0), 'BCryptFinalizeKeyPair');
  FPublic := ExportPublic(FKey);
end;

constructor TEcdsaKey.CreateFromPrivateBlob(const ABlob: TBytes);
begin
  inherited Create;
  if Length(ABlob) < 8 then
    raise EReachCrypto.Create('Key file is damaged');
  Check(BCryptImportKeyPair(Alg(GEcdsa, 'ECDSA P-256'), nil, BCRYPT_ECCPRIVATE_BLOB,
    FKey, @ABlob[0], Length(ABlob), 0), 'Importing private key');
  FPublic := ExportPublic(FKey);
end;

constructor TEcdsaKey.CreateFromPublic(const APublic: TBytes);
begin
  inherited Create;
  FKey := ImportPublic(Alg(GEcdsa, 'ECDSA P-256'), BCRYPT_ECDSA_PUBLIC_P256_MAGIC,
    APublic);
  FPublic := Copy(APublic);
end;

destructor TEcdsaKey.Destroy;
begin
  if FKey <> nil then
    BCryptDestroyKey(FKey);
  inherited;
end;

function TEcdsaKey.PrivateBlob: TBytes;
var
  Len: ULONG;
begin
  Len := 0;
  Check(BCryptExportKey(FKey, nil, BCRYPT_ECCPRIVATE_BLOB, nil, 0, Len, 0),
    'BCryptExportKey');
  SetLength(Result, Len);
  Check(BCryptExportKey(FKey, nil, BCRYPT_ECCPRIVATE_BLOB, @Result[0], Len, Len, 0),
    'BCryptExportKey');
  SetLength(Result, Len);
end;

function TEcdsaKey.Sign(const AData: TBytes): TBytes;
var
  Hash: TBytes;
  Len: ULONG;
begin
  Hash := Sha256(AData);
  Len := 0;
  Check(BCryptSignHash(FKey, nil, @Hash[0], Length(Hash), nil, 0, Len, 0),
    'BCryptSignHash');
  SetLength(Result, Len);
  Check(BCryptSignHash(FKey, nil, @Hash[0], Length(Hash), @Result[0], Len, Len, 0),
    'BCryptSignHash');
  SetLength(Result, Len);
end;

function TEcdsaKey.Verify(const AData, ASignature: TBytes): Boolean;
var
  Hash: TBytes;
begin
  if Length(ASignature) <> SignatureSize then
    Exit(False);
  Hash := Sha256(AData);
  Result := BCryptVerifySignature(FKey, nil, @Hash[0], Length(Hash),
    @ASignature[0], Length(ASignature), 0) >= 0;
end;

{ TGcmKey }

procedure InitInfo(out AInfo: BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO;
  const ANonce, AAad: TBytes; ATag: PByte);
begin
  FillChar(AInfo, SizeOf(AInfo), 0);
  AInfo.cbSize := SizeOf(AInfo);
  AInfo.dwInfoVersion := BCRYPT_AUTH_MODE_INFO_VERSION;
  AInfo.pbNonce := PByte(Pointer(ANonce));
  AInfo.cbNonce := Length(ANonce);
  AInfo.pbAuthData := PByte(Pointer(AAad));
  AInfo.cbAuthData := Length(AAad);
  AInfo.pbTag := ATag;
  AInfo.cbTag := GcmTagSize;
end;

constructor TGcmKey.Create(const AKey: TBytes);
begin
  inherited Create;
  if Length(AKey) <> AesKeySize then
    raise EReachCrypto.Create('AES-256 needs a 32-byte key');
  Check(BCryptGenerateSymmetricKey(Alg(GAes, 'AES-GCM'), FKey, nil, 0, @AKey[0],
    Length(AKey), 0), 'BCryptGenerateSymmetricKey');
end;

destructor TGcmKey.Destroy;
begin
  if FKey <> nil then
    BCryptDestroyKey(FKey);
  inherited;
end;

function TGcmKey.Encrypt(const ANonce, AAad, APlain: TBytes; out ATag: TBytes): TBytes;
var
  Info: BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO;
  Len: ULONG;
begin
  SetLength(ATag, GcmTagSize);
  SetLength(Result, Length(APlain));
  InitInfo(Info, ANonce, AAad, @ATag[0]);
  Len := 0;
  Check(BCryptEncrypt(FKey, Pointer(APlain), Length(APlain), @Info, nil, 0,
    Pointer(Result), Length(Result), Len, 0), 'BCryptEncrypt');
end;

function TGcmKey.Decrypt(const ANonce, AAad, ACipher, ATag: TBytes;
  out APlain: TBytes): Boolean;
var
  Info: BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO;
  Len: ULONG;
begin
  APlain := nil;
  if Length(ATag) <> GcmTagSize then
    Exit(False);
  SetLength(APlain, Length(ACipher));
  InitInfo(Info, ANonce, AAad, @ATag[0]);
  Len := 0;
  Result := BCryptDecrypt(FKey, Pointer(ACipher), Length(ACipher), @Info, nil, 0,
    Pointer(APlain), Length(APlain), Len, 0) >= 0;
  if not Result then
    APlain := nil;
end;

{ TReplayWindow }

function TReplayWindow.IsFresh(ACounter: UInt64): Boolean;
var
  Diff: UInt64;
begin
  if ACounter = 0 then
    Exit(False);
  if ACounter > FHighest then
    Exit(True);
  Diff := FHighest - ACounter;
  Result := (Diff < 64) and ((FBits and (UInt64(1) shl Integer(Diff))) = 0);
end;

procedure TReplayWindow.Mark(ACounter: UInt64);
var
  Shift: UInt64;
begin
  if ACounter > FHighest then
  begin
    Shift := ACounter - FHighest;
    if Shift >= 64 then
      FBits := 0
    else
      FBits := FBits shl Integer(Shift);
    FBits := FBits or 1;
    FHighest := ACounter;
  end
  else if FHighest - ACounter < 64 then
    FBits := FBits or (UInt64(1) shl Integer(FHighest - ACounter));
end;

{ TSecureChannel }

function MakeNonce(ALabel: Cardinal; ACounter: UInt64): TBytes;
begin
  SetLength(Result, 12);
  Move(ALabel, Result[0], 4);
  Move(ACounter, Result[4], 8);
end;

constructor TSecureChannel.Create(APacketType: Byte; const ASendKey, ARecvKey: TBytes;
  ASendLabel, ARecvLabel: Cardinal);
begin
  inherited Create;
  FType := APacketType;
  FSendKey := TGcmKey.Create(ASendKey);
  FRecvKey := TGcmKey.Create(ARecvKey);
  FSendLabel := ASendLabel;
  FRecvLabel := ARecvLabel;
end;

destructor TSecureChannel.Destroy;
begin
  FSendKey.Free;
  FRecvKey.Free;
  inherited;
end;

function TSecureChannel.Seal(const APlain: TBytes): TBytes;
var
  Header, Cipher, Tag: TBytes;
begin
  Inc(FSendCounter);
  SetLength(Header, ChannelHeaderSize);
  Header[0] := FType;
  Move(FSendCounter, Header[1], 8);
  Cipher := FSendKey.Encrypt(MakeNonce(FSendLabel, FSendCounter), Header, APlain, Tag);
  Result := ConcatBytes([Header, Cipher, Tag]);
end;

function TSecureChannel.Open(const APacket: TBytes; out APlain: TBytes): Boolean;
var
  Counter: UInt64;
  N: Integer;
  Header, Cipher, Tag: TBytes;
begin
  Result := False;
  APlain := nil;
  N := Length(APacket);
  if (N <= ChannelOverhead) or (APacket[0] <> FType) then
    Exit;
  Move(APacket[1], Counter, 8);
  if not FWindow.IsFresh(Counter) then
    Exit;
  Header := Copy(APacket, 0, ChannelHeaderSize);
  Cipher := Copy(APacket, ChannelHeaderSize, N - ChannelOverhead);
  Tag := Copy(APacket, N - GcmTagSize, GcmTagSize);
  if not FRecvKey.Decrypt(MakeNonce(FRecvLabel, Counter), Header, Cipher, Tag, APlain) then
    Exit;
  FWindow.Mark(Counter);
  Result := True;
end;

{ Helpers }

function RandomBytes(ACount: Integer): TBytes;
begin
  SetLength(Result, ACount);
  if ACount > 0 then
    Check(BCryptGenRandom(nil, @Result[0], ACount, BCRYPT_USE_SYSTEM_PREFERRED_RNG),
      'BCryptGenRandom');
end;

function RandomDigits(ACount: Integer): string;
var
  R: TBytes;
  I: Integer;
begin
  Result := '';
  while Length(Result) < ACount do
  begin
    R := RandomBytes(16);
    for I := 0 to High(R) do
      // 250 is the largest multiple of 10 below 256: no bias towards low digits
      if (R[I] < 250) and (Length(Result) < ACount) then
        Result := Result + Char(Ord('0') + R[I] mod 10);
  end;
end;

function Sha256(const AData: TBytes): TBytes;
begin
  SetLength(Result, 32);
  Check(BCryptHash(Alg(GSha256, 'SHA-256'), nil, 0, Pointer(AData), Length(AData),
    @Result[0], 32), 'BCryptHash');
end;

function HmacSha256(const AKey, AData: TBytes): TBytes;
var
  Key: TBytes;
begin
  Key := AKey;
  if Length(Key) = 0 then
    SetLength(Key, 32);  // RFC 5869: an empty salt means 32 zero bytes
  SetLength(Result, 32);
  Check(BCryptHash(Alg(GHmacSha256, 'HMAC-SHA-256'), @Key[0], Length(Key),
    Pointer(AData), Length(AData), @Result[0], 32), 'BCryptHash');
end;

function Hkdf(const ASalt, AIkm, AInfo: TBytes; ALength: Integer): TBytes;
var
  Prk, T: TBytes;
  Counter: Byte;
begin
  // RFC 5869 with SHA-256
  Prk := HmacSha256(ASalt, AIkm);
  Result := nil;
  T := nil;
  Counter := 0;
  while Length(Result) < ALength do
  begin
    Inc(Counter);
    T := HmacSha256(Prk, ConcatBytes([T, AInfo, TBytes.Create(Counter)]));
    Result := ConcatBytes([Result, T]);
  end;
  SetLength(Result, ALength);
end;

function Pbkdf2Sha256(const APassword: string; const ASalt: TBytes;
  AIterations: Cardinal; ALength: Integer): TBytes;
var
  Password: TBytes;
begin
  Password := TextBytes(APassword);
  SetLength(Result, ALength);
  Check(BCryptDeriveKeyPBKDF2(Alg(GHmacSha256, 'HMAC-SHA-256'), Pointer(Password),
    Length(Password), Pointer(ASalt), Length(ASalt), AIterations, @Result[0], ALength, 0),
    'BCryptDeriveKeyPBKDF2');
end;

function SameBytesConstTime(const A, B: TBytes): Boolean;
var
  I: Integer;
  Diff: Byte;
begin
  if Length(A) <> Length(B) then
    Exit(False);
  Diff := 0;
  for I := 0 to High(A) do
    Diff := Diff or (A[I] xor B[I]);
  Result := Diff = 0;
end;

function ConcatBytes(const AParts: array of TBytes): TBytes;
var
  I, Size, Pos: Integer;
begin
  Size := 0;
  for I := 0 to High(AParts) do
    Inc(Size, Length(AParts[I]));
  SetLength(Result, Size);
  Pos := 0;
  for I := 0 to High(AParts) do
    if Length(AParts[I]) > 0 then
    begin
      Move(AParts[I][0], Result[Pos], Length(AParts[I]));
      Inc(Pos, Length(AParts[I]));
    end;
end;

function TextBytes(const AText: string): TBytes;
begin
  Result := TEncoding.UTF8.GetBytes(AText);
end;

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and
    ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

function CompareBytes(const A, B: TBytes): Integer;
var
  I: Integer;
begin
  for I := 0 to Min(Length(A), Length(B)) - 1 do
    if A[I] <> B[I] then
      Exit(Integer(A[I]) - Integer(B[I]));
  Result := Length(A) - Length(B);
end;

function BytesToHex(const A: TBytes): string;
const
  Digits: array[0..15] of Char = '0123456789ABCDEF';
var
  I: Integer;
begin
  SetLength(Result, Length(A) * 2);
  for I := 0 to High(A) do
  begin
    Result[I * 2 + 1] := Digits[A[I] shr 4];
    Result[I * 2 + 2] := Digits[A[I] and $F];
  end;
end;

function HexToBytes(const AHex: string): TBytes;

  function Nibble(C: Char): Integer;
  begin
    case C of
      '0'..'9': Result := Ord(C) - Ord('0');
      'A'..'F': Result := Ord(C) - Ord('A') + 10;
      'a'..'f': Result := Ord(C) - Ord('a') + 10;
    else
      Result := -1;
    end;
  end;

var
  I, Hi, Lo: Integer;
begin
  Result := nil;
  if Odd(Length(AHex)) then
    Exit;
  SetLength(Result, Length(AHex) div 2);
  for I := 0 to High(Result) do
  begin
    Hi := Nibble(AHex[I * 2 + 1]);
    Lo := Nibble(AHex[I * 2 + 2]);
    if (Hi < 0) or (Lo < 0) then
      Exit(nil);
    Result[I] := Hi shl 4 or Lo;
  end;
end;

function KeyFingerprint(const APublic: TBytes): string;
var
  Hex: string;
begin
  if Length(APublic) = 0 then
    Exit('(none)');
  Hex := BytesToHex(Copy(Sha256(APublic), 0, 8));
  Result := Copy(Hex, 1, 4) + ' ' + Copy(Hex, 5, 4) + ' ' + Copy(Hex, 9, 4) + ' ' +
    Copy(Hex, 13, 4);
end;

{ Protocol helpers }

function RelayTranscript(const AClientEph, AClientRandom, ARelayEph,
  ARelayKey: TBytes): TBytes;
begin
  Result := ConcatBytes([TextBytes('REACH-RELAY-HANDSHAKE-V1'), AClientEph,
    AClientRandom, ARelayEph, ARelayKey]);
end;

procedure DeriveRelayKeys(const ASecret, AClientRandom: TBytes;
  out AClientToRelay, ARelayToClient: TBytes);
begin
  AClientToRelay := Hkdf(AClientRandom, ASecret, TextBytes('reach relay c2s v1'),
    AesKeySize);
  ARelayToClient := Hkdf(AClientRandom, ASecret, TextBytes('reach relay s2c v1'),
    AesKeySize);
end;

procedure OrderKeys(const A, B: TBytes; out ALow, AHigh: TBytes);
begin
  if CompareBytes(A, B) <= 0 then
  begin
    ALow := A;
    AHigh := B;
  end
  else
  begin
    ALow := B;
    AHigh := A;
  end;
end;

procedure DerivePeerKeys(const ASecret, AMyPublic, APeerPublic: TBytes;
  out ASendKey, ARecvKey: TBytes; out ASendLabel, ARecvLabel: Cardinal);
var
  KLow, KHigh, Salt, LowToHigh, HighToLow: TBytes;
begin
  OrderKeys(AMyPublic, APeerPublic, KLow, KHigh);
  Salt := Sha256(ConcatBytes([KLow, KHigh]));
  LowToHigh := Hkdf(Salt, ASecret, TextBytes('reach peer low-to-high v1'), AesKeySize);
  HighToLow := Hkdf(Salt, ASecret, TextBytes('reach peer high-to-low v1'), AesKeySize);
  if SameBytes(AMyPublic, KLow) then
  begin
    ASendKey := LowToHigh;
    ARecvKey := HighToLow;
    ASendLabel := LabelLowToHigh;
    ARecvLabel := LabelHighToLow;
  end
  else
  begin
    ASendKey := HighToLow;
    ARecvKey := LowToHigh;
    ASendLabel := LabelHighToLow;
    ARecvLabel := LabelLowToHigh;
  end;
end;

function CheckNumber(const APublicA, APublicB: TBytes): string;
var
  KLow, KHigh, Hash: TBytes;
  N: Cardinal;
begin
  OrderKeys(APublicA, APublicB, KLow, KHigh);
  Hash := Sha256(ConcatBytes([TextBytes('reach check number v1'), KLow, KHigh]));
  N := (Cardinal(Hash[0]) shl 24) or (Cardinal(Hash[1]) shl 16) or
    (Cardinal(Hash[2]) shl 8) or Cardinal(Hash[3]);
  N := N mod 1000000;
  Result := Format('%.3d %.3d', [N div 1000, N mod 1000]);
end;

initialization
  OpenAlgorithms;

finalization
  CloseAlgorithms;

end.
