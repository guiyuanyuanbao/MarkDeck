part of 'engine.dart'; // comparison + planning helpers

// ---- helpers ----

/// URL normalization shared by adoption matching: trailing slashes, case,
/// AND percent-encoding are insignificant to bookmark identity (the TS
/// engine's normBookmarkUrl — decode AFTER lowercasing so %2F == %2f).
String normBookmarkUrl(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  var u = raw.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();
  try {
    u = Uri.decodeComponent(u);
    u = u.replaceAll(RegExp(r'/+$'), '').toLowerCase();
  } on ArgumentError {
    // malformed escape: keep as-is (best-effort normalization)
  }
  return u;
}

int _touchAt(TouchJournal touch, String? localId) {
  if (localId == null) return 0;
  return touch[localId]?.at ?? 0;
}

// ---- comparison helpers ----

bool _serverEq(ServerNode a, ServerNode b) =>
    a.parentId == b.parentId &&
    a.title == b.title &&
    normBookmarkUrl(a.url) == normBookmarkUrl(b.url) &&
    (a.position - b.position).abs() < 0.0001;

// localDiffers: does the local node look different from what base recorded?
// Server-only fields (note/favorite/archive/tags) must NEVER gate a local
// diff — the app CAN persist them, but the engine contract matches the TS
// engine's chrome.bookmarks surface; server-only fields ride server ops.
bool _localDiffers(LocalNode ln, ServerNode baseServer, TouchJournal touch, String? localId) {
  if (localId == null) return true; // never placed
  if ((touch[localId]?.at ?? 0) != 0) return true; // any journaled edit counts
  if (ln.title != baseServer.title) return true;
  if (normBookmarkUrl(ln.url) != normBookmarkUrl(baseServer.url)) return true;
  return false;
}

// parent-equivalence for placement planning: the local parent matches the
// server parent when the plan's bindings say so. Root buckets are
// structural: '' ↔ bar-root, othersId ↔ other-root. UNDECIDABLE is not
// UNMATCHED: when neither the binding nor a structural root can identify
// the local parent, the check abstains — abstaining never plans a move.
bool? _localParentMatchesServer(LocalNode ln, String snParentId, _Ctx ctx) {
  final lp = ln.parentId;
  if (snParentId.isEmpty && ctx.barRootLid != null) return lp == ctx.barRootLid;
  if (snParentId == ctx.othersId && ctx.otherRootLid != null) return lp == ctx.otherRootLid;
  final bound = ctx.reverse[lp];
  if (bound != null) return bound == snParentId;
  // the local parent is a root bucket but the server parent is a REAL row
  // (or vice versa): a definite mismatch, never an abstention.
  if ((lp == ctx.barRootLid || lp == ctx.otherRootLid) &&
      snParentId.isNotEmpty &&
      snParentId != ctx.othersId) {
    return false;
  }
  return null; // abstain
}
