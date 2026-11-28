part of 'engine.dart'; // planned operations

// ---- planned operations ----

// Local-side op. The TS engine addressed chrome.bookmarks; the app executes
// these against the SQLite mirror. Ops and semantics are identical.
abstract class LocalOp {
  String get serverId;
  String? get localId;
}

class LocalCreate implements LocalOp {
  LocalCreate({
    required this.serverId,
    required this.parentServerId,
    required this.type,
    required this.title,
    this.url,
    required this.index,
  });
  @override
  final String serverId;
  final String parentServerId;
  final String type;
  final String title;
  final String? url;
  final int index;
  @override
  String get localId => serverId; // app-local rows adopt the server id

  @override
  String toString() =>
      'LocalCreate($serverId parent=$parentServerId type=$type title=$title index=$index)';
  @override
  bool operator ==(Object other) =>
      other is LocalCreate &&
      other.serverId == serverId &&
      other.parentServerId == parentServerId &&
      other.type == type &&
      other.title == title &&
      other.url == url &&
      other.index == index;
  @override
  int get hashCode => Object.hash(serverId, parentServerId, type, title, url, index);
}

class LocalUpdate implements LocalOp {
  LocalUpdate({required this.serverId, required this.localId, required this.title, this.url});
  @override
  final String serverId;
  @override
  final String? localId;
  final String title;
  final String? url;

  @override
  String toString() => 'LocalUpdate($serverId/$localId title=$title)';
  @override
  bool operator ==(Object other) =>
      other is LocalUpdate && other.serverId == serverId && other.localId == localId && other.title == title && other.url == url;
  @override
  int get hashCode => Object.hash(serverId, localId, title, url);
}

class LocalMove implements LocalOp {
  LocalMove({
    required this.serverId,
    required this.localId,
    required this.parentServerId,
    required this.index,
  });
  @override
  final String serverId;
  @override
  final String? localId;
  final String parentServerId;
  final int index;

  @override
  String toString() => 'LocalMove($serverId/$localId parent=$parentServerId index=$index)';
  @override
  bool operator ==(Object other) =>
      other is LocalMove &&
      other.serverId == serverId &&
      other.localId == localId &&
      other.parentServerId == parentServerId &&
      other.index == index;
  @override
  int get hashCode => Object.hash(serverId, localId, parentServerId, index);
}

class LocalRemove implements LocalOp {
  LocalRemove({required this.serverId, required this.localId});
  @override
  final String serverId;
  @override
  final String? localId;

  @override
  String toString() => 'LocalRemove($serverId/$localId)';
  @override
  bool operator ==(Object other) => other is LocalRemove && other.serverId == serverId && other.localId == localId;
  @override
  int get hashCode => Object.hash(serverId, localId);
}

// Server-side op (POST /api/sync/apply). One class with optional fields
// mirrors store.BatchOp's merge semantics better than a sealed union here.
class ServerOp {
  ServerOp.create({
    required this.id,
    required this.parentId,
    required this.type,
    required this.title,
    this.url,
    required this.position,
    required this.updatedAt,
    this.tags,
    this.deviceId,
  })  : op = 'create',
        favorite = null,
        undelete = false,
        observedRevision = 0;

  ServerOp.update({
    required this.id,
    this.title,
    this.url,
    this.parentId,
    this.position,
    this.tags,
    this.undelete = false,
    required this.updatedAt,
    int? observedRevision,
    this.deviceId,
  })  : op = 'update',
        type = null,
        favorite = null,
        observedRevision = observedRevision ?? 0;

  ServerOp.delete({required this.id, required this.updatedAt, this.deviceId})
    : op = 'delete',
      type = null,
      parentId = null,
      title = null,
      url = null,
      position = null,
      tags = null,
      favorite = null,
      undelete = false,
      observedRevision = 0;

  final String op; // 'create' | 'update' | 'delete'
  final String id;
  final String? type;
  final String? parentId;
  final String? title;
  final String? url;
  double? position;
  final List<String>? tags;
  final bool? favorite;
  final bool undelete;
  final int updatedAt;
  final int observedRevision;
  final String? deviceId; // stamped by the engine; serialized in toJson()

  /// Merge a swept slot into an existing update op (the sweep merge is the
  /// only mutation — ServerOp is otherwise treated as immutable).
  void setPosition(double slot) => position = slot;

  Map<String, dynamic> toJson([String? deviceIdOverride]) => switch (op) {
        'create' => {
          'op': 'create',
          'id': id,
          'parentId': parentId,
          'type': type,
          'title': title,
          if (url != null && url!.isNotEmpty) 'url': url,
          'position': position,
          if (tags != null && tags!.isNotEmpty) 'tags': tags,
          'updatedAt': updatedAt,
          'deviceId': deviceIdOverride ?? deviceId,
        },
        'update' => {
          'op': 'update',
          'id': id,
          if (title != null) 'title': title,
          if (url != null) 'url': url,
          if (parentId != null) 'parentId': parentId,
          if (position != null) 'position': position,
          if (tags != null) 'tags': tags,
          if (undelete) 'undelete': true,
          'updatedAt': updatedAt,
          'deviceId': deviceIdOverride ?? deviceId,
          'observedRevision': observedRevision,
        },
        _ => {
          'op': 'delete',
          'id': id,
          'updatedAt': updatedAt,
          'deviceId': deviceIdOverride ?? deviceId,
        },
      };

  @override
  String toString() => switch (op) {
        'create' => 'ServerOp.create($id parent=$parentId type=$type title=$title pos=$position)',
        'update' =>
          'ServerOp.update($id title=$title url=$url parent=$parentId pos=$position undelete=$undelete obs=$observedRevision)',
        _ => 'ServerOp.delete($id)',
      };
}

class SyncStats {
  int planned = 0;
  int chromeCreates = 0;
  int chromeUpdates = 0;
  int chromeMoves = 0;
  int chromeRemoves = 0;
  int adopted = 0;
  int pushed = 0;
  int positionPushes = 0;

  @override
  String toString() =>
      'SyncStats(planned=$planned creates=$chromeCreates updates=$chromeUpdates '
      'moves=$chromeMoves removes=$chromeRemoves adopted=$adopted pushed=$pushed posPushes=$positionPushes)';
}

class SyncPlan {
  SyncPlan({
    required this.chromeOps,
    required this.serverOps,
    required this.newBaseEntries,
    required this.stats,
  });

  final List<LocalOp> chromeOps;
  final List<ServerOp> serverOps;
  final Map<String, BaseEntry> newBaseEntries; // keyed by server id
  final SyncStats stats;
}

class PlanInput {
  PlanInput({
    required this.server,
    required this.local,
    this.base,
    required this.touch,
    required this.deviceId,
    required this.now,
    required this.othersId,
  });

  final List<ServerNode> server;
  final List<LocalNode> local;
  final Base? base;
  final TouchJournal touch;
  final String deviceId;
  final int now; // unix seconds
  final String othersId;
}
