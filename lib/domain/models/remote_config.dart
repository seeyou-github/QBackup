/// 远端类型。`local` 是本机文件夹（任务目标可以是本机目录，形成本地→本地复制）。
enum RemoteKind { webdav, lan, local }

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
      RemoteKind.local => LocalTarget(path: path),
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

/// 本机文件夹目标：`path` 是**绝对**目录路径，作为该任务远端侧的根。
///
/// 与 WebDAV 的 `path`（相对根）不同，这里存的是绝对路径，因为「本地设备」
/// 没有设备配置行，目标目录就是用户当场选的那个文件夹。
class LocalTarget extends RemoteTarget {
  const LocalTarget({required super.path});

  @override
  RemoteKind get kind => RemoteKind.local;

  @override
  Map<String, dynamic> toJson() => {'kind': kind.name, 'path': path};
}
