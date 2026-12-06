unit ReachShell;

{ The tabs of the main window: the first tab is Reach Out itself (Get help /
  Deliver help), and every helped PC gets a tab of its own next to it, like
  the tabs of a web browser. All helped PCs are in this one window.

  Each help session still makes its own TViewerForm (ReachViewer); the main
  window routes that form here (ReachSession.GViewerHost), and it is placed
  in a new tab, without a border of its own. Closing a tab ends that session.
  When a session's viewer is freed, its tab goes with it.

  It is optional: without it (GViewerHost nil) each session opens its own
  window as before. }

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Generics.Collections,
  System.Types, Vcl.Controls, Vcl.Forms, Vcl.ComCtrls, Vcl.Menus, ReachViewer;

type
  TTabsCountEvent = procedure(Sender: TObject; ACount: Integer) of object;

  TSessionTabs = class(TComponent)
  private
    FPages: TPageControl;
    FHome: TTabSheet;
    FViewers: TDictionary<TObject, TTabSheet>;
    FMenu: TPopupMenu;
    FCloseItem: TMenuItem;
    FOnCountChanged: TTabsCountEvent;
    procedure PageChange(Sender: TObject);
    procedure PagesMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure MenuPopup(Sender: TObject);
    procedure CloseItemClick(Sender: TObject);
    function ViewerOn(ASheet: TTabSheet): TViewerForm;
    procedure CountChanged;
  protected
    procedure Notification(AComponent: TComponent; Operation: TOperation); override;
  public
    /// APages is the main window's page control; AHome its first tab.
    constructor CreateTabs(AOwner: TComponent; APages: TPageControl; AHome: TTabSheet);
    destructor Destroy; override;
    /// Puts AViewer in a new tab labelled ACaption and shows it.
    procedure AddViewer(AViewer: TViewerForm; const ACaption: string);
    /// Ends the session on the tab being shown (not the Reach Out tab).
    procedure CloseActive;
    /// Ends every session in a tab.
    procedure CloseAll;
    /// How many helped PCs have a tab.
    function Count: Integer;
    /// All pages, Reach Out itself (0) included, for the title bar's tabs.
    function PageCount: Integer;
    function PageCaption(AIndex: Integer): string;
    /// True for a helped PC's page (it can be closed).
    function IsViewerPage(AIndex: Integer): Boolean;
    function ActiveIndex: Integer;
    /// Shows page AIndex (a tab in the title bar was clicked).
    procedure Activate(AIndex: Integer);
    /// Ends the session on page AIndex (its x, or a middle click).
    procedure ClosePage(AIndex: Integer);
    /// The tab menu (Disconnect this PC) for page AIndex at APos (screen).
    procedure ShowMenu(AIndex: Integer; const APos: TPoint);
    /// Fired when a tab is added or removed, with the new number of PCs.
    property OnCountChanged: TTabsCountEvent read FOnCountChanged write FOnCountChanged;
  end;

implementation

constructor TSessionTabs.CreateTabs(AOwner: TComponent; APages: TPageControl;
  AHome: TTabSheet);
begin
  inherited Create(AOwner);
  FViewers := TDictionary<TObject, TTabSheet>.Create;
  FPages := APages;
  FHome := AHome;
  FPages.OnChange := PageChange;
  FPages.OnMouseDown := PagesMouseDown;
  // Right-click a tab: end that session
  FMenu := TPopupMenu.Create(Self);
  FMenu.OnPopup := MenuPopup;
  FCloseItem := TMenuItem.Create(FMenu);
  FCloseItem.Caption := '&Disconnect this PC';
  FCloseItem.OnClick := CloseItemClick;
  FMenu.Items.Add(FCloseItem);
  // (shown from the title bar's tabs, see ShowMenu; not on the pages themselves)
end;

destructor TSessionTabs.Destroy;
begin
  FreeAndNil(FViewers);
  inherited;
end;

function TSessionTabs.Count: Integer;
begin
  if FViewers = nil then
    Result := 0
  else
    Result := FViewers.Count;
end;

procedure TSessionTabs.CountChanged;
begin
  if Assigned(FOnCountChanged) then
    FOnCountChanged(Self, Count);
end;

function TSessionTabs.ViewerOn(ASheet: TTabSheet): TViewerForm;
var
  Pair: TPair<TObject, TTabSheet>;
begin
  Result := nil;
  if (ASheet = nil) or (FViewers = nil) then
    Exit;
  for Pair in FViewers do
    if Pair.Value = ASheet then
      Exit(TViewerForm(Pair.Key));
end;

procedure TSessionTabs.AddViewer(AViewer: TViewerForm; const ACaption: string);
var
  Sheet: TTabSheet;
begin
  Sheet := TTabSheet.Create(Self);
  Sheet.PageControl := FPages;
  Sheet.TabVisible := False;  // the tabs are in the title bar (ReachChrome)
  if ACaption <> '' then
    Sheet.Caption := '  ' + ACaption + '  '
  else
    Sheet.Caption := '  PC  ';
  // The viewer goes into the tab: no border of its own, filling the page. It
  // keeps its own tool bar and picture handling.
  AViewer.Position := poDesigned;
  AViewer.BorderStyle := bsNone;
  AViewer.Align := alClient;
  AViewer.Parent := Sheet;
  AViewer.Visible := True;
  FViewers.AddOrSetValue(AViewer, Sheet);
  AViewer.FreeNotification(Self);  // drop the tab when the viewer is freed
  CountChanged;                    // shows the tabs (and makes room) first
  FPages.ActivePage := Sheet;
  PageChange(FPages);
end;

function TSessionTabs.PageCount: Integer;
begin
  Result := FPages.PageCount;
end;

function TSessionTabs.PageCaption(AIndex: Integer): string;
begin
  Result := '';
  if (AIndex >= 0) and (AIndex < FPages.PageCount) then
    Result := Trim(FPages.Pages[AIndex].Caption);
end;

function TSessionTabs.IsViewerPage(AIndex: Integer): Boolean;
begin
  Result := (AIndex >= 0) and (AIndex < FPages.PageCount) and
    (ViewerOn(FPages.Pages[AIndex]) <> nil);
end;

function TSessionTabs.ActiveIndex: Integer;
begin
  if FPages.ActivePage = nil then
    Result := -1
  else
    Result := FPages.ActivePage.PageIndex;
end;

procedure TSessionTabs.Activate(AIndex: Integer);
begin
  if (AIndex < 0) or (AIndex >= FPages.PageCount) then
    Exit;
  if FPages.ActivePage <> FPages.Pages[AIndex] then
    FPages.ActivePage := FPages.Pages[AIndex];
  PageChange(FPages);
end;

procedure TSessionTabs.ClosePage(AIndex: Integer);
var
  V: TViewerForm;
begin
  if (AIndex < 0) or (AIndex >= FPages.PageCount) then
    Exit;
  V := ViewerOn(FPages.Pages[AIndex]);
  if V <> nil then
    V.RequestClose;
end;

procedure TSessionTabs.ShowMenu(AIndex: Integer; const APos: TPoint);
begin
  // The menu acts on the tab that was right-clicked
  Activate(AIndex);
  MenuPopup(FMenu);
  FMenu.Popup(APos.X, APos.Y);
end;

procedure TSessionTabs.CloseActive;
var
  V: TViewerForm;
begin
  // Ending the session frees the viewer; Notification then removes the tab
  V := ViewerOn(FPages.ActivePage);
  if V <> nil then
    V.RequestClose;
end;

procedure TSessionTabs.CloseAll;
var
  Keys: TArray<TObject>;
  V: TObject;
begin
  Keys := FViewers.Keys.ToArray;
  for V in Keys do
    TViewerForm(V).RequestClose;
end;

procedure TSessionTabs.PageChange(Sender: TObject);
var
  V: TViewerForm;
begin
  // The shown remote view gets the keyboard and mouse
  V := ViewerOn(FPages.ActivePage);
  if V <> nil then
    try
      V.FocusPicture;
    except
      // focus can fail harmlessly while tabs change
    end;
end;

procedure TSessionTabs.PagesMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
  V: TViewerForm;
begin
  I := FPages.IndexOfTabAt(X, Y);
  // While PCs have tabs every tab is showing, so the tab number is the page number
  if (I < 0) or (I >= FPages.PageCount) then
    Exit;
  if Button = mbMiddle then
  begin
    // Middle click closes a tab, as in a web browser
    V := ViewerOn(FPages.Pages[I]);
    if V <> nil then
      V.RequestClose;
  end
  else if Button = mbRight then
  begin
    // The menu acts on the tab that was right-clicked
    if FPages.ActivePage <> FPages.Pages[I] then
    begin
      FPages.ActivePage := FPages.Pages[I];
      PageChange(FPages);
    end;
  end;
end;

procedure TSessionTabs.MenuPopup(Sender: TObject);
begin
  FCloseItem.Enabled := ViewerOn(FPages.ActivePage) <> nil;
end;

procedure TSessionTabs.CloseItemClick(Sender: TObject);
begin
  CloseActive;
end;

procedure TSessionTabs.Notification(AComponent: TComponent; Operation: TOperation);
var
  Sheet: TTabSheet;
begin
  inherited;
  if (Operation = opRemove) and (FViewers <> nil) and (AComponent is TViewerForm) then
    if FViewers.TryGetValue(AComponent, Sheet) then
    begin
      FViewers.Remove(AComponent);
      // (when the whole window closes, the tab may already be going itself)
      if not (csDestroying in Sheet.ComponentState) then
        Sheet.Free;
      CountChanged;
    end;
end;

end.
