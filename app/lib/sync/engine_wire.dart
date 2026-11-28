part of 'engine.dart'; // wire nodes

// ---- wire node (server Bookmark row, sync-scoped fields) ----

class ServerNode {
  ServerNode({
    required this.id,
    required this.parentId,
    required this.type,
    required this.title,
    this.url,
    required this.position,
    required this.revision,
    required this.updatedAt,
    this.deviceId,
  });

  factory ServerNode.fromJson(Map<String, dynamic> j) => ServerNode(
        id: j['id'] as String,
        parentId: (j['parentId'] as String?) ?? '',
        type: j['type'] as String,
        title: (j['title'] as String?) ?? '',
        url: j['url'] as String?,
        position: ((j['position'] as num?) ?? 0).toDouble(),
        revision: ((j['revision'] as num?) ?? 0).toInt(),
        updatedAt: ((j['updatedAt'] as num?) ?? 0).toInt(),
        deviceId: j['deviceId'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'parentId': parentId,
        'type': type,
        'title': title,
        if (url != null) 'url': url,
        'position': position,
        'revision': revision,
        'updatedAt': updatedAt,
        if (deviceId != null) 'deviceId': deviceId,
      };

  final String id;
  final String parentId;
  final String type; // 'folder' | 'url'
  final String title;
  final String? url;
  final double position;
  final int revision;
  final int updatedAt;
  final String? deviceId;

  ServerNode copyWith({String? parentId, String? title, int? updatedAt}) => ServerNode(
        id: id,
        parentId: parentId ?? this.parentId,
        type: type,
        title: title ?? this.title,
        url: url,
        position: position,
        revision: revision,
        updatedAt: updatedAt ?? this.updatedAt,
        deviceId: deviceId,
      );

  @override
  bool operator ==(Object other) => other is ServerNode && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class LocalNode {
  LocalNode({
    required this.id,
    required this.parentId,
    required this.type,
    required this.title,
    this.url,
    required this.index,
    this.dateAdded,
    this.isOtherRoot = false,
  });

  final String id;
  final String parentId; // '' for the two root buckets themselves
  final String type; // 'folder' | 'url'
  final String title;
  final String? url;
  final int index;
  final int? dateAdded; // unix seconds
  final bool isOtherRoot; // adapter marks the browser's other-bookmarks root
}

class BaseEntry {
  BaseEntry({required this.server, required this.localId, this.appliedAt = 0});
  final ServerNode server;
  final String? localId; // null = this device has not placed the row yet
  final int appliedAt;
}

class Base {
  Base({required this.head, required this.othersId, required this.entries});
  final int head;
  final String othersId;
  final Map<String, BaseEntry> entries; // keyed by server id
}

class TouchEntry {
  TouchEntry({
    required this.at,
    this.removed = false,
    this.title,
    this.url,
    this.tags,
    this.reordered = false,
  });

  final int at; // unix seconds of the edit
  final bool removed;
  final String? title;
  final String? url;
  final List<String>? tags;
  final bool reordered;
}

typedef TouchJournal = Map<String, TouchEntry>;
