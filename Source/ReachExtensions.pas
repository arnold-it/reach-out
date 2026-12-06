unit ReachExtensions;

{ Where the closed Pro parts of Reach Out plug in.

  Reach Out is open core: everything in Source\ is the open (free) program,
  and the units in Source\Pro (IT checks, scripts, PC Move, the IT menu) are
  closed and only in the builds from arnoldit.nl. The open units never name a
  Pro unit; each Pro unit sets the hooks it serves in its initialization
  section. When a hook is nil, the open program leaves that feature out
  (the IT menu stays hidden) or tells the other PC it is not available.

  Hooks of the session itself (IT checks and scripts on the helped PC) live in
  ReachSession (GProbeRun, GScriptStart, GScriptStop); the broker's in
  ReachCapture (GBrokerProbe, GBrokerScript). }

interface

uses
  Vcl.Menus, ReachSession;

type
  /// Returns the session the helper is in now (helper side), or nil.
  TItSessionFunc = reference to function: TReachSession;
  TItMenuFillProc = procedure(AMenu: TMenuItem; const AGetSession: TItSessionFunc);
  TItMenuUpdateProc = procedure(AMenu: TMenuItem);

var
  /// Fills the IT menu (cleared first). Set by ReachItMenu (Pro).
  GItMenuFill: TItMenuFillProc = nil;
  /// Enables or disables its items when the menu opens. Set by ReachItMenu.
  GItMenuUpdate: TItMenuUpdateProc = nil;

/// True when the Pro units are built into this Reach Out.
function ProBuild: Boolean;

implementation

function ProBuild: Boolean;
begin
  Result := Assigned(GItMenuFill);
end;

end.
