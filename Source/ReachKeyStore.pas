unit ReachKeyStore;

{ The license key in Reach.ini, kept out of plain sight.

  The key is written encrypted with Windows DPAPI for the signed-in Windows
  user ("dpapi:" + base64), so it cannot be read from or copied out of
  %APPDATA%\Reach\Reach.ini with Notepad, and the file is useless on another
  PC or for another user. Reach Out never shows the whole key either: only its
  first and last characters (MaskLicenseKey).

  A key saved as plain text by an older Reach Out is still read, and written
  encrypted the next time it is saved. }

interface

uses
  Winapi.Windows, System.SysUtils, System.IniFiles, System.NetEncoding;

/// [License] AName from AIni (Key or PreviousKey), decrypted; '' when none.
function ReadLicenseValue(AIni: TCustomIniFile; const AName: string): string;
/// Writes [License] AName encrypted ('' clears it).
procedure WriteLicenseValue(AIni: TCustomIniFile; const AName, AValue: string);
/// Enough of a key to recognise it, not enough to copy it: REACH1-...7KQ2X.
function MaskLicenseKey(const AKey: string): string;

implementation

const
  Prefix = 'dpapi:';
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

var
  // Ties the encrypted value to Reach Out (other programs of the same user
  // that do not know this cannot simply decrypt it)
  Entropy: TBytes;

function EntropyBlob: TDataBlob;
begin
  if Length(Entropy) = 0 then
    Entropy := TEncoding.UTF8.GetBytes('Reach Out license key v1');
  Result.cbData := Length(Entropy);
  Result.pbData := @Entropy[0];
end;

function Protect(const AText: string): string;
var
  InB, OutB, Ent: TDataBlob;
  Plain, Cipher: TBytes;
begin
  Result := '';
  Plain := TEncoding.UTF8.GetBytes(AText);
  if Length(Plain) = 0 then
    Exit;
  InB.cbData := Length(Plain);
  InB.pbData := @Plain[0];
  Ent := EntropyBlob;
  if not CryptProtectData(@InB, nil, @Ent, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, @OutB) then
    Exit;
  try
    SetLength(Cipher, OutB.cbData);
    Move(OutB.pbData^, Cipher[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  Result := TNetEncoding.Base64.EncodeBytesToString(Cipher);
  Result := StringReplace(Result, #13, '', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '', [rfReplaceAll]);
end;

function Unprotect(const AText: string): string;
var
  InB, OutB, Ent: TDataBlob;
  Cipher, Plain: TBytes;
begin
  Result := '';
  try
    Cipher := TNetEncoding.Base64.DecodeStringToBytes(AText);
  except
    Exit;
  end;
  if Length(Cipher) = 0 then
    Exit;
  InB.cbData := Length(Cipher);
  InB.pbData := @Cipher[0];
  Ent := EntropyBlob;
  if not CryptUnprotectData(@InB, nil, @Ent, nil, nil, CRYPTPROTECT_UI_FORBIDDEN, @OutB) then
    Exit;
  try
    SetLength(Plain, OutB.cbData);
    if OutB.cbData > 0 then
      Move(OutB.pbData^, Plain[0], OutB.cbData);
  finally
    LocalFree(HLOCAL(OutB.pbData));
  end;
  Result := TEncoding.UTF8.GetString(Plain);
end;

function ReadLicenseValue(AIni: TCustomIniFile; const AName: string): string;
var
  Raw: string;
begin
  Raw := Trim(AIni.ReadString('License', AName, ''));
  if Raw.StartsWith(Prefix, True) then
    Result := Trim(Unprotect(Copy(Raw, Length(Prefix) + 1, MaxInt)))
  else
    Result := Raw;  // plain text from an older Reach Out (or the free key)
end;

procedure WriteLicenseValue(AIni: TCustomIniFile; const AName, AValue: string);
var
  Enc: string;
begin
  if Trim(AValue) = '' then
  begin
    AIni.WriteString('License', AName, '');
    Exit;
  end;
  Enc := Protect(Trim(AValue));
  if Enc <> '' then
    AIni.WriteString('License', AName, Prefix + Enc)
  else
    AIni.WriteString('License', AName, Trim(AValue));  // DPAPI unavailable
end;

function MaskLicenseKey(const AKey: string): string;
begin
  if Length(AKey) <= 12 then
    Result := AKey
  else
    Result := Copy(AKey, 1, 7) + '...' + Copy(AKey, Length(AKey) - 4, 5);
end;

end.
