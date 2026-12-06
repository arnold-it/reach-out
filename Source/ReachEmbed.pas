unit ReachEmbed;

{ Settings built into a copy of Reach.exe, so a server customer can hand out
  one file that already knows their server.

  Reach Out Relay server Manager ("Make Reach Out for your customers") takes
  Reach.exe and appends an ini text to it:

    [Relay] Host=, Port=, Key=        the customer's server and its public key
    [Brand] Name=, LogoData=          company name and logo (base64)

  followed by a trailer: the length of that text (4 bytes, little-endian) and
  the 8 characters REACHCFG. Windows ignores data after the end of the program
  image, so the exe runs as before; Reach Out reads the text back at start.
  A plain Reach.exe has no trailer and behaves as always. }

interface

uses
  System.SysUtils, System.Classes, System.IniFiles;

/// The settings built into this Reach.exe (empty when there are none).
/// Owned by this unit.
function EmbeddedConfig: TMemIniFile;

/// The ini text built into AExe ('' when there is none).
function ReadEmbeddedText(const AExe: string): string;

/// Writes a copy of ASource to ADest with AConfig built in (any settings
/// already built into ASource are replaced).
procedure WriteEmbeddedExe(const ASource, ADest, AConfig: string);

implementation

const
  Magic: array[0..7] of Byte = (Ord('R'), Ord('E'), Ord('A'), Ord('C'), Ord('H'),
    Ord('C'), Ord('F'), Ord('G'));
  TrailerSize = 12;              // 4 bytes length + 8 bytes magic
  MaxConfigSize = 1024 * 1024;

var
  GConfig: TMemIniFile;

/// Where the built-in text starts in AData (-1 when there is none), and its
/// length.
function FindConfig(const AData: TBytes; out ALength: Integer): Int64;
var
  Size: Int64;
  I: Integer;
begin
  Result := -1;
  ALength := 0;
  Size := Length(AData);
  if Size < TrailerSize then
    Exit;
  for I := 0 to 7 do
    if AData[Size - 8 + I] <> Magic[I] then
      Exit;
  ALength := Integer(AData[Size - 12]) or (Integer(AData[Size - 11]) shl 8) or
    (Integer(AData[Size - 10]) shl 16) or (Integer(AData[Size - 9]) shl 24);
  if (ALength < 0) or (ALength > MaxConfigSize) or (ALength > Size - TrailerSize) then
  begin
    ALength := 0;
    Exit;
  end;
  Result := Size - TrailerSize - ALength;
end;

function ReadEmbeddedText(const AExe: string): string;
var
  F: TFileStream;
  Tail: TBytes;
  Len, I: Integer;
begin
  Result := '';
  try
    // Only the end of the file: the trailer, then the text before it
    F := TFileStream.Create(AExe, fmOpenRead or fmShareDenyNone);
    try
      if F.Size < TrailerSize then
        Exit;
      SetLength(Tail, TrailerSize);
      F.Position := F.Size - TrailerSize;
      F.ReadBuffer(Tail[0], TrailerSize);
      for I := 0 to 7 do
        if Tail[4 + I] <> Magic[I] then
          Exit;
      Len := Integer(Tail[0]) or (Integer(Tail[1]) shl 8) or (Integer(Tail[2]) shl 16) or
        (Integer(Tail[3]) shl 24);
      if (Len <= 0) or (Len > MaxConfigSize) or (Len > F.Size - TrailerSize) then
        Exit;
      SetLength(Tail, Len);
      F.Position := F.Size - TrailerSize - Len;
      F.ReadBuffer(Tail[0], Len);
      Result := TEncoding.UTF8.GetString(Tail);
    finally
      F.Free;
    end;
  except
    Result := '';  // unreadable: behave like a plain Reach.exe
  end;
end;

procedure WriteEmbeddedExe(const ASource, ADest, AConfig: string);
var
  Data, Text: TBytes;
  Start: Int64;
  Len: Integer;
  F: TFileStream;
  Trailer: array[0..TrailerSize - 1] of Byte;
  I: Integer;
begin
  F := TFileStream.Create(ASource, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Data, Integer(F.Size));
    if F.Size > 0 then
      F.ReadBuffer(Data[0], Integer(F.Size));
  finally
    F.Free;
  end;
  // A copy that already has settings: replace them
  Start := FindConfig(Data, Len);
  if Start >= 0 then
    SetLength(Data, Integer(Start));
  Text := TEncoding.UTF8.GetBytes(AConfig);
  if Length(Text) > MaxConfigSize then
    raise Exception.Create('The settings to build in are too large');
  Len := Length(Text);
  Trailer[0] := Byte(Len and $FF);
  Trailer[1] := Byte((Len shr 8) and $FF);
  Trailer[2] := Byte((Len shr 16) and $FF);
  Trailer[3] := Byte((Len shr 24) and $FF);
  for I := 0 to 7 do
    Trailer[4 + I] := Magic[I];
  F := TFileStream.Create(ADest, fmCreate);
  try
    if Length(Data) > 0 then
      F.WriteBuffer(Data[0], Length(Data));
    if Len > 0 then
      F.WriteBuffer(Text[0], Len);
    F.WriteBuffer(Trailer[0], TrailerSize);
  finally
    F.Free;
  end;
end;

function EmbeddedConfig: TMemIniFile;
var
  L: TStringList;
begin
  if GConfig = nil then
  begin
    GConfig := TMemIniFile.Create('');
    L := TStringList.Create;
    try
      L.Text := ReadEmbeddedText(ParamStr(0));
      GConfig.SetStrings(L);
    finally
      L.Free;
    end;
  end;
  Result := GConfig;
end;

initialization

finalization
  FreeAndNil(GConfig);

end.
