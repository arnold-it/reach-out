unit ReachAudio;

{ Sound from the PC being helped to the helper.

  The helped PC records what its speakers play (WASAPI loopback on the default
  playback device), mixes it to mono, brings it down to 16 kHz and packs it as
  8-bit mu-law (G.711): 16 KB a second, phone quality, which is plenty to hear
  what a program says or beeps. It goes out in 20 ms packets that are not
  resent: a lost packet is a tiny gap, never a delay.
  The helper's PC plays the packets with waveOut, keeping about 60-200 ms in
  hand so small hiccups on the network are not heard.

  Delphi has no WASAPI units, so the few interfaces needed are declared here
  (mmdeviceapi.h, audioclient.h). }

interface

uses
  Winapi.Windows, Winapi.ActiveX, Winapi.MMSystem, System.SysUtils,
  System.Classes;

const
  AudioRate = 16000;          // samples a second sent to the helper
  AudioPacketSamples = 320;   // 20 ms per packet

type
  IMMDevice = interface(IUnknown)
    ['{D666063F-1587-4E43-81F1-B948E807363F}']
    function Activate(const iid: TGUID; dwClsCtx: DWORD; pActivationParams: Pointer;
      out ppInterface): HResult; stdcall;
    function OpenPropertyStore(stgmAccess: DWORD; out ppProperties: IUnknown): HResult; stdcall;
    function GetId(out ppstrId: PWideChar): HResult; stdcall;
    function GetState(out pdwState: DWORD): HResult; stdcall;
  end;

  IMMDeviceEnumerator = interface(IUnknown)
    ['{A95664D2-9614-4F35-A746-DE8DB63617E6}']
    function EnumAudioEndpoints(dataFlow: Integer; dwStateMask: DWORD;
      out ppDevices: IUnknown): HResult; stdcall;
    function GetDefaultAudioEndpoint(dataFlow: Integer; role: Integer;
      out ppEndpoint: IMMDevice): HResult; stdcall;
    function GetDevice(pwstrId: PWideChar; out ppDevice: IMMDevice): HResult; stdcall;
    function RegisterEndpointNotificationCallback(pClient: IUnknown): HResult; stdcall;
    function UnregisterEndpointNotificationCallback(pClient: IUnknown): HResult; stdcall;
  end;

  IAudioClient = interface(IUnknown)
    ['{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}']
    function Initialize(ShareMode: Integer; StreamFlags: DWORD;
      hnsBufferDuration: Int64; hnsPeriodicity: Int64; pFormat: Pointer;
      AudioSessionGuid: PGUID): HResult; stdcall;
    function GetBufferSize(out pNumBufferFrames: UINT32): HResult; stdcall;
    function GetStreamLatency(out phnsLatency: Int64): HResult; stdcall;
    function GetCurrentPadding(out pNumPaddingFrames: UINT32): HResult; stdcall;
    function IsFormatSupported(ShareMode: Integer; pFormat: Pointer;
      out ppClosestMatch: Pointer): HResult; stdcall;
    function GetMixFormat(out ppDeviceFormat: Pointer): HResult; stdcall;
    function GetDevicePeriod(out phnsDefaultDevicePeriod: Int64;
      out phnsMinimumDevicePeriod: Int64): HResult; stdcall;
    function Start: HResult; stdcall;
    function Stop: HResult; stdcall;
    function Reset: HResult; stdcall;
    function SetEventHandle(eventHandle: THandle): HResult; stdcall;
    function GetService(const riid: TGUID; out ppv): HResult; stdcall;
  end;

  IAudioCaptureClient = interface(IUnknown)
    ['{C8ADBD64-E71E-48A0-A4DE-185C395CD317}']
    function GetBuffer(out ppData: PByte; out pNumFramesToRead: UINT32;
      out pdwFlags: DWORD; pu64DevicePosition: Pointer;
      pu64QPCPosition: Pointer): HResult; stdcall;
    function ReleaseBuffer(NumFramesRead: UINT32): HResult; stdcall;
    function GetNextPacketSize(out pNumFramesInNextPacket: UINT32): HResult; stdcall;
  end;

  /// Helped PC: records what the speakers play, as 20 ms mu-law packets.
  TLoopbackCapture = class
  private
    FCom: Boolean;
    FAudio: IAudioClient;
    FCapture: IAudioCaptureClient;
    FChannels: Integer;
    FRate: Integer;
    FBlockAlign: Integer;
    FBits: Integer;
    FFloat: Boolean;
    FAcc: Integer;            // resampling: source samples vs AudioRate
    FSum: Double;
    FCount: Integer;
    FPending: TBytes;         // mu-law samples not yet in a packet
    FPendingLen: Integer;
    procedure AddFrames(AData: PByte; AFrames: Cardinal; ASilent: Boolean);
    procedure AddSample(AValue: Double);
  public
    /// Raises when this PC has no playback device to record.
    constructor Create;
    destructor Destroy; override;
    /// The packets recorded since the last call (each AudioPacketSamples bytes).
    function Poll: TArray<TBytes>;
  end;

  /// Helper's PC: plays the mu-law packets.
  TAudioPlayer = class
  private
    type
      TBuf = record
        Hdr: TWaveHdr;
        Data: TBytes;
        InUse: Boolean;
      end;
    var
      FWave: HWAVEOUT;
      FBufs: array[0..15] of TBuf;
      FWaiting: Boolean;      // paused until a little sound is in hand
    procedure Reclaim;
    function Queued: Integer;
  public
    /// Raises when this PC cannot play sound.
    constructor Create;
    destructor Destroy; override;
    procedure Play(const APacket: TBytes);
    /// Drops what is queued (when muting).
    procedure Clear;
  end;

implementation

const
  CLSID_MMDeviceEnumerator: TGUID = '{BCDE0395-E52F-467C-8E3D-C4579291692E}';
  eRender = 0;
  eConsole = 0;
  AUDCLNT_SHAREMODE_SHARED = 0;
  AUDCLNT_STREAMFLAGS_LOOPBACK = $00020000;
  AUDCLNT_BUFFERFLAGS_SILENT = $2;
  ClsCtxAll = CLSCTX_INPROC_SERVER or CLSCTX_INPROC_HANDLER or CLSCTX_LOCAL_SERVER or
    CLSCTX_REMOTE_SERVER;
  WaveFormatIeeeFloat = 3;
  WaveFormatExtensible = $FFFE;
  BufferDuration = 2000000;  // 200 ms in 100 ns units
  MaxQueued = 10;            // more than this (200 ms) waiting: drop, to stay live
  StartAfter = 3;            // start playing once 60 ms are in hand

var
  GMuLawToLinear: array[Byte] of SmallInt;

function LinearToMuLaw(ASample: Integer): Byte;
const
  Bias = $84;
  Clip = 32635;
var
  Sign, Exponent, Mask: Integer;
begin
  if ASample < 0 then
  begin
    ASample := -ASample;
    Sign := $80;
  end
  else
    Sign := 0;
  if ASample > Clip then
    ASample := Clip;
  Inc(ASample, Bias);
  Exponent := 7;
  Mask := $4000;
  while (Exponent > 0) and ((ASample and Mask) = 0) do
  begin
    Dec(Exponent);
    Mask := Mask shr 1;
  end;
  Result := Byte(not (Sign or (Exponent shl 4) or ((ASample shr (Exponent + 3)) and $0F)));
end;

procedure BuildMuLawTable;
var
  I, U, T: Integer;
begin
  for I := 0 to 255 do
  begin
    U := (not I) and $FF;
    T := ((U and $0F) shl 3) + $84;
    T := T shl ((U and $70) shr 4);
    if (U and $80) <> 0 then
      GMuLawToLinear[I] := SmallInt($84 - T)
    else
      GMuLawToLinear[I] := SmallInt(T - $84);
  end;
end;

{ TLoopbackCapture }

constructor TLoopbackCapture.Create;
var
  Enum: IMMDeviceEnumerator;
  Dev: IMMDevice;
  Fmt: PByte;
  Tag: Word;
  Hr: HResult;
begin
  inherited Create;
  Hr := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  FCom := (Hr = S_OK) or (Hr = S_FALSE);
  if Failed(CoCreateInstance(CLSID_MMDeviceEnumerator, nil, ClsCtxAll,
    IMMDeviceEnumerator, Enum)) then
    raise Exception.Create('No audio devices');
  if Failed(Enum.GetDefaultAudioEndpoint(eRender, eConsole, Dev)) then
    raise Exception.Create('No playback device');
  if Failed(Dev.Activate(IAudioClient, ClsCtxAll, nil, FAudio)) or (FAudio = nil) then
    raise Exception.Create('Cannot open the playback device');
  Fmt := nil;
  if Failed(FAudio.GetMixFormat(Pointer(Fmt))) or (Fmt = nil) then
    raise Exception.Create('No audio format');
  try
    // WAVEFORMATEX(TENSIBLE), read by offset so record packing cannot matter:
    // tag @0, channels @2, rate @4, block align @12, bits @14, sub format @24
    Tag := PWord(Fmt)^;
    FChannels := PWord(Fmt + 2)^;
    FRate := PCardinal(Fmt + 4)^;
    FBlockAlign := PWord(Fmt + 12)^;
    FBits := PWord(Fmt + 14)^;
    if Tag = WaveFormatExtensible then
      FFloat := PGUID(Fmt + 24)^.D1 = WaveFormatIeeeFloat
    else
      FFloat := Tag = WaveFormatIeeeFloat;
    if (FChannels < 1) or (FRate < 8000) or (FBlockAlign < FChannels) or
       not (FFloat or (FBits = 16) or (FBits = 24) or (FBits = 32)) then
      raise Exception.Create('Unsupported audio format');
    if Failed(FAudio.Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK,
      BufferDuration, 0, Fmt, nil)) then
      raise Exception.Create('Cannot record the playback device');
  finally
    CoTaskMemFree(Fmt);
  end;
  if Failed(FAudio.GetService(IAudioCaptureClient, FCapture)) or (FCapture = nil) then
    raise Exception.Create('No capture service');
  SetLength(FPending, AudioPacketSamples * 8);
  if Failed(FAudio.Start) then
    raise Exception.Create('Cannot start recording');
end;

destructor TLoopbackCapture.Destroy;
begin
  if FAudio <> nil then
    FAudio.Stop;
  FCapture := nil;
  FAudio := nil;
  if FCom then
    CoUninitialize;
  inherited;
end;

procedure TLoopbackCapture.AddSample(AValue: Double);
begin
  // Box filter down to AudioRate: average the source samples of each output one
  FSum := FSum + AValue;
  Inc(FCount);
  Inc(FAcc, AudioRate);
  if FAcc >= FRate then
  begin
    Dec(FAcc, FRate);
    if FPendingLen >= Length(FPending) then
      SetLength(FPending, Length(FPending) * 2);
    FPending[FPendingLen] := LinearToMuLaw(Round(FSum / FCount * 32767));
    Inc(FPendingLen);
    FSum := 0;
    FCount := 0;
  end;
end;

procedure TLoopbackCapture.AddFrames(AData: PByte; AFrames: Cardinal; ASilent: Boolean);
var
  F, C: Integer;
  P: PByte;
  V, Mono: Double;
  I32: Integer;
begin
  for F := 0 to Integer(AFrames) - 1 do
  begin
    Mono := 0;
    if not ASilent then
    begin
      P := AData + F * FBlockAlign;
      for C := 0 to FChannels - 1 do
      begin
        if FFloat then
          V := PSingle(P)^
        else
          case FBits of
            16:
              V := PSmallInt(P)^ / 32768;
            24:
              begin
                I32 := (Integer(P[0]) shl 8) or (Integer(P[1]) shl 16) or
                  (Integer(P[2]) shl 24);
                V := I32 / 2147483648.0;
              end;
          else
            V := PInteger(P)^ / 2147483648.0;
          end;
        Mono := Mono + V;
        Inc(P, FBits div 8);
      end;
      Mono := Mono / FChannels;
      if Mono > 1 then
        Mono := 1
      else if Mono < -1 then
        Mono := -1;
    end;
    AddSample(Mono);
  end;
end;

function TLoopbackCapture.Poll: TArray<TBytes>;
var
  Frames, Next: UINT32;
  Flags: DWORD;
  Data: PByte;
  N, Pos: Integer;
begin
  Result := nil;
  Next := 0;
  while Succeeded(FCapture.GetNextPacketSize(Next)) and (Next > 0) do
  begin
    if Failed(FCapture.GetBuffer(Data, Frames, Flags, nil, nil)) then
      Break;
    try
      AddFrames(Data, Frames, (Flags and AUDCLNT_BUFFERFLAGS_SILENT) <> 0);
    finally
      FCapture.ReleaseBuffer(Frames);
    end;
  end;
  // Cut what we have into 20 ms packets
  N := 0;
  Pos := 0;
  while FPendingLen - Pos >= AudioPacketSamples do
  begin
    SetLength(Result, N + 1);
    Result[N] := Copy(FPending, Pos, AudioPacketSamples);
    Inc(N);
    Inc(Pos, AudioPacketSamples);
  end;
  if Pos > 0 then
  begin
    Move(FPending[Pos], FPending[0], FPendingLen - Pos);
    Dec(FPendingLen, Pos);
  end;
end;

{ TAudioPlayer }

constructor TAudioPlayer.Create;
var
  Fmt: TWaveFormatEx;
  I: Integer;
begin
  inherited Create;
  FillChar(Fmt, SizeOf(Fmt), 0);
  Fmt.wFormatTag := WAVE_FORMAT_PCM;
  Fmt.nChannels := 1;
  Fmt.nSamplesPerSec := AudioRate;
  Fmt.wBitsPerSample := 16;
  Fmt.nBlockAlign := 2;
  Fmt.nAvgBytesPerSec := AudioRate * 2;
  if waveOutOpen(@FWave, WAVE_MAPPER, @Fmt, 0, 0, CALLBACK_NULL) <> MMSYSERR_NOERROR then
    raise Exception.Create('Cannot play sound');
  for I := 0 to High(FBufs) do
    SetLength(FBufs[I].Data, AudioPacketSamples * 2 * 4);
  waveOutPause(FWave);
  FWaiting := True;
end;

destructor TAudioPlayer.Destroy;
var
  I: Integer;
begin
  if FWave <> 0 then
  begin
    waveOutReset(FWave);
    for I := 0 to High(FBufs) do
      if FBufs[I].InUse then
        waveOutUnprepareHeader(FWave, @FBufs[I].Hdr, SizeOf(TWaveHdr));
    waveOutClose(FWave);
  end;
  inherited;
end;

procedure TAudioPlayer.Reclaim;
var
  I: Integer;
begin
  for I := 0 to High(FBufs) do
    if FBufs[I].InUse and ((FBufs[I].Hdr.dwFlags and WHDR_DONE) <> 0) then
    begin
      waveOutUnprepareHeader(FWave, @FBufs[I].Hdr, SizeOf(TWaveHdr));
      FBufs[I].InUse := False;
    end;
end;

function TAudioPlayer.Queued: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FBufs) do
    if FBufs[I].InUse then
      Inc(Result);
end;

procedure TAudioPlayer.Play(const APacket: TBytes);
var
  I, J, N: Integer;
  Dst: PSmallInt;
begin
  Reclaim;
  N := Queued;
  if N = 0 then
  begin
    // Ran dry (or just started): gather a little before playing again
    if not FWaiting then
    begin
      waveOutPause(FWave);
      FWaiting := True;
    end;
  end
  else if N >= MaxQueued then
    Exit;  // falling behind: drop this one so the sound stays live
  if (Length(APacket) = 0) or (Length(APacket) > AudioPacketSamples * 4) then
    Exit;
  for I := 0 to High(FBufs) do
    if not FBufs[I].InUse then
    begin
      Dst := PSmallInt(@FBufs[I].Data[0]);
      for J := 0 to Length(APacket) - 1 do
      begin
        Dst^ := GMuLawToLinear[APacket[J]];
        Inc(Dst);
      end;
      FillChar(FBufs[I].Hdr, SizeOf(TWaveHdr), 0);
      FBufs[I].Hdr.lpData := PAnsiChar(@FBufs[I].Data[0]);
      FBufs[I].Hdr.dwBufferLength := Length(APacket) * 2;
      if waveOutPrepareHeader(FWave, @FBufs[I].Hdr, SizeOf(TWaveHdr)) <> MMSYSERR_NOERROR then
        Exit;
      FBufs[I].InUse := True;
      waveOutWrite(FWave, @FBufs[I].Hdr, SizeOf(TWaveHdr));
      Break;
    end;
  if FWaiting and (Queued >= StartAfter) then
  begin
    waveOutRestart(FWave);
    FWaiting := False;
  end;
end;

procedure TAudioPlayer.Clear;
var
  I: Integer;
begin
  waveOutReset(FWave);
  for I := 0 to High(FBufs) do
    if FBufs[I].InUse then
    begin
      waveOutUnprepareHeader(FWave, @FBufs[I].Hdr, SizeOf(TWaveHdr));
      FBufs[I].InUse := False;
    end;
  waveOutPause(FWave);
  FWaiting := True;
end;

initialization
  BuildMuLawTable;

end.
