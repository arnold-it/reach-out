unit ReachUpdateFile;

{ The update file that tells every Reach Out about a new version.

  The vendor's relay (relay.arnoldit.nl) signs it with its private key when
  Arnold makes it in Reach Out Relay server Manager (Settings > Reach Out
  updates); Reach Out checks the signature against the vendor's public key,
  which is built into every Reach Out. So nobody else can push an update,
  also not someone who takes over the web site: a changed file or a changed
  Reach.exe is simply refused.

  The file is plain text, one value per line:

    REACHUPDATE1
    build=57
    size=4194304
    sha256=<64 hex digits of Reach.exe>
    url=https://arnoldit.nl/downloads/reach/Reach.exe
    sig=<hex of the ECDSA P-256 signature>

  The signature covers "REACHUPDATE1|build|size|sha256|url". Shared by the
  relay (signing) and Reach Out (checking). }

interface

uses
  System.SysUtils, System.Classes, ReachCrypto;

const
  /// Public key of the vendor's relay; the same as VendorPublicKeyHex in
  /// Reach Relay\RelayLicenses.pas. Only that relay can sign updates.
  UpdateVendorKeyHex =
    'E339B665977D88D854F8AD2E9AF76440681ADE5EF91FCFD58F5F99EE4EC0814F' +
    '56E54EAE695E4B7D2CD61F29862C3F430FE9D73BCB1CD682E246E779AF48A194';

type
  TUpdateInfo = record
    Build: Integer;
    Size: Int64;
    Sha256: string;   // lowercase hex
    Url: string;
  end;

/// The signed update file text (relay side; AKey is the vendor relay's key).
function MakeUpdateFile(AKey: TEcdsaKey; const AInfo: TUpdateInfo): string;

/// Reads and checks an update file: True only when it is complete and signed
/// by the vendor's relay. AWhy says what is wrong otherwise.
function ParseUpdateFile(const AText: string; out AInfo: TUpdateInfo;
  out AWhy: string): Boolean;

implementation

const
  Header = 'REACHUPDATE1';

function SignedText(const AInfo: TUpdateInfo): string;
begin
  Result := Header + '|' + IntToStr(AInfo.Build) + '|' + IntToStr(AInfo.Size) + '|' +
    LowerCase(AInfo.Sha256) + '|' + AInfo.Url;
end;

function MakeUpdateFile(AKey: TEcdsaKey; const AInfo: TUpdateInfo): string;
var
  Sig: TBytes;
begin
  if AInfo.Build <= 0 then
    raise Exception.Create('The build number must be above 0 (turn on "Auto ' +
      'increment build number" under Project > Options > Version Info)');
  if (Length(AInfo.Sha256) <> 64) or (AInfo.Size <= 0) then
    raise Exception.Create('The file size or SHA-256 is missing');
  if not AInfo.Url.StartsWith('https://', True) then
    raise Exception.Create('The download address must start with https://');
  Sig := AKey.Sign(TextBytes(SignedText(AInfo)));
  Result := Header + sLineBreak +
    'build=' + IntToStr(AInfo.Build) + sLineBreak +
    'size=' + IntToStr(AInfo.Size) + sLineBreak +
    'sha256=' + LowerCase(AInfo.Sha256) + sLineBreak +
    'url=' + AInfo.Url + sLineBreak +
    'sig=' + BytesToHex(Sig) + sLineBreak;
end;

function ParseUpdateFile(const AText: string; out AInfo: TUpdateInfo;
  out AWhy: string): Boolean;
var
  L: TStringList;
  Sig: TBytes;
  Key: TEcdsaKey;
begin
  Result := False;
  AInfo := Default(TUpdateInfo);
  AWhy := '';
  L := TStringList.Create;
  try
    L.Text := AText;
    if (L.Count = 0) or (Trim(L[0]) <> Header) then
    begin
      AWhy := 'not a Reach Out update file';
      Exit;
    end;
    AInfo.Build := StrToIntDef(Trim(L.Values['build']), 0);
    AInfo.Size := StrToInt64Def(Trim(L.Values['size']), 0);
    AInfo.Sha256 := LowerCase(Trim(L.Values['sha256']));
    AInfo.Url := Trim(L.Values['url']);
    if (AInfo.Build <= 0) or (AInfo.Size <= 0) or (Length(AInfo.Sha256) <> 64) or
       not AInfo.Url.StartsWith('https://', True) then
    begin
      AWhy := 'the update file is incomplete';
      Exit;
    end;
    try
      Sig := HexToBytes(Trim(L.Values['sig']));
    except
      Sig := nil;
    end;
    if Length(Sig) = 0 then
    begin
      AWhy := 'the update file is not signed';
      Exit;
    end;
    Key := TEcdsaKey.CreateFromPublic(HexToBytes(UpdateVendorKeyHex));
    try
      Result := Key.Verify(TextBytes(SignedText(AInfo)), Sig);
    finally
      Key.Free;
    end;
    if not Result then
      AWhy := 'the signature of the update file is not valid';
  finally
    L.Free;
  end;
end;

end.
