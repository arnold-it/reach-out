unit ReachMailDomains;

{ Which e-mail addresses count as personal (home) addresses, shared by Reach
  Out and the relay.

  - A home license must be registered with a personal address: Gmail,
    Outlook.com / Hotmail / Live, Yahoo, iCloud, an internet provider's
    address and so on.
  - A business license must use the company's own domain, never one of
    these, and each company domain gets one business key.

  Reach Out uses DefaultPersonalDomains for a quick check in the registration
  window. The relay has the final say, with its own copy of the list
  (PersonalMailDomains.txt in its data folder) that the owner can edit in
  Reach Out Relay server Manager. An entry "name.*" matches that name under
  any top-level domain (hotmail.com, hotmail.nl, hotmail.co.uk...). }

interface

uses
  System.SysUtils, System.StrUtils;

const
  DefaultPersonalDomains: array[0..71] of string = (
    // International
    'gmail.com', 'googlemail.com', 'hotmail.*', 'outlook.*', 'live.*', 'msn.com',
    'windowslive.com', 'passport.com', 'yahoo.*', 'ymail.com', 'rocketmail.com',
    'aol.*', 'aim.com', 'icloud.com', 'me.com', 'mac.com', 'gmx.*', 'mail.com',
    'email.com', 'protonmail.com', 'protonmail.ch', 'proton.me', 'pm.me',
    'tutanota.com', 'tutanota.de', 'tuta.io', 'zoho.com', 'yandex.*', 'mail.ru',
    'fastmail.com', 'hushmail.com', 'inbox.com',
    // Germany, France, Italy, United Kingdom, Belgium
    'web.de', 't-online.de', 'freenet.de', 'laposte.net', 'orange.fr', 'free.fr',
    'sfr.fr', 'wanadoo.*', 'libero.it', 'virgilio.it', 'btinternet.com', 'sky.com',
    'virginmedia.com', 'telenet.be', 'skynet.be', 'proximus.be',
    // The Netherlands: internet providers' addresses
    'ziggo.nl', 'kpnmail.nl', 'kpnplanet.nl', 'planet.nl', 'home.nl', 'hetnet.nl',
    'chello.nl', 'upcmail.nl', 'casema.nl', 'quicknet.nl', 'xs4all.nl', 'telfort.nl',
    'tele2.nl', 'online.nl', 'zeelandnet.nl', 'caiway.nl', 'solcon.nl', 'freedom.nl',
    'kabelfoon.nl', 'onsbrabantnet.nl', 'hccnet.nl', 'wxs.nl', 'versatel.nl',
    'zonnet.nl');

/// The part after the @, lower case; '' when there is none.
function MailDomain(const AEmail: string): string;
/// True for something that looks like name@domain.tld.
function IsValidEmail(const AEmail: string): Boolean;
/// One address per mailbox: lower case, "+tag" removed, and the dots that
/// Gmail ignores removed. Used to give each person one home license.
function NormalizeEmail(const AEmail: string): string;
/// True when ADomain is in AList (entries may be "name.*").
function DomainInList(const ADomain: string; const AList: array of string): Boolean;
/// True when ADomain is a personal (home) domain by the built-in list.
function IsPersonalDomain(const ADomain: string): Boolean;

implementation

function MailDomain(const AEmail: string): string;
var
  At: Integer;
begin
  At := LastDelimiter('@', AEmail);
  if At = 0 then
    Exit('');
  Result := LowerCase(Trim(Copy(AEmail, At + 1, MaxInt)));
end;

function IsValidEmail(const AEmail: string): Boolean;
var
  S, Domain: string;
  At: Integer;
begin
  S := Trim(AEmail);
  At := LastDelimiter('@', S);
  Domain := MailDomain(S);
  Result := (At > 1) and (Pos(' ', S) = 0) and (Pos('.', Domain) > 1) and
    not EndsStr('.', Domain) and (Length(S) <= 120);
end;

function NormalizeEmail(const AEmail: string): string;
var
  Local, Domain: string;
  At, Plus: Integer;
begin
  Result := LowerCase(Trim(AEmail));
  At := LastDelimiter('@', Result);
  if At = 0 then
    Exit;
  Local := Copy(Result, 1, At - 1);
  Domain := Copy(Result, At + 1, MaxInt);
  Plus := Pos('+', Local);
  if Plus > 1 then
    Local := Copy(Local, 1, Plus - 1);
  if (Domain = 'gmail.com') or (Domain = 'googlemail.com') then
  begin
    Local := StringReplace(Local, '.', '', [rfReplaceAll]);
    Domain := 'gmail.com';
  end;
  Result := Local + '@' + Domain;
end;

function DomainInList(const ADomain: string; const AList: array of string): Boolean;
var
  Entry, D: string;
begin
  D := LowerCase(Trim(ADomain));
  if D = '' then
    Exit(False);
  for Entry in AList do
  begin
    if (Entry = '') or (Entry[1] = ';') then
      Continue;
    if EndsStr('.*', Entry) then
    begin
      // "hotmail.*": hotmail.com, hotmail.nl, hotmail.co.uk...
      if StartsStr(Copy(Entry, 1, Length(Entry) - 1), D) then
        Exit(True);
    end
    else if SameText(Entry, D) then
      Exit(True);
  end;
  Result := False;
end;

function IsPersonalDomain(const ADomain: string): Boolean;
begin
  Result := DomainInList(ADomain, DefaultPersonalDomains);
end;

end.
