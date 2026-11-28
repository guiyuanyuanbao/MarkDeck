/// Tag helpers shared across screens. Kept in core (no Flutter imports) so
/// sync-plane code and tests can use them too.
library;

import 'dart:convert';

/// Row `tags` column (JSON array) -> list. Tolerates a corrupted column by
/// returning an empty set rather than crashing a whole screen build.
List<String> tagsFromJson(String j) {
  try {
    return (jsonDecode(j) as List).cast<String>();
  } on FormatException {
    return const [];
  }
}

/// List -> row `tags` column (JSON array).
String tagsToJson(List<String> tags) => jsonEncode(tags);

/// Tag normalization parity with the server (store.normalizeTag): collapse
/// whitespace runs to single spaces and lowercase. The server applies the
/// same folding on write, so app-side normalization keeps local dedupe and
/// merge in lockstep with what /api/tags will report.
String normalizeTag(String t) =>
    t.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ').toLowerCase();

/// Parse a comma-separated tag input field into a normalized, deduped list
/// (order preserved by first occurrence).
List<String> parseTagInput(String v) => v
    .split(',')
    .map(normalizeTag)
    .where((s) => s.isNotEmpty)
    .toSet()
    .toList();

/// Merge [tags] into [existing] (union, deduped, first-occurrence order).
/// Web BatchTagDialog parity: batch tagging appends to the current set via
/// the server's batch `tag` action rather than replacing it.
List<String> mergeTags(List<String> existing, List<String> tags) {
  return {...existing, ...tags}.toList();
}
