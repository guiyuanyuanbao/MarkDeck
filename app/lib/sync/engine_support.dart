part of 'engine.dart'; // id minting + backoff + duplicate detection

// ---- deterministic id minting for local-only rows ----
// The minted id must be STABLE across re-plans (else failed reconciles mint
// a different id each time and the server accumulates ghost rows). Derived
// from content + parent, not from any storage id. Matches the TS engine's
// FNV-1a 64-bit ×2 formatting exactly (differential fixtures rely on it).
String mintStableId(LocalNode n, [String? parentServerId]) {
  final key = '${n.type}|${n.title}|${normBookmarkUrl(n.url)}|${parentServerId ?? n.parentId}|${n.index}';
  return _uuidFromHash(key);
}

String _uuidFromHash(String key) {
  // FNV-1a 64-bit ×2 → 128 bits, formatted as a UUID v4-shaped string.
  var h1 = 0x811c9dc5;
  var h2 = 0x01000193;
  int fnv(int h, int c) {
    // JS BigInt masks the product with 0xffffffffffffffffn; Dart's int
    // multiplication already wraps modulo 2^64, so the values match without
    // an explicit mask.
    h = (h ^ c) * 0x01000193;
    return h;
  }

  for (var i = 0; i < key.length; i++) {
    h1 = fnv(h1, key.codeUnitAt(i));
    h2 = fnv(h2, key.codeUnitAt(key.length - 1 - i));
  }
  // Dart ints are SIGNED 64-bit and toRadixString prefixes '-' on negatives
  // (toUnsigned can't fix that — it value-wraps but the VM web/js semantics
  // differ). Print each 32-bit half masked to positive instead; the halves
  // concatenated reproduce the TS BigInt's unsigned 64-bit hex exactly.
  final hex1 =
      '${((h1 >> 32) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}'
      '${(h1 & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}';
  final hex2 =
      '${((h2 >> 32) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}'
      '${(h2 & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0')}';
  final hex = (hex1 + hex2).padLeft(32, '0').substring(0, 32);
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}-a${hex.substring(17, 20)}-${hex.substring(20, 32)}';
}

// ---- reconnection backoff ----

int backoffDelayMs(int attempt, {double Function() rand = _defaultRand}) {
  final exp = 1000 * _pow2(minInt(attempt, 5));
  final base = exp > 30000 ? 30000 : exp;
  return (base * (0.75 + rand() * 0.5)).round();
}

double _defaultRand() {
  final now = DateTime.now().microsecondsSinceEpoch;
  return (now % 1000) / 1000.0;
}

int _pow2(int n) {
  var r = 1;
  for (var i = 0; i < n; i++) {
    r *= 2;
  }
  return r;
}

int maxInt(int a, int b) => a > b ? a : b;
int minInt(int a, int b) => a < b ? a : b;

// ---- duplicate detection (browser-sync conflict heuristic) ----

class DupGroup {
  DupGroup({required this.title, required this.url, required this.count});
  final String title;
  final String url;
  final int count;
}

List<DupGroup> detectDuplicateGroups(List<({String id, String title, String? url})> nodes) {
  final byKey = <String, ({String title, String url, int count})>{};
  for (final n in nodes) {
    if (n.url == null || n.url!.isEmpty) continue; // folders are not duplicated
    final key = '${n.url!.replaceAll(RegExp(r'/+$'), '').toLowerCase()}|${n.title.trim()}';
    final g = byKey[key];
    if (g != null) {
      byKey[key] = (title: g.title, url: g.url, count: g.count + 1);
    } else {
      byKey[key] = (title: n.title, url: n.url!, count: 1);
    }
  }
  final out = <DupGroup>[];
  byKey.forEach((_, g) {
    if (g.count >= 2) out.add(DupGroup(title: g.title, url: g.url, count: g.count));
  });
  out.sort((a, b) => b.count.compareTo(a.count));
  return out;
}
