unit ReachRegister;

{ The "Register for a license" window, with three choices:

  - Home: private use on 1 PC with a personal e-mail address; free (the key
    comes back at once) or paid.
  - Business: a paid key for the company's PCs, with the company's own e-mail
    domain.
  - Corporate (server): your own Reach Out Relay server, with your company name
    and logo, issuing Pro keys for a number of PCs itself. Corporate is exactly
    this, the version with its own server; it is not a separate key tier.

  Each choice says what you get and what it costs (prices come from the
  server). Paid orders go to the owner, who approves them in Reach Out Relay
  server Manager once the invoice is paid; Reach Out then picks up a key by
  itself, and a server license is e-mailed. Built in code, so there is no .dfm. }

interface

uses
  System.SysUtils, System.Classes, System.UITypes, System.NetEncoding, System.Math, System.StrUtils,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Dialogs,
  ReachTheme, ReachMailDomains;

type
  TRegistration = record
    Company: Boolean;     // a company (key for several PCs) or a person
    Server: Boolean;      // an own Reach Out Relay server (Company is True too)
    Paid: Boolean;        // a paid license, or the free one
    Seats: Integer;       // PCs, for a company or a server
    Name: string;
    CompanyName: string;
    Email: string;
    Phone: string;
    ServerID: string;     // a server order: its server ID, when already known
    Term: Integer;        // years: 1, 2 or 5; 0 = lifetime
    Prices: string;       // from the server: currency, 16 prices, download link
  end;

/// Shows the window; True with AReg filled in when the person clicks Send.
function AskRegistration(var AReg: TRegistration): Boolean;

/// What is ordered, in words: "Paid company license for 5 PCs, 2 years: EUR 245.00".
function OrderSummary(const AReg: TRegistration): string;

/// The REGISTER line for the relay (fields cut to fit one datagram).
function RegisterCommand(const AReg: TRegistration; const AMachine: string): string;

implementation

const
  TermNames: array[0..3] of string = ('1 year', '2 years', '5 years', 'lifetime');

type
  TRegisterForm = class(TForm)
  private
    FPerson, FCompany, FServer, FFree, FPaid: TRadioButton;
    FWhat: TLabel;            // what you get with the chosen kind
    FSeats, FName, FCompanyName, FEmail, FPhone, FServerID: TEdit;
    FSeatsCaption, FSeatsLabel, FServerIDCaption: TLabel;
    FMailHint: TLabel;        // which e-mail address this kind of license needs
    FTerms: array[0..3] of TRadioButton;  // 1, 2, 5 years, lifetime
    FTermPanel: TPanel;
    FTotal: TLabel;
    FNext: TLabel;            // what happens after Send
    FPrices: TArray<string>;
    procedure UpdatePrices(Sender: TObject);
    procedure KindClick(Sender: TObject);
    procedure CheckOk(Sender: TObject; var CanClose: Boolean);
    function AddEdit(ATop: Integer; const ACaption, AText: string;
      out ACaptionLabel: TLabel): TEdit;
    function ChosenTerm: Integer;
  public
    constructor CreateRegister(const R: TRegistration);
  end;

function Cut(const S: string; AMax: Integer): string;
begin
  // No field separators, and short enough for one network packet
  Result := Trim(StringReplace(S, '|', '/', [rfReplaceAll]));
  if Length(Result) > AMax then
    SetLength(Result, AMax);
end;

function PriceAt(const APrices: TArray<string>; AIndex: Integer;
  out AValue: Double): Boolean;
begin
  // APrices: currency, home 1/2/5/life, business per PC 1/2/5/life, server
  // base fee 1/2/5/life, server per PC 1/2/5/life, download link
  Result := (AIndex < Length(APrices)) and
    TryStrToFloat(APrices[AIndex], AValue, TFormatSettings.Invariant) and (AValue >= 0);
  if not Result then
    AValue := 0;
end;

function TermIndex(ATerm: Integer): Integer;
begin
  case ATerm of
    0: Result := 3;
    2: Result := 1;
    5: Result := 2;
  else
    Result := 0;
  end;
end;

/// The price of an order: True with the total and a breakdown, False when the
/// price is on request.
function OrderPrice(const APrices: TArray<string>; AKind, ATermIndex, ASeats: Integer;
  out ATotal: Double; out ADetail: string): Boolean;
var
  Base, PerPC: Double;
  Cur: string;
begin
  // AKind: 0 home, 1 business, 2 server
  if Length(APrices) > 0 then
    Cur := APrices[0]
  else
    Cur := 'EUR';
  ADetail := '';
  ATotal := 0;
  case AKind of
    1:
      begin
        Result := PriceAt(APrices, 5 + ATermIndex, PerPC) and (PerPC > 0);
        ATotal := PerPC * ASeats;
        ADetail := Format('%d PC(s) x %s %.2f', [ASeats, Cur, PerPC]);
      end;
    2:
      begin
        PriceAt(APrices, 9 + ATermIndex, Base);
        PriceAt(APrices, 13 + ATermIndex, PerPC);
        Result := (Base > 0) or (PerPC > 0);
        ATotal := Base + PerPC * ASeats;
        ADetail := Format('base fee %s %.2f + %d PC(s) x %s %.2f', [Cur, Base, ASeats,
          Cur, PerPC]);
      end;
  else
    Result := PriceAt(APrices, 1 + ATermIndex, PerPC) and (PerPC > 0);
    ATotal := PerPC;
  end;
end;

function OrderSummary(const AReg: TRegistration): string;
var
  T, Kind: Integer;
  Total: Double;
  Detail: string;
  P: TArray<string>;
begin
  if not (AReg.Paid or AReg.Company or AReg.Server) then
    Exit('Free home license for 1 PC, never expires');
  T := TermIndex(AReg.Term);
  if AReg.Server then
  begin
    Kind := 2;
    Result := Format('Corporate: own Reach Out Relay server for %d PCs, %s',
      [AReg.Seats, TermNames[T]]);
  end
  else if AReg.Company then
  begin
    Kind := 1;
    Result := Format('Business license for %d PCs, %s', [AReg.Seats, TermNames[T]]);
  end
  else
  begin
    Kind := 0;
    Result := 'Paid home license for 1 PC, ' + TermNames[T];
  end;
  P := AReg.Prices.Split([' ']);
  if OrderPrice(P, Kind, T, Max(AReg.Seats, 1), Total, Detail) then
    Result := Result + Format(': %s %.2f', [P[0], Total])
  else
    Result := Result + ': price on request';
end;

function RegisterCommand(const AReg: TRegistration; const AMachine: string): string;
var
  Kind, Plan, Text, B64: string;
begin
  if AReg.Server then
    Kind := 'server'
  else if AReg.Company then
    Kind := 'company'
  else
    Kind := 'person';
  if AReg.Paid or AReg.Company or AReg.Server then
    Plan := 'paid'
  else
    Plan := 'free';
  Text := Kind + '|' + Plan + '|' + IntToStr(AReg.Seats) + '|' + Cut(AReg.Name, 60) +
    '|' + Cut(AReg.CompanyName, 60) + '|' + Cut(AReg.Email, 80) + '|' +
    Cut(AReg.Phone, 30) + '|' + AMachine + '|' + IntToStr(AReg.Term) + '|' +
    Cut(AReg.ServerID, 24);
  B64 := TNetEncoding.Base64.EncodeBytesToString(TEncoding.UTF8.GetBytes(Text));
  B64 := StringReplace(B64, #13, '', [rfReplaceAll]);
  B64 := StringReplace(B64, #10, '', [rfReplaceAll]);
  Result := 'REGISTER ' + B64;
end;

function AskRegistration(var AReg: TRegistration): Boolean;
var
  F: TRegisterForm;
begin
  F := TRegisterForm.CreateRegister(AReg);
  try
    Result := F.ShowModal = mrOk;
    if Result then
    begin
      AReg.Server := F.FServer.Checked;
      AReg.Company := F.FCompany.Checked or AReg.Server;
      AReg.Paid := F.FPaid.Checked or AReg.Company;
      AReg.Seats := StrToIntDef(Trim(F.FSeats.Text), 1);
      if not AReg.Company then
        AReg.Seats := 1;
      AReg.Name := Trim(F.FName.Text);
      AReg.CompanyName := Trim(F.FCompanyName.Text);
      AReg.Email := Trim(F.FEmail.Text);
      AReg.Phone := Trim(F.FPhone.Text);
      AReg.ServerID := '';
      if AReg.Server then
        AReg.ServerID := Trim(F.FServerID.Text);
      AReg.Term := F.ChosenTerm;
      if not AReg.Paid then
        AReg.Term := 0;  // the free license does not expire
    end;
  finally
    F.Free;
  end;
end;

{ TRegisterForm }

function TRegisterForm.AddEdit(ATop: Integer; const ACaption, AText: string;
  out ACaptionLabel: TLabel): TEdit;
begin
  ACaptionLabel := TLabel.Create(Self);
  ACaptionLabel.Parent := Self;
  ACaptionLabel.SetBounds(20, ATop + 3, 125, 15);
  ACaptionLabel.Caption := ACaption;
  Result := TEdit.Create(Self);
  Result.Parent := Self;
  Result.SetBounds(150, ATop, 330, 23);
  Result.Text := AText;
end;

function TRegisterForm.ChosenTerm: Integer;
begin
  if FTerms[1].Checked then
    Result := 2
  else if FTerms[2].Checked then
    Result := 5
  else if FTerms[3].Checked then
    Result := 0
  else
    Result := 1;
end;

constructor TRegisterForm.CreateRegister(const R: TRegistration);
var
  Grp: TPanel;
  L: TLabel;
  B: TButton;
  I: Integer;
begin
  inherited CreateNew(nil);
  Caption := 'Register for a Reach Out license';
  BorderStyle := bsDialog;
  Position := poMainFormCenter;
  Font.Name := 'Segoe UI';
  Font.Height := -12;
  ClientWidth := 500;
  ClientHeight := 720;
  OnCloseQuery := CheckOk;
  FPrices := R.Prices.Split([' ']);

  L := TLabel.Create(Self);
  L.Parent := Self;
  L.AutoSize := False;
  L.WordWrap := True;
  L.SetBounds(20, 14, 460, 20);
  L.Caption := 'What would you like?';
  L.Font.Style := [fsBold];

  // Home / Business / Server
  Grp := TPanel.Create(Self);
  Grp.Parent := Self;
  Grp.BevelOuter := bvNone;
  Grp.SetBounds(20, 38, 460, 24);
  FPerson := TRadioButton.Create(Self);
  FPerson.Parent := Grp;
  FPerson.SetBounds(0, 2, 150, 19);
  FPerson.Caption := 'Home (private use)';
  FPerson.Checked := not R.Company and not R.Server;
  FPerson.OnClick := KindClick;
  FCompany := TRadioButton.Create(Self);
  FCompany.Parent := Grp;
  FCompany.SetBounds(160, 2, 110, 19);
  FCompany.Caption := 'Business';
  FCompany.Checked := R.Company and not R.Server;
  FCompany.OnClick := KindClick;
  FServer := TRadioButton.Create(Self);
  FServer.Parent := Grp;
  FServer.SetBounds(280, 2, 180, 19);
  FServer.Caption := 'Corporate (own server)';
  FServer.Checked := R.Server;
  FServer.OnClick := KindClick;

  // Free / paid (home only)
  Grp := TPanel.Create(Self);
  Grp.Parent := Self;
  Grp.BevelOuter := bvNone;
  Grp.SetBounds(20, 66, 460, 24);
  FFree := TRadioButton.Create(Self);
  FFree.Parent := Grp;
  FFree.SetBounds(0, 2, 150, 19);
  FFree.Caption := 'Free license';
  FFree.Checked := not R.Paid;
  FFree.OnClick := UpdatePrices;
  FPaid := TRadioButton.Create(Self);
  FPaid.Parent := Grp;
  FPaid.SetBounds(160, 2, 200, 19);
  FPaid.Caption := 'Paid license (Pro)';
  FPaid.Checked := R.Paid;
  FPaid.OnClick := UpdatePrices;

  // What you get
  FWhat := TLabel.Create(Self);
  FWhat.Parent := Self;
  FWhat.AutoSize := False;
  FWhat.WordWrap := True;
  FWhat.SetBounds(20, 98, 460, 110);

  FSeats := AddEdit(216, 'Number of PCs', IntToStr(Max(R.Seats, 1)), FSeatsCaption);
  FSeats.NumbersOnly := True;
  FSeats.OnChange := UpdatePrices;
  FSeatsLabel := TLabel.Create(Self);
  FSeatsLabel.Parent := Self;
  FSeatsLabel.SetBounds(150, 242, 330, 15);
  FSeatsLabel.Font.Color := clGrayText;
  FName := AddEdit(266, 'Your name', R.Name, L);
  FCompanyName := AddEdit(298, 'Company', R.CompanyName, L);
  FEmail := AddEdit(330, 'E-mail', R.Email, L);
  FPhone := AddEdit(362, 'Phone', R.Phone, L);
  FServerID := AddEdit(394, 'Server ID (if known)', R.ServerID, FServerIDCaption);
  FServerID.TextHint := 'can be sent later: Manager, Settings tab';
  FMailHint := TLabel.Create(Self);
  FMailHint.Parent := Self;
  FMailHint.AutoSize := False;
  FMailHint.WordWrap := True;
  FMailHint.SetBounds(150, 422, 330, 32);
  FMailHint.Font.Color := clGrayText;

  // How long, with the price of each (from the server)
  FTermPanel := TPanel.Create(Self);
  FTermPanel.Parent := Self;
  FTermPanel.BevelOuter := bvNone;
  FTermPanel.SetBounds(20, 460, 460, 104);
  L := TLabel.Create(Self);
  L.Parent := FTermPanel;
  L.SetBounds(0, 0, 200, 15);
  L.Caption := 'How long:';
  L.Font.Style := [fsBold];
  for I := 0 to 3 do
  begin
    FTerms[I] := TRadioButton.Create(Self);
    FTerms[I].Parent := FTermPanel;
    FTerms[I].SetBounds(0, 20 + I * 20, 460, 19);
  end;
  case R.Term of
    2: FTerms[1].Checked := True;
    5: FTerms[2].Checked := True;
    0: FTerms[3].Checked := True;
  else
    FTerms[0].Checked := True;
  end;
  FTotal := TLabel.Create(Self);
  FTotal.Parent := Self;
  FTotal.AutoSize := False;
  FTotal.WordWrap := True;
  FTotal.SetBounds(20, 566, 460, 34);
  FTotal.Font.Style := [fsBold];
  FNext := TLabel.Create(Self);
  FNext.Parent := Self;
  FNext.AutoSize := False;
  FNext.WordWrap := True;
  FNext.SetBounds(20, 602, 460, 64);

  L := TLabel.Create(Self);
  L.Parent := Self;
  L.AutoSize := False;
  L.WordWrap := True;
  L.SetBounds(20, 668, 290, 34);
  L.Font.Color := clGrayText;
  L.Caption := 'These details go to the owner of the Reach Out server, only to ' +
    'issue and manage your license.';
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(316, 676, 80, 27);
  B.Caption := 'Send';
  B.Default := True;
  B.ModalResult := mrOk;
  B := TButton.Create(Self);
  B.Parent := Self;
  B.SetBounds(402, 676, 80, 27);
  B.Caption := 'Cancel';
  B.Cancel := True;
  B.ModalResult := mrCancel;

  // Only now: every label the click handlers fill exists
  for I := 0 to 3 do
    FTerms[I].OnClick := UpdatePrices;
  KindClick(nil);
  ThemeForm(Self);
end;

procedure TRegisterForm.UpdatePrices(Sender: TObject);
var
  I, Seats, Kind: Integer;
  Total: Double;
  Cur, S, Detail, Download: string;
  Paid: Boolean;
begin
  if FTermPanel = nil then
    Exit;
  if FServer.Checked then
    Kind := 2
  else if FCompany.Checked then
    Kind := 1
  else
    Kind := 0;
  Paid := FPaid.Checked or (Kind > 0);
  if Length(FPrices) > 0 then
    Cur := FPrices[0]
  else
    Cur := 'EUR';
  Seats := Max(StrToIntDef(Trim(FSeats.Text), 1), 1);
  if Kind = 0 then
    Seats := 1;
  // Each term with its price for this order
  for I := 0 to 3 do
  begin
    S := TermNames[I];
    S := UpperCase(Copy(S, 1, 1)) + Copy(S, 2, MaxInt);
    if OrderPrice(FPrices, Kind, I, Seats, Total, Detail) then
      S := S + Format(' - %s %.2f', [Cur, Total])
    else
      S := S + ' - price on request';
    FTerms[I].Caption := S;
  end;
  FTermPanel.Visible := Paid;
  if not Paid then
    FTotal.Caption := 'Free home license: no cost, never expires.'
  else if OrderPrice(FPrices, Kind, TermIndex(ChosenTerm), Seats, Total, Detail) then
  begin
    FTotal.Caption := Format('Total: %s %.2f excl. VAT', [Cur, Total]);
    if Detail <> '' then
      FTotal.Caption := FTotal.Caption + ' (' + Detail + ')';
  end
  else
    FTotal.Caption := 'The price will be sent to you.';
  if Kind = 2 then
  begin
    Download := '';
    if (Length(FPrices) > 17) and (FPrices[17] <> '-') and (FPrices[17] <> '') then
      Download := ' The e-mail also says where to download the server setup.';
    FNext.Caption := 'What happens after Send: 1. you receive an invoice by e-mail. ' +
      '2. Once it is paid, you get your server license by e-mail.' + Download +
      ' 3. Install the server, enter the license in its Manager, and point Reach Out ' +
      'on your PCs to your server.';
  end
  else if Paid then
    FNext.Caption := 'What happens after Send: 1. you receive an invoice by e-mail. ' +
      '2. Once it is paid, your license is approved. 3. You get the license key by ' +
      'e-mail and Reach Out switches to it by itself. Until then you keep using ' +
      'the free license.'
  else
    FNext.Caption := 'What happens after Send: your free home license is active ' +
      'right away, and you also get the key by e-mail.';
end;

procedure TRegisterForm.KindClick(Sender: TObject);
var
  Home, Server: Boolean;
begin
  Home := FPerson.Checked;
  Server := FServer.Checked;
  // Business and server are always paid, for a number of PCs
  FSeats.Enabled := not Home;
  FSeatsCaption.Enabled := not Home;
  FSeatsLabel.Enabled := not Home;
  FFree.Enabled := Home;
  if not Home then
    FPaid.Checked := True;
  FServerID.Visible := Server;
  FServerIDCaption.Visible := Server;
  if Server then
  begin
    FSeatsCaption.Caption := 'Helper PCs (Pro)';
    FSeatsLabel.Caption := 'Your helpers'' PCs; PCs you help do not count.';
    FWhat.Caption := 'Corporate: your own Reach Out server. You run the Reach Out Relay ' +
      'server on your own Windows server (a VPS works well): your helpers and ' +
      'customers connect through it, it shows your company name and logo in Reach ' +
      'Out on every PC, also on the PC being helped, and you issue the paid keys ' +
      'for your own PCs yourself, with all Pro features (unattended access, synced ' +
      'saved IDs, session recording). It costs a base fee plus a price per PC.';
    FMailHint.Caption := 'Your company e-mail address (name@yourcompany.com), not ' +
      'Gmail, Hotmail or the like.';
  end
  else if not Home then
  begin
    FSeatsCaption.Caption := 'Number of PCs';
    FSeatsLabel.Caption := 'One key for your company, working on this many PCs.';
    FWhat.Caption := 'Business: one license key for your company''s PCs, with all ' +
      'Pro features: unattended access to your own PCs (connect any time, also when ' +
      'nobody is there), saved IDs synced between your helpers'' PCs, and session ' +
      'recording. Attended help with permission, chat, files, sound and several ' +
      'screens are included as always. Priced per PC; one business license per ' +
      'company.';
    FMailHint.Caption := 'Your company e-mail address (name@yourcompany.com), not ' +
      'Gmail, Hotmail or the like. One business license per company.';
  end
  else
  begin
    FSeatsCaption.Caption := 'Number of PCs';
    FSeatsLabel.Caption := 'A home license is for 1 PC.';
    FWhat.Caption := 'Home: for private use on 1 PC. Free: get help and help ' +
      'others with permission, with chat, files, sound and several screens. Paid ' +
      '(Pro) adds unattended access to your own PCs (connect any time, also when ' +
      'nobody is there), saved IDs synced between your PCs, and session recording.';
    FMailHint.Caption := 'Your personal e-mail address: Gmail, Outlook.com, ' +
      'Hotmail, Yahoo, iCloud or your internet provider. One per person.';
  end;
  UpdatePrices(nil);
end;

procedure TRegisterForm.CheckOk(Sender: TObject; var CanClose: Boolean);
var
  Msg, ID: string;
  Business: Boolean;
begin
  if ModalResult <> mrOk then
    Exit;
  Business := FCompany.Checked or FServer.Checked;
  ID := StringReplace(StringReplace(Trim(FServerID.Text), '-', '', [rfReplaceAll]),
    ' ', '', [rfReplaceAll]);
  Msg := '';
  if Trim(FName.Text) = '' then
    Msg := 'Fill in your name.'
  else if not IsValidEmail(FEmail.Text) then
    Msg := 'Fill in a valid e-mail address.'
  else if FPerson.Checked and not IsPersonalDomain(MailDomain(FEmail.Text)) then
    Msg := 'A home license needs your personal e-mail address (Gmail, Outlook.com, ' +
      'Hotmail, Live, Yahoo, iCloud or your internet provider). For your work ' +
      'address, choose Business.'
  else if Business and IsPersonalDomain(MailDomain(FEmail.Text)) then
    Msg := 'This needs your company e-mail address (name@yourcompany.com), not ' +
      MailDomain(FEmail.Text) + '. For private use, choose Home.'
  else if Business and (Trim(FCompanyName.Text) = '') then
    Msg := 'Fill in the company name.'
  else if Business and (StrToIntDef(Trim(FSeats.Text), 0) < 1) then
    Msg := 'Fill in the number of PCs.'
  else if FServer.Checked and (ID <> '') and (Length(ID) <> 16) then
    Msg := 'The server ID has 16 characters (for example 45A4-8141-46E0-8636). ' +
      'Leave it empty if you do not have it yet.';
  if Msg <> '' then
  begin
    MessageDlg(Msg, mtWarning, [mbOK], 0);
    CanClose := False;
  end;
end;

end.
