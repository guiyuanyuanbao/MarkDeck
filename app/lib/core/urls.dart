/// URL helpers shared across screens (no Flutter imports).
library;

/// Host of [url] for display; '书签' fallback for null/empty/unparseable —
/// matches the legacy `_host` in browse_screen and the avatar fallback
/// letter source. Returns null only when a caller needs the raw host.
String? urlHost(String? url) {
  if (url == null || url.isEmpty) return null;
  try {
    final h = Uri.parse(url).host;
    return h.isEmpty ? null : h;
  } on FormatException {
    return null;
  }
}
