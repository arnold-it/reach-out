unit ReachHistory;

{ The session history window: who this PC helped (or was helped by), when,
  how long, and what went across. It shows Sessions.csv, which every session
  adds a line to when it ends (see ReachTools.WriteReport). The form is built
  in code, so it has no .dfm. }

interface

uses
  Winapi.Windows, Winapi.ShellAPI, System.SysUtils, System.Classes,
  System.Generics.Collections, System.IniFiles, Vcl.Forms, Vcl.Controls,
  Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Dialogs, System.UITypes,
  System.Zip, ReachTools, ReachNet, ReachTheme;

type
  THistoryForm = class(TForm)
  private
    FList: TListView;
    FOnlyHelped: TCheckBox;
    FCount: TLabel;
    FUserIni: string;
    procedure LoadList;
    procedure FilterClick(Sender: TObject);
    procedure ExportClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    function Rows: TArray<TArray<string>>;
  public
    /// AUserIni: %APPDATA%\Reach\Reach.ini, for the names given to saved IDs.
    constructor CreateHistory(AOwner: TComponent; const AUserIni: string);
  end;

/// Shows the session history (one window, brought to the front if open).
procedure ShowSessionHistory(const AUserIni: string);

implementation

var
  GHistory: THistoryForm;

procedure ShowSessionHistory(const AUserIni: string);
begin
  if GHistory = nil then
    GHistory := THistoryForm.CreateHistory(Application, AUserIni)
  else
    GHistory.LoadList;  // pick up sessions that ended since
  GHistory.Show;
  GHistory.BringToFront;
end;

constructor THistoryForm.CreateHistory(AOwner: TComponent; const AUserIni: string);

  procedure AddColumn(const ACaption: string; AWidth: Integer);
  begin
    with FList.Columns.Add do
    begin
      Caption := ACaption;
      Width := AWidth;
    end;
  end;

var
  Bar: TPanel;
  B: TButton;
begin
  inherited CreateNew(AOwner);
  FUserIni := AUserIni;
  Caption := 'Session history';
  Width := 980;
  Height := 520;
  Position := poOwnerFormCenter;

  Bar := TPanel.Create(Self);
  Bar.Parent := Self;
  Bar.Align := alTop;
  Bar.Height := 40;
  Bar.BevelOuter := bvNone;

  FOnlyHelped := TCheckBox.Create(Self);
  FOnlyHelped.Parent := Bar;
  FOnlyHelped.SetBounds(12, 11, 260, 19);
  FOnlyHelped.Caption := 'Only sessions where I was the helper';
  FOnlyHelped.OnClick := FilterClick;

  FCount := TLabel.Create(Self);
  FCount.Parent := Bar;
  FCount.SetBounds(290, 13, 300, 15);

  B := TButton.Create(Self);
  B.Parent := Bar;
  B.SetBounds(662, 7, 150, 25);
  B.Anchors := [akTop, akRight];
  B.Caption := 'Export to Excel...';
  B.OnClick := ExportClick;
  B := TButton.Create(Self);
  B.Parent := Bar;
  B.SetBounds(820, 7, 140, 25);
  B.Anchors := [akTop, akRight];
  B.Caption := 'Clear history...';
  B.OnClick := ClearClick;

  FList := TListView.Create(Self);
  FList.Parent := Self;
  FList.Align := alClient;
  FList.ViewStyle := vsReport;
  FList.ReadOnly := True;
  FList.RowSelect := True;
  FList.GridLines := True;
  AddColumn('Start', 120);
  AddColumn('Minutes', 60);
  AddColumn('Role', 60);
  AddColumn('ID', 90);
  AddColumn('Name', 150);
  AddColumn('Computer (user)', 220);
  AddColumn('Files sent', 70);
  AddColumn('Files received', 90);
  AddColumn('Chats', 50);
  LoadList;
  ThemeForm(Self);
end;

procedure THistoryForm.LoadList;
var
  Lines: TStringList;
  Names: TDictionary<string, string>;
  Ini: TIniFile;
  I, N, Shown: Integer;
  F, Remote: TArray<string>;
  Item: TListItem;
  Name, Computer: string;
begin
  FList.Items.BeginUpdate;
  Lines := TStringList.Create;
  Names := TDictionary<string, string>.Create;
  try
    FList.Items.Clear;
    // The names the helper gave to saved IDs
    Ini := TIniFile.Create(FUserIni);
    try
      N := Ini.ReadInteger('Recent', 'Count', 0);
      for I := 0 to N - 1 do
        Names.AddOrSetValue(Ini.ReadString('Recent', 'Id' + IntToStr(I), ''),
          Ini.ReadString('Recent', 'Name' + IntToStr(I), ''));
    finally
      Ini.Free;
    end;
    if FileExists(SessionReportFile) then
      Lines.LoadFromFile(SessionReportFile);  // written as plain ANSI text
    Shown := 0;
    // Newest first; line 0 is the header
    for I := Lines.Count - 1 downto 1 do
    begin
      // Start;End;Minutes;Role;Partner ID;Partner;Remote PC;Files sent;
      // Files received;Chat messages
      F := Lines[I].Split([';']);
      if Length(F) < 10 then
        Continue;
      if FOnlyHelped.Checked and not SameText(F[3], 'Helper') then
        Continue;
      // Remote PC is "computer|user|Windows version"
      Remote := F[6].Split(['|']);
      Computer := '';
      if Length(Remote) >= 2 then
        Computer := Remote[0] + ' (' + Remote[1] + ')';
      if not Names.TryGetValue(F[4], Name) or (Name = '') then
        Name := F[5];
      Item := FList.Items.Add;
      Item.Caption := F[0];
      Item.SubItems.Add(F[2]);
      Item.SubItems.Add(F[3]);
      Item.SubItems.Add(FormatReachID(F[4]));
      Item.SubItems.Add(Name);
      Item.SubItems.Add(Computer);
      Item.SubItems.Add(F[7]);
      Item.SubItems.Add(F[8]);
      Item.SubItems.Add(F[9]);
      Inc(Shown);
    end;
    FCount.Caption := Format('%d sessions', [Shown]);
  finally
    Names.Free;
    Lines.Free;
    FList.Items.EndUpdate;
  end;
end;

procedure THistoryForm.FilterClick(Sender: TObject);
begin
  LoadList;
end;

function THistoryForm.Rows: TArray<TArray<string>>;
var
  Lines: TStringList;
  Names: TDictionary<string, string>;
  Ini: TIniFile;
  I, N: Integer;
  F, Remote: TArray<string>;
  Saved: string;
begin
  // Every session in Sessions.csv, newest first, with all the details:
  // start, end, minutes, role, ID, saved name, partner, computer, user,
  // Windows, files sent, files received, chats
  Result := nil;
  Lines := TStringList.Create;
  Names := TDictionary<string, string>.Create;
  try
    Ini := TIniFile.Create(FUserIni);
    try
      N := Ini.ReadInteger('Recent', 'Count', 0);
      for I := 0 to N - 1 do
        Names.AddOrSetValue(Ini.ReadString('Recent', 'Id' + IntToStr(I), ''),
          Ini.ReadString('Recent', 'Name' + IntToStr(I), ''));
    finally
      Ini.Free;
    end;
    if FileExists(SessionReportFile) then
      Lines.LoadFromFile(SessionReportFile);
    for I := Lines.Count - 1 downto 1 do
    begin
      F := Lines[I].Split([';']);
      if Length(F) < 10 then
        Continue;
      if FOnlyHelped.Checked and not SameText(F[3], 'Helper') then
        Continue;
      Remote := F[6].Split(['|']);
      SetLength(Remote, 3);
      if not Names.TryGetValue(F[4], Saved) then
        Saved := '';
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := TArray<string>.Create(F[0], F[1], F[2], F[3],
        FormatReachID(F[4]), Saved, F[5], Remote[0], Remote[1], Remote[2], F[7], F[8],
        F[9]);
    end;
  finally
    Names.Free;
    Lines.Free;
  end;
end;

function XmlText(const S: string): string;
begin
  Result := StringReplace(S, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '>', '&gt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
end;

function ColName(AIndex: Integer): string;
begin
  Result := Chr(Ord('A') + AIndex);  // up to 26 columns is plenty here
end;

/// Writes a real Excel workbook (.xlsx): a header row in bold, a filter on
/// every column, the header frozen, numbers as numbers.
procedure SaveXlsx(const AFileName: string; const AHeader: array of string;
  const ARows: TArray<TArray<string>>; const ANumeric: array of Integer);
var
  Zip: TZipFile;
  SB: TStringBuilder;
  R, C, V: Integer;
  IsNum: Boolean;

  procedure AddPart(const AName, AXml: string);
  begin
    Zip.Add(TEncoding.UTF8.GetBytes(AXml), AName);
  end;

  function Numeric(ACol: Integer): Boolean;
  var
    N: Integer;
  begin
    for N in ANumeric do
      if N = ACol then
        Exit(True);
    Result := False;
  end;

begin
  if FileExists(AFileName) then
    System.SysUtils.DeleteFile(AFileName);
  Zip := TZipFile.Create;
  SB := TStringBuilder.Create;
  try
    Zip.Open(AFileName, zmWrite);
    AddPart('[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
      '<Default Extension="xml" ContentType="application/xml"/>' +
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>' +
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>' +
      '</Types>');
    AddPart('_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>' +
      '</Relationships>');
    AddPart('xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" ' +
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">' +
      '<sheets><sheet name="Sessions" sheetId="1" r:id="rId1"/></sheets>' +
      '<definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">' +
      'Sessions!$A$1:$' + ColName(High(AHeader)) + '$' + IntToStr(Length(ARows) + 1) +
      '</definedName></definedNames></workbook>');
    AddPart('xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>' +
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>' +
      '</Relationships>');
    // Style 1: bold, light grey fill (the header)
    AddPart('xl/styles.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font>' +
      '<font><b/><sz val="11"/><name val="Calibri"/></font></fonts>' +
      '<fills count="3"><fill><patternFill patternType="none"/></fill>' +
      '<fill><patternFill patternType="gray125"/></fill>' +
      '<fill><patternFill patternType="solid"><fgColor rgb="FFE5E9F0"/></patternFill></fill></fills>' +
      '<borders count="1"><border/></borders>' +
      '<cellStyleXfs count="1"><xf/></cellStyleXfs>' +
      '<cellXfs count="2"><xf/><xf fontId="1" fillId="2" applyFont="1" applyFill="1"/></cellXfs>' +
      '</styleSheet>');

    SB.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    SB.Append('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');
    SB.Append('<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" ' +
      'activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>');
    SB.Append('<cols>');
    for C := 0 to High(AHeader) do
      SB.Append(Format('<col min="%d" max="%d" width="%d" customWidth="1"/>',
        [C + 1, C + 1, 18]));
    SB.Append('</cols><sheetData>');
    // Header
    SB.Append('<row r="1">');
    for C := 0 to High(AHeader) do
      SB.Append(Format('<c r="%s1" t="inlineStr" s="1"><is><t>%s</t></is></c>',
        [ColName(C), XmlText(AHeader[C])]));
    SB.Append('</row>');
    // Sessions
    for R := 0 to High(ARows) do
    begin
      SB.Append(Format('<row r="%d">', [R + 2]));
      for C := 0 to High(ARows[R]) do
      begin
        IsNum := Numeric(C) and TryStrToInt(Trim(ARows[R][C]), V);
        if IsNum then
          SB.Append(Format('<c r="%s%d"><v>%d</v></c>', [ColName(C), R + 2, V]))
        else
          SB.Append(Format('<c r="%s%d" t="inlineStr"><is><t>%s</t></is></c>',
            [ColName(C), R + 2, XmlText(ARows[R][C])]));
      end;
      SB.Append('</row>');
    end;
    SB.Append('</sheetData>');
    SB.Append(Format('<autoFilter ref="A1:%s%d"/>', [ColName(High(AHeader)),
      Length(ARows) + 1]));
    SB.Append('</worksheet>');
    AddPart('xl/worksheets/sheet1.xml', SB.ToString);
    Zip.Close;
  finally
    SB.Free;
    Zip.Free;
  end;
end;

procedure THistoryForm.ExportClick(Sender: TObject);
var
  Dlg: TSaveDialog;
begin
  Dlg := TSaveDialog.Create(nil);
  try
    Dlg.Title := 'Export the session history';
    Dlg.Filter := 'Excel workbook (*.xlsx)|*.xlsx';
    Dlg.DefaultExt := 'xlsx';
    Dlg.FileName := 'Reach Out sessions ' + FormatDateTime('yyyy-mm-dd', Now) + '.xlsx';
    Dlg.Options := Dlg.Options + [ofOverwritePrompt];
    if not Dlg.Execute then
      Exit;
    try
      SaveXlsx(Dlg.FileName, ['Start', 'End', 'Minutes', 'Role', 'Reach ID',
        'Saved name', 'Partner name', 'Computer', 'User', 'Windows', 'Files sent',
        'Files received', 'Chat messages'], Rows, [2, 10, 11, 12]);
    except
      on E: Exception do
      begin
        MessageDlg('Could not save the file: ' + E.Message, mtError, [mbOK], 0);
        Exit;
      end;
    end;
    if MessageDlg('Exported. Open it now?', mtInformation, [mbYes, mbNo], 0) = mrYes then
      ShellExecute(Handle, 'open', PChar(Dlg.FileName), nil, nil, SW_SHOWNORMAL);
  finally
    Dlg.Free;
  end;
end;

procedure THistoryForm.ClearClick(Sender: TObject);
begin
  if MessageDlg('Remove the whole session history? This cannot be undone. Export ' +
    'it to Excel first if you want to keep it.', mtWarning, [mbYes, mbNo], 0,
    mbNo) <> mrYes then
    Exit;
  if FileExists(SessionReportFile) and
     not System.SysUtils.DeleteFile(SessionReportFile) then
    MessageDlg('The history file could not be removed.', mtError, [mbOK], 0);
  LoadList;
end;
end.
