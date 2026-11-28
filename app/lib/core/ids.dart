/// Client-side id minting for mirror rows created outside the sync engine
/// (edit sheet creates, new-folder dialog). The engine's mintStableId is
/// content-derived and stays in sync/engine.dart; these ids only need
/// local uniqueness — the server accepts client-chosen ids on create.
library;

import 'dart:math';

/// Timestamp-hash id: microsecond clock (not seconds — two same-named
/// folders created within the same wall-clock second must not collide on
/// the nodes PK) plus a random suffix so in-process loops can never clash.
String mintLocalId([Random? rng]) {
  final r = rng ?? _shared;
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${r.nextInt(0x7fffffff).toRadixString(36)}';
}

final Random _shared = Random();
