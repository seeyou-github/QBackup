enum RemoteKind { webdav, lan }

sealed class RemoteTarget {
  const RemoteTarget({required this.path});

  /// 远端相对路径；空串表示远端根。
  final String path;

  RemoteKind get kind;

  Map<String, dynamic> toJson();

  static RemoteTarget fromJson(Map<String, dynamic> json) {
    final kind = RemoteKind.values.byName(json['kind'] as String);
    final path = json['path'] as String? ?? '';
    return switch (kind) {
      RemoteKind.webdav => WebDavTarget(
        remoteId: json['remoteId'] as String? ?? '',
        path: path,
      ),
      RemoteKind.lan => LanTarget(
        deviceId: json['deviceId'] as String? ?? '',
        path: path,
      ),
    };
  }
}

class WebDavTarget extends RemoteTarget {
  const WebDavTarget({required this.remoteId, required super.path});

  final String remoteId;

  @override
  RemoteKind get kind => RemoteKind.webdav;

  @override
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'remoteId': remoteId,
    'path': path,
  };
}

class LanTarget extends RemoteTarget {
  const LanTarget({required this.deviceId, required super.path});

  final String deviceId;

  @override
  RemoteKind get kind => RemoteKind.lan;

  @override
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'deviceId': deviceId,
    'path': path,
  };
}
