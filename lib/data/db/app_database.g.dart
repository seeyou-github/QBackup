// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $TaskRowsTable extends TaskRows with TableInfo<$TaskRowsTable, TaskRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TaskRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _directionMeta = const VerificationMeta(
    'direction',
  );
  @override
  late final GeneratedColumn<String> direction = GeneratedColumn<String>(
    'direction',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
    'mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _checksumMeta = const VerificationMeta(
    'checksum',
  );
  @override
  late final GeneratedColumn<String> checksum = GeneratedColumn<String>(
    'checksum',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localKindMeta = const VerificationMeta(
    'localKind',
  );
  @override
  late final GeneratedColumn<String> localKind = GeneratedColumn<String>(
    'local_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _localUriMeta = const VerificationMeta(
    'localUri',
  );
  @override
  late final GeneratedColumn<String> localUri = GeneratedColumn<String>(
    'local_uri',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _compressJsonMeta = const VerificationMeta(
    'compressJson',
  );
  @override
  late final GeneratedColumn<String> compressJson = GeneratedColumn<String>(
    'compress_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _remoteKindMeta = const VerificationMeta(
    'remoteKind',
  );
  @override
  late final GeneratedColumn<String> remoteKind = GeneratedColumn<String>(
    'remote_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _remoteIdMeta = const VerificationMeta(
    'remoteId',
  );
  @override
  late final GeneratedColumn<String> remoteId = GeneratedColumn<String>(
    'remote_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _remotePathMeta = const VerificationMeta(
    'remotePath',
  );
  @override
  late final GeneratedColumn<String> remotePath = GeneratedColumn<String>(
    'remote_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _uploadConcurrencyMeta = const VerificationMeta(
    'uploadConcurrency',
  );
  @override
  late final GeneratedColumn<int> uploadConcurrency = GeneratedColumn<int>(
    'upload_concurrency',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(3),
  );
  static const VerificationMeta _downloadConcurrencyMeta =
      const VerificationMeta('downloadConcurrency');
  @override
  late final GeneratedColumn<int> downloadConcurrency = GeneratedColumn<int>(
    'download_concurrency',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(3),
  );
  static const VerificationMeta _deleteGuardMeta = const VerificationMeta(
    'deleteGuard',
  );
  @override
  late final GeneratedColumn<bool> deleteGuard = GeneratedColumn<bool>(
    'delete_guard',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("delete_guard" IN (0, 1))',
    ),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _maxDeleteMeta = const VerificationMeta(
    'maxDelete',
  );
  @override
  late final GeneratedColumn<int> maxDelete = GeneratedColumn<int>(
    'max_delete',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(500),
  );
  static const VerificationMeta _modifyWindowMsMeta = const VerificationMeta(
    'modifyWindowMs',
  );
  @override
  late final GeneratedColumn<int> modifyWindowMs = GeneratedColumn<int>(
    'modify_window_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1000),
  );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  @override
  late final GeneratedColumn<double> sortOrder = GeneratedColumn<double>(
    'sort_order',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    description,
    direction,
    mode,
    checksum,
    localKind,
    localPath,
    localUri,
    compressJson,
    remoteKind,
    remoteId,
    remotePath,
    uploadConcurrency,
    downloadConcurrency,
    deleteGuard,
    maxDelete,
    modifyWindowMs,
    sortOrder,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tasks';
  @override
  VerificationContext validateIntegrity(
    Insertable<TaskRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('direction')) {
      context.handle(
        _directionMeta,
        direction.isAcceptableOrUnknown(data['direction']!, _directionMeta),
      );
    } else if (isInserting) {
      context.missing(_directionMeta);
    }
    if (data.containsKey('mode')) {
      context.handle(
        _modeMeta,
        mode.isAcceptableOrUnknown(data['mode']!, _modeMeta),
      );
    } else if (isInserting) {
      context.missing(_modeMeta);
    }
    if (data.containsKey('checksum')) {
      context.handle(
        _checksumMeta,
        checksum.isAcceptableOrUnknown(data['checksum']!, _checksumMeta),
      );
    } else if (isInserting) {
      context.missing(_checksumMeta);
    }
    if (data.containsKey('local_kind')) {
      context.handle(
        _localKindMeta,
        localKind.isAcceptableOrUnknown(data['local_kind']!, _localKindMeta),
      );
    } else if (isInserting) {
      context.missing(_localKindMeta);
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    } else if (isInserting) {
      context.missing(_localPathMeta);
    }
    if (data.containsKey('local_uri')) {
      context.handle(
        _localUriMeta,
        localUri.isAcceptableOrUnknown(data['local_uri']!, _localUriMeta),
      );
    }
    if (data.containsKey('compress_json')) {
      context.handle(
        _compressJsonMeta,
        compressJson.isAcceptableOrUnknown(
          data['compress_json']!,
          _compressJsonMeta,
        ),
      );
    }
    if (data.containsKey('remote_kind')) {
      context.handle(
        _remoteKindMeta,
        remoteKind.isAcceptableOrUnknown(data['remote_kind']!, _remoteKindMeta),
      );
    } else if (isInserting) {
      context.missing(_remoteKindMeta);
    }
    if (data.containsKey('remote_id')) {
      context.handle(
        _remoteIdMeta,
        remoteId.isAcceptableOrUnknown(data['remote_id']!, _remoteIdMeta),
      );
    } else if (isInserting) {
      context.missing(_remoteIdMeta);
    }
    if (data.containsKey('remote_path')) {
      context.handle(
        _remotePathMeta,
        remotePath.isAcceptableOrUnknown(data['remote_path']!, _remotePathMeta),
      );
    } else if (isInserting) {
      context.missing(_remotePathMeta);
    }
    if (data.containsKey('upload_concurrency')) {
      context.handle(
        _uploadConcurrencyMeta,
        uploadConcurrency.isAcceptableOrUnknown(
          data['upload_concurrency']!,
          _uploadConcurrencyMeta,
        ),
      );
    }
    if (data.containsKey('download_concurrency')) {
      context.handle(
        _downloadConcurrencyMeta,
        downloadConcurrency.isAcceptableOrUnknown(
          data['download_concurrency']!,
          _downloadConcurrencyMeta,
        ),
      );
    }
    if (data.containsKey('delete_guard')) {
      context.handle(
        _deleteGuardMeta,
        deleteGuard.isAcceptableOrUnknown(
          data['delete_guard']!,
          _deleteGuardMeta,
        ),
      );
    }
    if (data.containsKey('max_delete')) {
      context.handle(
        _maxDeleteMeta,
        maxDelete.isAcceptableOrUnknown(data['max_delete']!, _maxDeleteMeta),
      );
    }
    if (data.containsKey('modify_window_ms')) {
      context.handle(
        _modifyWindowMsMeta,
        modifyWindowMs.isAcceptableOrUnknown(
          data['modify_window_ms']!,
          _modifyWindowMsMeta,
        ),
      );
    }
    if (data.containsKey('sort_order')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sort_order']!, _sortOrderMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TaskRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TaskRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      )!,
      direction: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}direction'],
      )!,
      mode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode'],
      )!,
      checksum: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}checksum'],
      )!,
      localKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_kind'],
      )!,
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      )!,
      localUri: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_uri'],
      ),
      compressJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}compress_json'],
      ),
      remoteKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_kind'],
      )!,
      remoteId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_id'],
      )!,
      remotePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remote_path'],
      )!,
      uploadConcurrency: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}upload_concurrency'],
      )!,
      downloadConcurrency: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}download_concurrency'],
      )!,
      deleteGuard: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}delete_guard'],
      )!,
      maxDelete: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}max_delete'],
      )!,
      modifyWindowMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}modify_window_ms'],
      )!,
      sortOrder: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}sort_order'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $TaskRowsTable createAlias(String alias) {
    return $TaskRowsTable(attachedDatabase, alias);
  }
}

class TaskRow extends DataClass implements Insertable<TaskRow> {
  final String id;
  final String name;
  final String description;
  final String direction;
  final String mode;
  final String checksum;
  final String localKind;
  final String localPath;
  final String? localUri;
  final String? compressJson;
  final String remoteKind;
  final String remoteId;
  final String remotePath;
  final int uploadConcurrency;
  final int downloadConcurrency;
  final bool deleteGuard;
  final int maxDelete;
  final int modifyWindowMs;
  final double sortOrder;
  final int createdAt;
  final int updatedAt;
  const TaskRow({
    required this.id,
    required this.name,
    required this.description,
    required this.direction,
    required this.mode,
    required this.checksum,
    required this.localKind,
    required this.localPath,
    this.localUri,
    this.compressJson,
    required this.remoteKind,
    required this.remoteId,
    required this.remotePath,
    required this.uploadConcurrency,
    required this.downloadConcurrency,
    required this.deleteGuard,
    required this.maxDelete,
    required this.modifyWindowMs,
    required this.sortOrder,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['description'] = Variable<String>(description);
    map['direction'] = Variable<String>(direction);
    map['mode'] = Variable<String>(mode);
    map['checksum'] = Variable<String>(checksum);
    map['local_kind'] = Variable<String>(localKind);
    map['local_path'] = Variable<String>(localPath);
    if (!nullToAbsent || localUri != null) {
      map['local_uri'] = Variable<String>(localUri);
    }
    if (!nullToAbsent || compressJson != null) {
      map['compress_json'] = Variable<String>(compressJson);
    }
    map['remote_kind'] = Variable<String>(remoteKind);
    map['remote_id'] = Variable<String>(remoteId);
    map['remote_path'] = Variable<String>(remotePath);
    map['upload_concurrency'] = Variable<int>(uploadConcurrency);
    map['download_concurrency'] = Variable<int>(downloadConcurrency);
    map['delete_guard'] = Variable<bool>(deleteGuard);
    map['max_delete'] = Variable<int>(maxDelete);
    map['modify_window_ms'] = Variable<int>(modifyWindowMs);
    map['sort_order'] = Variable<double>(sortOrder);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  TaskRowsCompanion toCompanion(bool nullToAbsent) {
    return TaskRowsCompanion(
      id: Value(id),
      name: Value(name),
      description: Value(description),
      direction: Value(direction),
      mode: Value(mode),
      checksum: Value(checksum),
      localKind: Value(localKind),
      localPath: Value(localPath),
      localUri: localUri == null && nullToAbsent
          ? const Value.absent()
          : Value(localUri),
      compressJson: compressJson == null && nullToAbsent
          ? const Value.absent()
          : Value(compressJson),
      remoteKind: Value(remoteKind),
      remoteId: Value(remoteId),
      remotePath: Value(remotePath),
      uploadConcurrency: Value(uploadConcurrency),
      downloadConcurrency: Value(downloadConcurrency),
      deleteGuard: Value(deleteGuard),
      maxDelete: Value(maxDelete),
      modifyWindowMs: Value(modifyWindowMs),
      sortOrder: Value(sortOrder),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory TaskRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TaskRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String>(json['description']),
      direction: serializer.fromJson<String>(json['direction']),
      mode: serializer.fromJson<String>(json['mode']),
      checksum: serializer.fromJson<String>(json['checksum']),
      localKind: serializer.fromJson<String>(json['localKind']),
      localPath: serializer.fromJson<String>(json['localPath']),
      localUri: serializer.fromJson<String?>(json['localUri']),
      compressJson: serializer.fromJson<String?>(json['compressJson']),
      remoteKind: serializer.fromJson<String>(json['remoteKind']),
      remoteId: serializer.fromJson<String>(json['remoteId']),
      remotePath: serializer.fromJson<String>(json['remotePath']),
      uploadConcurrency: serializer.fromJson<int>(json['uploadConcurrency']),
      downloadConcurrency: serializer.fromJson<int>(
        json['downloadConcurrency'],
      ),
      deleteGuard: serializer.fromJson<bool>(json['deleteGuard']),
      maxDelete: serializer.fromJson<int>(json['maxDelete']),
      modifyWindowMs: serializer.fromJson<int>(json['modifyWindowMs']),
      sortOrder: serializer.fromJson<double>(json['sortOrder']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String>(description),
      'direction': serializer.toJson<String>(direction),
      'mode': serializer.toJson<String>(mode),
      'checksum': serializer.toJson<String>(checksum),
      'localKind': serializer.toJson<String>(localKind),
      'localPath': serializer.toJson<String>(localPath),
      'localUri': serializer.toJson<String?>(localUri),
      'compressJson': serializer.toJson<String?>(compressJson),
      'remoteKind': serializer.toJson<String>(remoteKind),
      'remoteId': serializer.toJson<String>(remoteId),
      'remotePath': serializer.toJson<String>(remotePath),
      'uploadConcurrency': serializer.toJson<int>(uploadConcurrency),
      'downloadConcurrency': serializer.toJson<int>(downloadConcurrency),
      'deleteGuard': serializer.toJson<bool>(deleteGuard),
      'maxDelete': serializer.toJson<int>(maxDelete),
      'modifyWindowMs': serializer.toJson<int>(modifyWindowMs),
      'sortOrder': serializer.toJson<double>(sortOrder),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  TaskRow copyWith({
    String? id,
    String? name,
    String? description,
    String? direction,
    String? mode,
    String? checksum,
    String? localKind,
    String? localPath,
    Value<String?> localUri = const Value.absent(),
    Value<String?> compressJson = const Value.absent(),
    String? remoteKind,
    String? remoteId,
    String? remotePath,
    int? uploadConcurrency,
    int? downloadConcurrency,
    bool? deleteGuard,
    int? maxDelete,
    int? modifyWindowMs,
    double? sortOrder,
    int? createdAt,
    int? updatedAt,
  }) => TaskRow(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    direction: direction ?? this.direction,
    mode: mode ?? this.mode,
    checksum: checksum ?? this.checksum,
    localKind: localKind ?? this.localKind,
    localPath: localPath ?? this.localPath,
    localUri: localUri.present ? localUri.value : this.localUri,
    compressJson: compressJson.present ? compressJson.value : this.compressJson,
    remoteKind: remoteKind ?? this.remoteKind,
    remoteId: remoteId ?? this.remoteId,
    remotePath: remotePath ?? this.remotePath,
    uploadConcurrency: uploadConcurrency ?? this.uploadConcurrency,
    downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
    deleteGuard: deleteGuard ?? this.deleteGuard,
    maxDelete: maxDelete ?? this.maxDelete,
    modifyWindowMs: modifyWindowMs ?? this.modifyWindowMs,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  TaskRow copyWithCompanion(TaskRowsCompanion data) {
    return TaskRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      description: data.description.present
          ? data.description.value
          : this.description,
      direction: data.direction.present ? data.direction.value : this.direction,
      mode: data.mode.present ? data.mode.value : this.mode,
      checksum: data.checksum.present ? data.checksum.value : this.checksum,
      localKind: data.localKind.present ? data.localKind.value : this.localKind,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      localUri: data.localUri.present ? data.localUri.value : this.localUri,
      compressJson: data.compressJson.present
          ? data.compressJson.value
          : this.compressJson,
      remoteKind: data.remoteKind.present
          ? data.remoteKind.value
          : this.remoteKind,
      remoteId: data.remoteId.present ? data.remoteId.value : this.remoteId,
      remotePath: data.remotePath.present
          ? data.remotePath.value
          : this.remotePath,
      uploadConcurrency: data.uploadConcurrency.present
          ? data.uploadConcurrency.value
          : this.uploadConcurrency,
      downloadConcurrency: data.downloadConcurrency.present
          ? data.downloadConcurrency.value
          : this.downloadConcurrency,
      deleteGuard: data.deleteGuard.present
          ? data.deleteGuard.value
          : this.deleteGuard,
      maxDelete: data.maxDelete.present ? data.maxDelete.value : this.maxDelete,
      modifyWindowMs: data.modifyWindowMs.present
          ? data.modifyWindowMs.value
          : this.modifyWindowMs,
      sortOrder: data.sortOrder.present ? data.sortOrder.value : this.sortOrder,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TaskRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('direction: $direction, ')
          ..write('mode: $mode, ')
          ..write('checksum: $checksum, ')
          ..write('localKind: $localKind, ')
          ..write('localPath: $localPath, ')
          ..write('localUri: $localUri, ')
          ..write('compressJson: $compressJson, ')
          ..write('remoteKind: $remoteKind, ')
          ..write('remoteId: $remoteId, ')
          ..write('remotePath: $remotePath, ')
          ..write('uploadConcurrency: $uploadConcurrency, ')
          ..write('downloadConcurrency: $downloadConcurrency, ')
          ..write('deleteGuard: $deleteGuard, ')
          ..write('maxDelete: $maxDelete, ')
          ..write('modifyWindowMs: $modifyWindowMs, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    name,
    description,
    direction,
    mode,
    checksum,
    localKind,
    localPath,
    localUri,
    compressJson,
    remoteKind,
    remoteId,
    remotePath,
    uploadConcurrency,
    downloadConcurrency,
    deleteGuard,
    maxDelete,
    modifyWindowMs,
    sortOrder,
    createdAt,
    updatedAt,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TaskRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.description == this.description &&
          other.direction == this.direction &&
          other.mode == this.mode &&
          other.checksum == this.checksum &&
          other.localKind == this.localKind &&
          other.localPath == this.localPath &&
          other.localUri == this.localUri &&
          other.compressJson == this.compressJson &&
          other.remoteKind == this.remoteKind &&
          other.remoteId == this.remoteId &&
          other.remotePath == this.remotePath &&
          other.uploadConcurrency == this.uploadConcurrency &&
          other.downloadConcurrency == this.downloadConcurrency &&
          other.deleteGuard == this.deleteGuard &&
          other.maxDelete == this.maxDelete &&
          other.modifyWindowMs == this.modifyWindowMs &&
          other.sortOrder == this.sortOrder &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class TaskRowsCompanion extends UpdateCompanion<TaskRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> description;
  final Value<String> direction;
  final Value<String> mode;
  final Value<String> checksum;
  final Value<String> localKind;
  final Value<String> localPath;
  final Value<String?> localUri;
  final Value<String?> compressJson;
  final Value<String> remoteKind;
  final Value<String> remoteId;
  final Value<String> remotePath;
  final Value<int> uploadConcurrency;
  final Value<int> downloadConcurrency;
  final Value<bool> deleteGuard;
  final Value<int> maxDelete;
  final Value<int> modifyWindowMs;
  final Value<double> sortOrder;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const TaskRowsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.direction = const Value.absent(),
    this.mode = const Value.absent(),
    this.checksum = const Value.absent(),
    this.localKind = const Value.absent(),
    this.localPath = const Value.absent(),
    this.localUri = const Value.absent(),
    this.compressJson = const Value.absent(),
    this.remoteKind = const Value.absent(),
    this.remoteId = const Value.absent(),
    this.remotePath = const Value.absent(),
    this.uploadConcurrency = const Value.absent(),
    this.downloadConcurrency = const Value.absent(),
    this.deleteGuard = const Value.absent(),
    this.maxDelete = const Value.absent(),
    this.modifyWindowMs = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TaskRowsCompanion.insert({
    required String id,
    required String name,
    this.description = const Value.absent(),
    required String direction,
    required String mode,
    required String checksum,
    required String localKind,
    required String localPath,
    this.localUri = const Value.absent(),
    this.compressJson = const Value.absent(),
    required String remoteKind,
    required String remoteId,
    required String remotePath,
    this.uploadConcurrency = const Value.absent(),
    this.downloadConcurrency = const Value.absent(),
    this.deleteGuard = const Value.absent(),
    this.maxDelete = const Value.absent(),
    this.modifyWindowMs = const Value.absent(),
    this.sortOrder = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       direction = Value(direction),
       mode = Value(mode),
       checksum = Value(checksum),
       localKind = Value(localKind),
       localPath = Value(localPath),
       remoteKind = Value(remoteKind),
       remoteId = Value(remoteId),
       remotePath = Value(remotePath),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<TaskRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? direction,
    Expression<String>? mode,
    Expression<String>? checksum,
    Expression<String>? localKind,
    Expression<String>? localPath,
    Expression<String>? localUri,
    Expression<String>? compressJson,
    Expression<String>? remoteKind,
    Expression<String>? remoteId,
    Expression<String>? remotePath,
    Expression<int>? uploadConcurrency,
    Expression<int>? downloadConcurrency,
    Expression<bool>? deleteGuard,
    Expression<int>? maxDelete,
    Expression<int>? modifyWindowMs,
    Expression<double>? sortOrder,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (direction != null) 'direction': direction,
      if (mode != null) 'mode': mode,
      if (checksum != null) 'checksum': checksum,
      if (localKind != null) 'local_kind': localKind,
      if (localPath != null) 'local_path': localPath,
      if (localUri != null) 'local_uri': localUri,
      if (compressJson != null) 'compress_json': compressJson,
      if (remoteKind != null) 'remote_kind': remoteKind,
      if (remoteId != null) 'remote_id': remoteId,
      if (remotePath != null) 'remote_path': remotePath,
      if (uploadConcurrency != null) 'upload_concurrency': uploadConcurrency,
      if (downloadConcurrency != null)
        'download_concurrency': downloadConcurrency,
      if (deleteGuard != null) 'delete_guard': deleteGuard,
      if (maxDelete != null) 'max_delete': maxDelete,
      if (modifyWindowMs != null) 'modify_window_ms': modifyWindowMs,
      if (sortOrder != null) 'sort_order': sortOrder,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TaskRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? description,
    Value<String>? direction,
    Value<String>? mode,
    Value<String>? checksum,
    Value<String>? localKind,
    Value<String>? localPath,
    Value<String?>? localUri,
    Value<String?>? compressJson,
    Value<String>? remoteKind,
    Value<String>? remoteId,
    Value<String>? remotePath,
    Value<int>? uploadConcurrency,
    Value<int>? downloadConcurrency,
    Value<bool>? deleteGuard,
    Value<int>? maxDelete,
    Value<int>? modifyWindowMs,
    Value<double>? sortOrder,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return TaskRowsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      direction: direction ?? this.direction,
      mode: mode ?? this.mode,
      checksum: checksum ?? this.checksum,
      localKind: localKind ?? this.localKind,
      localPath: localPath ?? this.localPath,
      localUri: localUri ?? this.localUri,
      compressJson: compressJson ?? this.compressJson,
      remoteKind: remoteKind ?? this.remoteKind,
      remoteId: remoteId ?? this.remoteId,
      remotePath: remotePath ?? this.remotePath,
      uploadConcurrency: uploadConcurrency ?? this.uploadConcurrency,
      downloadConcurrency: downloadConcurrency ?? this.downloadConcurrency,
      deleteGuard: deleteGuard ?? this.deleteGuard,
      maxDelete: maxDelete ?? this.maxDelete,
      modifyWindowMs: modifyWindowMs ?? this.modifyWindowMs,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (direction.present) {
      map['direction'] = Variable<String>(direction.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (checksum.present) {
      map['checksum'] = Variable<String>(checksum.value);
    }
    if (localKind.present) {
      map['local_kind'] = Variable<String>(localKind.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (localUri.present) {
      map['local_uri'] = Variable<String>(localUri.value);
    }
    if (compressJson.present) {
      map['compress_json'] = Variable<String>(compressJson.value);
    }
    if (remoteKind.present) {
      map['remote_kind'] = Variable<String>(remoteKind.value);
    }
    if (remoteId.present) {
      map['remote_id'] = Variable<String>(remoteId.value);
    }
    if (remotePath.present) {
      map['remote_path'] = Variable<String>(remotePath.value);
    }
    if (uploadConcurrency.present) {
      map['upload_concurrency'] = Variable<int>(uploadConcurrency.value);
    }
    if (downloadConcurrency.present) {
      map['download_concurrency'] = Variable<int>(downloadConcurrency.value);
    }
    if (deleteGuard.present) {
      map['delete_guard'] = Variable<bool>(deleteGuard.value);
    }
    if (maxDelete.present) {
      map['max_delete'] = Variable<int>(maxDelete.value);
    }
    if (modifyWindowMs.present) {
      map['modify_window_ms'] = Variable<int>(modifyWindowMs.value);
    }
    if (sortOrder.present) {
      map['sort_order'] = Variable<double>(sortOrder.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TaskRowsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('direction: $direction, ')
          ..write('mode: $mode, ')
          ..write('checksum: $checksum, ')
          ..write('localKind: $localKind, ')
          ..write('localPath: $localPath, ')
          ..write('localUri: $localUri, ')
          ..write('compressJson: $compressJson, ')
          ..write('remoteKind: $remoteKind, ')
          ..write('remoteId: $remoteId, ')
          ..write('remotePath: $remotePath, ')
          ..write('uploadConcurrency: $uploadConcurrency, ')
          ..write('downloadConcurrency: $downloadConcurrency, ')
          ..write('deleteGuard: $deleteGuard, ')
          ..write('maxDelete: $maxDelete, ')
          ..write('modifyWindowMs: $modifyWindowMs, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RemoteRowsTable extends RemoteRows
    with TableInfo<$RemoteRowsTable, RemoteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RemoteRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _configJsonMeta = const VerificationMeta(
    'configJson',
  );
  @override
  late final GeneratedColumn<String> configJson = GeneratedColumn<String>(
    'config_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    kind,
    configJson,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'remotes';
  @override
  VerificationContext validateIntegrity(
    Insertable<RemoteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('config_json')) {
      context.handle(
        _configJsonMeta,
        configJson.isAcceptableOrUnknown(data['config_json']!, _configJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_configJsonMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RemoteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RemoteRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      configJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}config_json'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $RemoteRowsTable createAlias(String alias) {
    return $RemoteRowsTable(attachedDatabase, alias);
  }
}

class RemoteRow extends DataClass implements Insertable<RemoteRow> {
  final String id;
  final String name;
  final String kind;

  /// 仅非敏感字段；口令存系统安全存储，本列只保存其引用键。
  final String configJson;
  final int createdAt;
  final int updatedAt;
  const RemoteRow({
    required this.id,
    required this.name,
    required this.kind,
    required this.configJson,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['kind'] = Variable<String>(kind);
    map['config_json'] = Variable<String>(configJson);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  RemoteRowsCompanion toCompanion(bool nullToAbsent) {
    return RemoteRowsCompanion(
      id: Value(id),
      name: Value(name),
      kind: Value(kind),
      configJson: Value(configJson),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory RemoteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RemoteRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      kind: serializer.fromJson<String>(json['kind']),
      configJson: serializer.fromJson<String>(json['configJson']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'kind': serializer.toJson<String>(kind),
      'configJson': serializer.toJson<String>(configJson),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  RemoteRow copyWith({
    String? id,
    String? name,
    String? kind,
    String? configJson,
    int? createdAt,
    int? updatedAt,
  }) => RemoteRow(
    id: id ?? this.id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    configJson: configJson ?? this.configJson,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  RemoteRow copyWithCompanion(RemoteRowsCompanion data) {
    return RemoteRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      kind: data.kind.present ? data.kind.value : this.kind,
      configJson: data.configJson.present
          ? data.configJson.value
          : this.configJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RemoteRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('kind: $kind, ')
          ..write('configJson: $configJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, name, kind, configJson, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RemoteRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.kind == this.kind &&
          other.configJson == this.configJson &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class RemoteRowsCompanion extends UpdateCompanion<RemoteRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> kind;
  final Value<String> configJson;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const RemoteRowsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.kind = const Value.absent(),
    this.configJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RemoteRowsCompanion.insert({
    required String id,
    required String name,
    required String kind,
    required String configJson,
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       kind = Value(kind),
       configJson = Value(configJson),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<RemoteRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? kind,
    Expression<String>? configJson,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (kind != null) 'kind': kind,
      if (configJson != null) 'config_json': configJson,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RemoteRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? kind,
    Value<String>? configJson,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return RemoteRowsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      kind: kind ?? this.kind,
      configJson: configJson ?? this.configJson,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (configJson.present) {
      map['config_json'] = Variable<String>(configJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RemoteRowsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('kind: $kind, ')
          ..write('configJson: $configJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $LanDeviceRowsTable extends LanDeviceRows
    with TableInfo<$LanDeviceRowsTable, LanDeviceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LanDeviceRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _fingerprintMeta = const VerificationMeta(
    'fingerprint',
  );
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
    'fingerprint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _aliasMeta = const VerificationMeta('alias');
  @override
  late final GeneratedColumn<String> alias = GeneratedColumn<String>(
    'alias',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hostMeta = const VerificationMeta('host');
  @override
  late final GeneratedColumn<String> host = GeneratedColumn<String>(
    'host',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _portMeta = const VerificationMeta('port');
  @override
  late final GeneratedColumn<int> port = GeneratedColumn<int>(
    'port',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _trustedMeta = const VerificationMeta(
    'trusted',
  );
  @override
  late final GeneratedColumn<bool> trusted = GeneratedColumn<bool>(
    'trusted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("trusted" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _lastSeenMeta = const VerificationMeta(
    'lastSeen',
  );
  @override
  late final GeneratedColumn<int> lastSeen = GeneratedColumn<int>(
    'last_seen',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    fingerprint,
    alias,
    host,
    port,
    trusted,
    lastSeen,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'lan_devices';
  @override
  VerificationContext validateIntegrity(
    Insertable<LanDeviceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('fingerprint')) {
      context.handle(
        _fingerprintMeta,
        fingerprint.isAcceptableOrUnknown(
          data['fingerprint']!,
          _fingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('alias')) {
      context.handle(
        _aliasMeta,
        alias.isAcceptableOrUnknown(data['alias']!, _aliasMeta),
      );
    } else if (isInserting) {
      context.missing(_aliasMeta);
    }
    if (data.containsKey('host')) {
      context.handle(
        _hostMeta,
        host.isAcceptableOrUnknown(data['host']!, _hostMeta),
      );
    }
    if (data.containsKey('port')) {
      context.handle(
        _portMeta,
        port.isAcceptableOrUnknown(data['port']!, _portMeta),
      );
    }
    if (data.containsKey('trusted')) {
      context.handle(
        _trustedMeta,
        trusted.isAcceptableOrUnknown(data['trusted']!, _trustedMeta),
      );
    }
    if (data.containsKey('last_seen')) {
      context.handle(
        _lastSeenMeta,
        lastSeen.isAcceptableOrUnknown(data['last_seen']!, _lastSeenMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {fingerprint};
  @override
  LanDeviceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LanDeviceRow(
      fingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fingerprint'],
      )!,
      alias: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}alias'],
      )!,
      host: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}host'],
      ),
      port: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}port'],
      ),
      trusted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}trusted'],
      )!,
      lastSeen: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}last_seen'],
      ),
    );
  }

  @override
  $LanDeviceRowsTable createAlias(String alias) {
    return $LanDeviceRowsTable(attachedDatabase, alias);
  }
}

class LanDeviceRow extends DataClass implements Insertable<LanDeviceRow> {
  final String fingerprint;
  final String alias;
  final String? host;
  final int? port;
  final bool trusted;
  final int? lastSeen;
  const LanDeviceRow({
    required this.fingerprint,
    required this.alias,
    this.host,
    this.port,
    required this.trusted,
    this.lastSeen,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['fingerprint'] = Variable<String>(fingerprint);
    map['alias'] = Variable<String>(alias);
    if (!nullToAbsent || host != null) {
      map['host'] = Variable<String>(host);
    }
    if (!nullToAbsent || port != null) {
      map['port'] = Variable<int>(port);
    }
    map['trusted'] = Variable<bool>(trusted);
    if (!nullToAbsent || lastSeen != null) {
      map['last_seen'] = Variable<int>(lastSeen);
    }
    return map;
  }

  LanDeviceRowsCompanion toCompanion(bool nullToAbsent) {
    return LanDeviceRowsCompanion(
      fingerprint: Value(fingerprint),
      alias: Value(alias),
      host: host == null && nullToAbsent ? const Value.absent() : Value(host),
      port: port == null && nullToAbsent ? const Value.absent() : Value(port),
      trusted: Value(trusted),
      lastSeen: lastSeen == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSeen),
    );
  }

  factory LanDeviceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LanDeviceRow(
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      alias: serializer.fromJson<String>(json['alias']),
      host: serializer.fromJson<String?>(json['host']),
      port: serializer.fromJson<int?>(json['port']),
      trusted: serializer.fromJson<bool>(json['trusted']),
      lastSeen: serializer.fromJson<int?>(json['lastSeen']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'fingerprint': serializer.toJson<String>(fingerprint),
      'alias': serializer.toJson<String>(alias),
      'host': serializer.toJson<String?>(host),
      'port': serializer.toJson<int?>(port),
      'trusted': serializer.toJson<bool>(trusted),
      'lastSeen': serializer.toJson<int?>(lastSeen),
    };
  }

  LanDeviceRow copyWith({
    String? fingerprint,
    String? alias,
    Value<String?> host = const Value.absent(),
    Value<int?> port = const Value.absent(),
    bool? trusted,
    Value<int?> lastSeen = const Value.absent(),
  }) => LanDeviceRow(
    fingerprint: fingerprint ?? this.fingerprint,
    alias: alias ?? this.alias,
    host: host.present ? host.value : this.host,
    port: port.present ? port.value : this.port,
    trusted: trusted ?? this.trusted,
    lastSeen: lastSeen.present ? lastSeen.value : this.lastSeen,
  );
  LanDeviceRow copyWithCompanion(LanDeviceRowsCompanion data) {
    return LanDeviceRow(
      fingerprint: data.fingerprint.present
          ? data.fingerprint.value
          : this.fingerprint,
      alias: data.alias.present ? data.alias.value : this.alias,
      host: data.host.present ? data.host.value : this.host,
      port: data.port.present ? data.port.value : this.port,
      trusted: data.trusted.present ? data.trusted.value : this.trusted,
      lastSeen: data.lastSeen.present ? data.lastSeen.value : this.lastSeen,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LanDeviceRow(')
          ..write('fingerprint: $fingerprint, ')
          ..write('alias: $alias, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('trusted: $trusted, ')
          ..write('lastSeen: $lastSeen')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(fingerprint, alias, host, port, trusted, lastSeen);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LanDeviceRow &&
          other.fingerprint == this.fingerprint &&
          other.alias == this.alias &&
          other.host == this.host &&
          other.port == this.port &&
          other.trusted == this.trusted &&
          other.lastSeen == this.lastSeen);
}

class LanDeviceRowsCompanion extends UpdateCompanion<LanDeviceRow> {
  final Value<String> fingerprint;
  final Value<String> alias;
  final Value<String?> host;
  final Value<int?> port;
  final Value<bool> trusted;
  final Value<int?> lastSeen;
  final Value<int> rowid;
  const LanDeviceRowsCompanion({
    this.fingerprint = const Value.absent(),
    this.alias = const Value.absent(),
    this.host = const Value.absent(),
    this.port = const Value.absent(),
    this.trusted = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LanDeviceRowsCompanion.insert({
    required String fingerprint,
    required String alias,
    this.host = const Value.absent(),
    this.port = const Value.absent(),
    this.trusted = const Value.absent(),
    this.lastSeen = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : fingerprint = Value(fingerprint),
       alias = Value(alias);
  static Insertable<LanDeviceRow> custom({
    Expression<String>? fingerprint,
    Expression<String>? alias,
    Expression<String>? host,
    Expression<int>? port,
    Expression<bool>? trusted,
    Expression<int>? lastSeen,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (alias != null) 'alias': alias,
      if (host != null) 'host': host,
      if (port != null) 'port': port,
      if (trusted != null) 'trusted': trusted,
      if (lastSeen != null) 'last_seen': lastSeen,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LanDeviceRowsCompanion copyWith({
    Value<String>? fingerprint,
    Value<String>? alias,
    Value<String?>? host,
    Value<int?>? port,
    Value<bool>? trusted,
    Value<int?>? lastSeen,
    Value<int>? rowid,
  }) {
    return LanDeviceRowsCompanion(
      fingerprint: fingerprint ?? this.fingerprint,
      alias: alias ?? this.alias,
      host: host ?? this.host,
      port: port ?? this.port,
      trusted: trusted ?? this.trusted,
      lastSeen: lastSeen ?? this.lastSeen,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (alias.present) {
      map['alias'] = Variable<String>(alias.value);
    }
    if (host.present) {
      map['host'] = Variable<String>(host.value);
    }
    if (port.present) {
      map['port'] = Variable<int>(port.value);
    }
    if (trusted.present) {
      map['trusted'] = Variable<bool>(trusted.value);
    }
    if (lastSeen.present) {
      map['last_seen'] = Variable<int>(lastSeen.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LanDeviceRowsCompanion(')
          ..write('fingerprint: $fingerprint, ')
          ..write('alias: $alias, ')
          ..write('host: $host, ')
          ..write('port: $port, ')
          ..write('trusted: $trusted, ')
          ..write('lastSeen: $lastSeen, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GlobalExcludeRowsTable extends GlobalExcludeRows
    with TableInfo<$GlobalExcludeRowsTable, GlobalExcludeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GlobalExcludeRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _patternMeta = const VerificationMeta(
    'pattern',
  );
  @override
  late final GeneratedColumn<String> pattern = GeneratedColumn<String>(
    'pattern',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isRegexMeta = const VerificationMeta(
    'isRegex',
  );
  @override
  late final GeneratedColumn<bool> isRegex = GeneratedColumn<bool>(
    'is_regex',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_regex" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, kind, pattern, isRegex, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'global_excludes';
  @override
  VerificationContext validateIntegrity(
    Insertable<GlobalExcludeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('pattern')) {
      context.handle(
        _patternMeta,
        pattern.isAcceptableOrUnknown(data['pattern']!, _patternMeta),
      );
    } else if (isInserting) {
      context.missing(_patternMeta);
    }
    if (data.containsKey('is_regex')) {
      context.handle(
        _isRegexMeta,
        isRegex.isAcceptableOrUnknown(data['is_regex']!, _isRegexMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GlobalExcludeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GlobalExcludeRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      pattern: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pattern'],
      )!,
      isRegex: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_regex'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $GlobalExcludeRowsTable createAlias(String alias) {
    return $GlobalExcludeRowsTable(attachedDatabase, alias);
  }
}

class GlobalExcludeRow extends DataClass
    implements Insertable<GlobalExcludeRow> {
  final String id;
  final String kind;
  final String pattern;
  final bool isRegex;
  final int createdAt;
  const GlobalExcludeRow({
    required this.id,
    required this.kind,
    required this.pattern,
    required this.isRegex,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    map['pattern'] = Variable<String>(pattern);
    map['is_regex'] = Variable<bool>(isRegex);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  GlobalExcludeRowsCompanion toCompanion(bool nullToAbsent) {
    return GlobalExcludeRowsCompanion(
      id: Value(id),
      kind: Value(kind),
      pattern: Value(pattern),
      isRegex: Value(isRegex),
      createdAt: Value(createdAt),
    );
  }

  factory GlobalExcludeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GlobalExcludeRow(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      pattern: serializer.fromJson<String>(json['pattern']),
      isRegex: serializer.fromJson<bool>(json['isRegex']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'pattern': serializer.toJson<String>(pattern),
      'isRegex': serializer.toJson<bool>(isRegex),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  GlobalExcludeRow copyWith({
    String? id,
    String? kind,
    String? pattern,
    bool? isRegex,
    int? createdAt,
  }) => GlobalExcludeRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    pattern: pattern ?? this.pattern,
    isRegex: isRegex ?? this.isRegex,
    createdAt: createdAt ?? this.createdAt,
  );
  GlobalExcludeRow copyWithCompanion(GlobalExcludeRowsCompanion data) {
    return GlobalExcludeRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      pattern: data.pattern.present ? data.pattern.value : this.pattern,
      isRegex: data.isRegex.present ? data.isRegex.value : this.isRegex,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GlobalExcludeRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('pattern: $pattern, ')
          ..write('isRegex: $isRegex, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, kind, pattern, isRegex, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GlobalExcludeRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.pattern == this.pattern &&
          other.isRegex == this.isRegex &&
          other.createdAt == this.createdAt);
}

class GlobalExcludeRowsCompanion extends UpdateCompanion<GlobalExcludeRow> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String> pattern;
  final Value<bool> isRegex;
  final Value<int> createdAt;
  final Value<int> rowid;
  const GlobalExcludeRowsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.pattern = const Value.absent(),
    this.isRegex = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GlobalExcludeRowsCompanion.insert({
    required String id,
    required String kind,
    required String pattern,
    this.isRegex = const Value.absent(),
    required int createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       pattern = Value(pattern),
       createdAt = Value(createdAt);
  static Insertable<GlobalExcludeRow> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? pattern,
    Expression<bool>? isRegex,
    Expression<int>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (pattern != null) 'pattern': pattern,
      if (isRegex != null) 'is_regex': isRegex,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GlobalExcludeRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String>? pattern,
    Value<bool>? isRegex,
    Value<int>? createdAt,
    Value<int>? rowid,
  }) {
    return GlobalExcludeRowsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      pattern: pattern ?? this.pattern,
      isRegex: isRegex ?? this.isRegex,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (pattern.present) {
      map['pattern'] = Variable<String>(pattern.value);
    }
    if (isRegex.present) {
      map['is_regex'] = Variable<bool>(isRegex.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GlobalExcludeRowsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('pattern: $pattern, ')
          ..write('isRegex: $isRegex, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RunRowsTable extends RunRows with TableInfo<$RunRowsTable, RunRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RunRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _taskIdMeta = const VerificationMeta('taskId');
  @override
  late final GeneratedColumn<String> taskId = GeneratedColumn<String>(
    'task_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES tasks (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _phaseMeta = const VerificationMeta('phase');
  @override
  late final GeneratedColumn<String> phase = GeneratedColumn<String>(
    'phase',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta(
    'startedAt',
  );
  @override
  late final GeneratedColumn<int> startedAt = GeneratedColumn<int>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _finishedAtMeta = const VerificationMeta(
    'finishedAt',
  );
  @override
  late final GeneratedColumn<int> finishedAt = GeneratedColumn<int>(
    'finished_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _plannedFilesMeta = const VerificationMeta(
    'plannedFiles',
  );
  @override
  late final GeneratedColumn<int> plannedFiles = GeneratedColumn<int>(
    'planned_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _plannedBytesMeta = const VerificationMeta(
    'plannedBytes',
  );
  @override
  late final GeneratedColumn<int> plannedBytes = GeneratedColumn<int>(
    'planned_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _doneFilesMeta = const VerificationMeta(
    'doneFiles',
  );
  @override
  late final GeneratedColumn<int> doneFiles = GeneratedColumn<int>(
    'done_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _doneBytesMeta = const VerificationMeta(
    'doneBytes',
  );
  @override
  late final GeneratedColumn<int> doneBytes = GeneratedColumn<int>(
    'done_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _deletedFilesMeta = const VerificationMeta(
    'deletedFiles',
  );
  @override
  late final GeneratedColumn<int> deletedFiles = GeneratedColumn<int>(
    'deleted_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _skippedFilesMeta = const VerificationMeta(
    'skippedFiles',
  );
  @override
  late final GeneratedColumn<int> skippedFiles = GeneratedColumn<int>(
    'skipped_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _errorCodeMeta = const VerificationMeta(
    'errorCode',
  );
  @override
  late final GeneratedColumn<String> errorCode = GeneratedColumn<String>(
    'error_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta(
    'errorMessage',
  );
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _checkpointJsonMeta = const VerificationMeta(
    'checkpointJson',
  );
  @override
  late final GeneratedColumn<String> checkpointJson = GeneratedColumn<String>(
    'checkpoint_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    taskId,
    status,
    phase,
    startedAt,
    finishedAt,
    plannedFiles,
    plannedBytes,
    doneFiles,
    doneBytes,
    deletedFiles,
    skippedFiles,
    errorCode,
    errorMessage,
    checkpointJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'runs';
  @override
  VerificationContext validateIntegrity(
    Insertable<RunRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('task_id')) {
      context.handle(
        _taskIdMeta,
        taskId.isAcceptableOrUnknown(data['task_id']!, _taskIdMeta),
      );
    } else if (isInserting) {
      context.missing(_taskIdMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('phase')) {
      context.handle(
        _phaseMeta,
        phase.isAcceptableOrUnknown(data['phase']!, _phaseMeta),
      );
    } else if (isInserting) {
      context.missing(_phaseMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(
        _startedAtMeta,
        startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('finished_at')) {
      context.handle(
        _finishedAtMeta,
        finishedAt.isAcceptableOrUnknown(data['finished_at']!, _finishedAtMeta),
      );
    }
    if (data.containsKey('planned_files')) {
      context.handle(
        _plannedFilesMeta,
        plannedFiles.isAcceptableOrUnknown(
          data['planned_files']!,
          _plannedFilesMeta,
        ),
      );
    }
    if (data.containsKey('planned_bytes')) {
      context.handle(
        _plannedBytesMeta,
        plannedBytes.isAcceptableOrUnknown(
          data['planned_bytes']!,
          _plannedBytesMeta,
        ),
      );
    }
    if (data.containsKey('done_files')) {
      context.handle(
        _doneFilesMeta,
        doneFiles.isAcceptableOrUnknown(data['done_files']!, _doneFilesMeta),
      );
    }
    if (data.containsKey('done_bytes')) {
      context.handle(
        _doneBytesMeta,
        doneBytes.isAcceptableOrUnknown(data['done_bytes']!, _doneBytesMeta),
      );
    }
    if (data.containsKey('deleted_files')) {
      context.handle(
        _deletedFilesMeta,
        deletedFiles.isAcceptableOrUnknown(
          data['deleted_files']!,
          _deletedFilesMeta,
        ),
      );
    }
    if (data.containsKey('skipped_files')) {
      context.handle(
        _skippedFilesMeta,
        skippedFiles.isAcceptableOrUnknown(
          data['skipped_files']!,
          _skippedFilesMeta,
        ),
      );
    }
    if (data.containsKey('error_code')) {
      context.handle(
        _errorCodeMeta,
        errorCode.isAcceptableOrUnknown(data['error_code']!, _errorCodeMeta),
      );
    }
    if (data.containsKey('error_message')) {
      context.handle(
        _errorMessageMeta,
        errorMessage.isAcceptableOrUnknown(
          data['error_message']!,
          _errorMessageMeta,
        ),
      );
    }
    if (data.containsKey('checkpoint_json')) {
      context.handle(
        _checkpointJsonMeta,
        checkpointJson.isAcceptableOrUnknown(
          data['checkpoint_json']!,
          _checkpointJsonMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RunRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RunRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      taskId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}task_id'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      phase: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}phase'],
      )!,
      startedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}started_at'],
      )!,
      finishedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}finished_at'],
      ),
      plannedFiles: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}planned_files'],
      )!,
      plannedBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}planned_bytes'],
      )!,
      doneFiles: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}done_files'],
      )!,
      doneBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}done_bytes'],
      )!,
      deletedFiles: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}deleted_files'],
      )!,
      skippedFiles: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skipped_files'],
      )!,
      errorCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_code'],
      ),
      errorMessage: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_message'],
      ),
      checkpointJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}checkpoint_json'],
      ),
    );
  }

  @override
  $RunRowsTable createAlias(String alias) {
    return $RunRowsTable(attachedDatabase, alias);
  }
}

class RunRow extends DataClass implements Insertable<RunRow> {
  final String id;
  final String taskId;
  final String status;
  final String phase;
  final int startedAt;
  final int? finishedAt;
  final int plannedFiles;
  final int plannedBytes;
  final int doneFiles;
  final int doneBytes;
  final int deletedFiles;
  final int skippedFiles;
  final String? errorCode;
  final String? errorMessage;
  final String? checkpointJson;
  const RunRow({
    required this.id,
    required this.taskId,
    required this.status,
    required this.phase,
    required this.startedAt,
    this.finishedAt,
    required this.plannedFiles,
    required this.plannedBytes,
    required this.doneFiles,
    required this.doneBytes,
    required this.deletedFiles,
    required this.skippedFiles,
    this.errorCode,
    this.errorMessage,
    this.checkpointJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['task_id'] = Variable<String>(taskId);
    map['status'] = Variable<String>(status);
    map['phase'] = Variable<String>(phase);
    map['started_at'] = Variable<int>(startedAt);
    if (!nullToAbsent || finishedAt != null) {
      map['finished_at'] = Variable<int>(finishedAt);
    }
    map['planned_files'] = Variable<int>(plannedFiles);
    map['planned_bytes'] = Variable<int>(plannedBytes);
    map['done_files'] = Variable<int>(doneFiles);
    map['done_bytes'] = Variable<int>(doneBytes);
    map['deleted_files'] = Variable<int>(deletedFiles);
    map['skipped_files'] = Variable<int>(skippedFiles);
    if (!nullToAbsent || errorCode != null) {
      map['error_code'] = Variable<String>(errorCode);
    }
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    if (!nullToAbsent || checkpointJson != null) {
      map['checkpoint_json'] = Variable<String>(checkpointJson);
    }
    return map;
  }

  RunRowsCompanion toCompanion(bool nullToAbsent) {
    return RunRowsCompanion(
      id: Value(id),
      taskId: Value(taskId),
      status: Value(status),
      phase: Value(phase),
      startedAt: Value(startedAt),
      finishedAt: finishedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(finishedAt),
      plannedFiles: Value(plannedFiles),
      plannedBytes: Value(plannedBytes),
      doneFiles: Value(doneFiles),
      doneBytes: Value(doneBytes),
      deletedFiles: Value(deletedFiles),
      skippedFiles: Value(skippedFiles),
      errorCode: errorCode == null && nullToAbsent
          ? const Value.absent()
          : Value(errorCode),
      errorMessage: errorMessage == null && nullToAbsent
          ? const Value.absent()
          : Value(errorMessage),
      checkpointJson: checkpointJson == null && nullToAbsent
          ? const Value.absent()
          : Value(checkpointJson),
    );
  }

  factory RunRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RunRow(
      id: serializer.fromJson<String>(json['id']),
      taskId: serializer.fromJson<String>(json['taskId']),
      status: serializer.fromJson<String>(json['status']),
      phase: serializer.fromJson<String>(json['phase']),
      startedAt: serializer.fromJson<int>(json['startedAt']),
      finishedAt: serializer.fromJson<int?>(json['finishedAt']),
      plannedFiles: serializer.fromJson<int>(json['plannedFiles']),
      plannedBytes: serializer.fromJson<int>(json['plannedBytes']),
      doneFiles: serializer.fromJson<int>(json['doneFiles']),
      doneBytes: serializer.fromJson<int>(json['doneBytes']),
      deletedFiles: serializer.fromJson<int>(json['deletedFiles']),
      skippedFiles: serializer.fromJson<int>(json['skippedFiles']),
      errorCode: serializer.fromJson<String?>(json['errorCode']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
      checkpointJson: serializer.fromJson<String?>(json['checkpointJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'taskId': serializer.toJson<String>(taskId),
      'status': serializer.toJson<String>(status),
      'phase': serializer.toJson<String>(phase),
      'startedAt': serializer.toJson<int>(startedAt),
      'finishedAt': serializer.toJson<int?>(finishedAt),
      'plannedFiles': serializer.toJson<int>(plannedFiles),
      'plannedBytes': serializer.toJson<int>(plannedBytes),
      'doneFiles': serializer.toJson<int>(doneFiles),
      'doneBytes': serializer.toJson<int>(doneBytes),
      'deletedFiles': serializer.toJson<int>(deletedFiles),
      'skippedFiles': serializer.toJson<int>(skippedFiles),
      'errorCode': serializer.toJson<String?>(errorCode),
      'errorMessage': serializer.toJson<String?>(errorMessage),
      'checkpointJson': serializer.toJson<String?>(checkpointJson),
    };
  }

  RunRow copyWith({
    String? id,
    String? taskId,
    String? status,
    String? phase,
    int? startedAt,
    Value<int?> finishedAt = const Value.absent(),
    int? plannedFiles,
    int? plannedBytes,
    int? doneFiles,
    int? doneBytes,
    int? deletedFiles,
    int? skippedFiles,
    Value<String?> errorCode = const Value.absent(),
    Value<String?> errorMessage = const Value.absent(),
    Value<String?> checkpointJson = const Value.absent(),
  }) => RunRow(
    id: id ?? this.id,
    taskId: taskId ?? this.taskId,
    status: status ?? this.status,
    phase: phase ?? this.phase,
    startedAt: startedAt ?? this.startedAt,
    finishedAt: finishedAt.present ? finishedAt.value : this.finishedAt,
    plannedFiles: plannedFiles ?? this.plannedFiles,
    plannedBytes: plannedBytes ?? this.plannedBytes,
    doneFiles: doneFiles ?? this.doneFiles,
    doneBytes: doneBytes ?? this.doneBytes,
    deletedFiles: deletedFiles ?? this.deletedFiles,
    skippedFiles: skippedFiles ?? this.skippedFiles,
    errorCode: errorCode.present ? errorCode.value : this.errorCode,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
    checkpointJson: checkpointJson.present
        ? checkpointJson.value
        : this.checkpointJson,
  );
  RunRow copyWithCompanion(RunRowsCompanion data) {
    return RunRow(
      id: data.id.present ? data.id.value : this.id,
      taskId: data.taskId.present ? data.taskId.value : this.taskId,
      status: data.status.present ? data.status.value : this.status,
      phase: data.phase.present ? data.phase.value : this.phase,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      finishedAt: data.finishedAt.present
          ? data.finishedAt.value
          : this.finishedAt,
      plannedFiles: data.plannedFiles.present
          ? data.plannedFiles.value
          : this.plannedFiles,
      plannedBytes: data.plannedBytes.present
          ? data.plannedBytes.value
          : this.plannedBytes,
      doneFiles: data.doneFiles.present ? data.doneFiles.value : this.doneFiles,
      doneBytes: data.doneBytes.present ? data.doneBytes.value : this.doneBytes,
      deletedFiles: data.deletedFiles.present
          ? data.deletedFiles.value
          : this.deletedFiles,
      skippedFiles: data.skippedFiles.present
          ? data.skippedFiles.value
          : this.skippedFiles,
      errorCode: data.errorCode.present ? data.errorCode.value : this.errorCode,
      errorMessage: data.errorMessage.present
          ? data.errorMessage.value
          : this.errorMessage,
      checkpointJson: data.checkpointJson.present
          ? data.checkpointJson.value
          : this.checkpointJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RunRow(')
          ..write('id: $id, ')
          ..write('taskId: $taskId, ')
          ..write('status: $status, ')
          ..write('phase: $phase, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('plannedFiles: $plannedFiles, ')
          ..write('plannedBytes: $plannedBytes, ')
          ..write('doneFiles: $doneFiles, ')
          ..write('doneBytes: $doneBytes, ')
          ..write('deletedFiles: $deletedFiles, ')
          ..write('skippedFiles: $skippedFiles, ')
          ..write('errorCode: $errorCode, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('checkpointJson: $checkpointJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    taskId,
    status,
    phase,
    startedAt,
    finishedAt,
    plannedFiles,
    plannedBytes,
    doneFiles,
    doneBytes,
    deletedFiles,
    skippedFiles,
    errorCode,
    errorMessage,
    checkpointJson,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RunRow &&
          other.id == this.id &&
          other.taskId == this.taskId &&
          other.status == this.status &&
          other.phase == this.phase &&
          other.startedAt == this.startedAt &&
          other.finishedAt == this.finishedAt &&
          other.plannedFiles == this.plannedFiles &&
          other.plannedBytes == this.plannedBytes &&
          other.doneFiles == this.doneFiles &&
          other.doneBytes == this.doneBytes &&
          other.deletedFiles == this.deletedFiles &&
          other.skippedFiles == this.skippedFiles &&
          other.errorCode == this.errorCode &&
          other.errorMessage == this.errorMessage &&
          other.checkpointJson == this.checkpointJson);
}

class RunRowsCompanion extends UpdateCompanion<RunRow> {
  final Value<String> id;
  final Value<String> taskId;
  final Value<String> status;
  final Value<String> phase;
  final Value<int> startedAt;
  final Value<int?> finishedAt;
  final Value<int> plannedFiles;
  final Value<int> plannedBytes;
  final Value<int> doneFiles;
  final Value<int> doneBytes;
  final Value<int> deletedFiles;
  final Value<int> skippedFiles;
  final Value<String?> errorCode;
  final Value<String?> errorMessage;
  final Value<String?> checkpointJson;
  final Value<int> rowid;
  const RunRowsCompanion({
    this.id = const Value.absent(),
    this.taskId = const Value.absent(),
    this.status = const Value.absent(),
    this.phase = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.finishedAt = const Value.absent(),
    this.plannedFiles = const Value.absent(),
    this.plannedBytes = const Value.absent(),
    this.doneFiles = const Value.absent(),
    this.doneBytes = const Value.absent(),
    this.deletedFiles = const Value.absent(),
    this.skippedFiles = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.checkpointJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RunRowsCompanion.insert({
    required String id,
    required String taskId,
    required String status,
    required String phase,
    required int startedAt,
    this.finishedAt = const Value.absent(),
    this.plannedFiles = const Value.absent(),
    this.plannedBytes = const Value.absent(),
    this.doneFiles = const Value.absent(),
    this.doneBytes = const Value.absent(),
    this.deletedFiles = const Value.absent(),
    this.skippedFiles = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.checkpointJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       taskId = Value(taskId),
       status = Value(status),
       phase = Value(phase),
       startedAt = Value(startedAt);
  static Insertable<RunRow> custom({
    Expression<String>? id,
    Expression<String>? taskId,
    Expression<String>? status,
    Expression<String>? phase,
    Expression<int>? startedAt,
    Expression<int>? finishedAt,
    Expression<int>? plannedFiles,
    Expression<int>? plannedBytes,
    Expression<int>? doneFiles,
    Expression<int>? doneBytes,
    Expression<int>? deletedFiles,
    Expression<int>? skippedFiles,
    Expression<String>? errorCode,
    Expression<String>? errorMessage,
    Expression<String>? checkpointJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (taskId != null) 'task_id': taskId,
      if (status != null) 'status': status,
      if (phase != null) 'phase': phase,
      if (startedAt != null) 'started_at': startedAt,
      if (finishedAt != null) 'finished_at': finishedAt,
      if (plannedFiles != null) 'planned_files': plannedFiles,
      if (plannedBytes != null) 'planned_bytes': plannedBytes,
      if (doneFiles != null) 'done_files': doneFiles,
      if (doneBytes != null) 'done_bytes': doneBytes,
      if (deletedFiles != null) 'deleted_files': deletedFiles,
      if (skippedFiles != null) 'skipped_files': skippedFiles,
      if (errorCode != null) 'error_code': errorCode,
      if (errorMessage != null) 'error_message': errorMessage,
      if (checkpointJson != null) 'checkpoint_json': checkpointJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RunRowsCompanion copyWith({
    Value<String>? id,
    Value<String>? taskId,
    Value<String>? status,
    Value<String>? phase,
    Value<int>? startedAt,
    Value<int?>? finishedAt,
    Value<int>? plannedFiles,
    Value<int>? plannedBytes,
    Value<int>? doneFiles,
    Value<int>? doneBytes,
    Value<int>? deletedFiles,
    Value<int>? skippedFiles,
    Value<String?>? errorCode,
    Value<String?>? errorMessage,
    Value<String?>? checkpointJson,
    Value<int>? rowid,
  }) {
    return RunRowsCompanion(
      id: id ?? this.id,
      taskId: taskId ?? this.taskId,
      status: status ?? this.status,
      phase: phase ?? this.phase,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      plannedFiles: plannedFiles ?? this.plannedFiles,
      plannedBytes: plannedBytes ?? this.plannedBytes,
      doneFiles: doneFiles ?? this.doneFiles,
      doneBytes: doneBytes ?? this.doneBytes,
      deletedFiles: deletedFiles ?? this.deletedFiles,
      skippedFiles: skippedFiles ?? this.skippedFiles,
      errorCode: errorCode ?? this.errorCode,
      errorMessage: errorMessage ?? this.errorMessage,
      checkpointJson: checkpointJson ?? this.checkpointJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (taskId.present) {
      map['task_id'] = Variable<String>(taskId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (phase.present) {
      map['phase'] = Variable<String>(phase.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<int>(startedAt.value);
    }
    if (finishedAt.present) {
      map['finished_at'] = Variable<int>(finishedAt.value);
    }
    if (plannedFiles.present) {
      map['planned_files'] = Variable<int>(plannedFiles.value);
    }
    if (plannedBytes.present) {
      map['planned_bytes'] = Variable<int>(plannedBytes.value);
    }
    if (doneFiles.present) {
      map['done_files'] = Variable<int>(doneFiles.value);
    }
    if (doneBytes.present) {
      map['done_bytes'] = Variable<int>(doneBytes.value);
    }
    if (deletedFiles.present) {
      map['deleted_files'] = Variable<int>(deletedFiles.value);
    }
    if (skippedFiles.present) {
      map['skipped_files'] = Variable<int>(skippedFiles.value);
    }
    if (errorCode.present) {
      map['error_code'] = Variable<String>(errorCode.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (checkpointJson.present) {
      map['checkpoint_json'] = Variable<String>(checkpointJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RunRowsCompanion(')
          ..write('id: $id, ')
          ..write('taskId: $taskId, ')
          ..write('status: $status, ')
          ..write('phase: $phase, ')
          ..write('startedAt: $startedAt, ')
          ..write('finishedAt: $finishedAt, ')
          ..write('plannedFiles: $plannedFiles, ')
          ..write('plannedBytes: $plannedBytes, ')
          ..write('doneFiles: $doneFiles, ')
          ..write('doneBytes: $doneBytes, ')
          ..write('deletedFiles: $deletedFiles, ')
          ..write('skippedFiles: $skippedFiles, ')
          ..write('errorCode: $errorCode, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('checkpointJson: $checkpointJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RunItemRowsTable extends RunItemRows
    with TableInfo<$RunItemRowsTable, RunItemRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RunItemRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _runIdMeta = const VerificationMeta('runId');
  @override
  late final GeneratedColumn<String> runId = GeneratedColumn<String>(
    'run_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES runs (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _relPathMeta = const VerificationMeta(
    'relPath',
  );
  @override
  late final GeneratedColumn<String> relPath = GeneratedColumn<String>(
    'rel_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _actionMeta = const VerificationMeta('action');
  @override
  late final GeneratedColumn<String> action = GeneratedColumn<String>(
    'action',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bytesMeta = const VerificationMeta('bytes');
  @override
  late final GeneratedColumn<int> bytes = GeneratedColumn<int>(
    'bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _mtimeMeta = const VerificationMeta('mtime');
  @override
  late final GeneratedColumn<int> mtime = GeneratedColumn<int>(
    'mtime',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _errorCodeMeta = const VerificationMeta(
    'errorCode',
  );
  @override
  late final GeneratedColumn<String> errorCode = GeneratedColumn<String>(
    'error_code',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    runId,
    relPath,
    action,
    status,
    bytes,
    mtime,
    durationMs,
    errorCode,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'run_items';
  @override
  VerificationContext validateIntegrity(
    Insertable<RunItemRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('run_id')) {
      context.handle(
        _runIdMeta,
        runId.isAcceptableOrUnknown(data['run_id']!, _runIdMeta),
      );
    } else if (isInserting) {
      context.missing(_runIdMeta);
    }
    if (data.containsKey('rel_path')) {
      context.handle(
        _relPathMeta,
        relPath.isAcceptableOrUnknown(data['rel_path']!, _relPathMeta),
      );
    } else if (isInserting) {
      context.missing(_relPathMeta);
    }
    if (data.containsKey('action')) {
      context.handle(
        _actionMeta,
        action.isAcceptableOrUnknown(data['action']!, _actionMeta),
      );
    } else if (isInserting) {
      context.missing(_actionMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('bytes')) {
      context.handle(
        _bytesMeta,
        bytes.isAcceptableOrUnknown(data['bytes']!, _bytesMeta),
      );
    }
    if (data.containsKey('mtime')) {
      context.handle(
        _mtimeMeta,
        mtime.isAcceptableOrUnknown(data['mtime']!, _mtimeMeta),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('error_code')) {
      context.handle(
        _errorCodeMeta,
        errorCode.isAcceptableOrUnknown(data['error_code']!, _errorCodeMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {runId, relPath, action};
  @override
  RunItemRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RunItemRow(
      runId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}run_id'],
      )!,
      relPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rel_path'],
      )!,
      action: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}action'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      bytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bytes'],
      )!,
      mtime: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}mtime'],
      ),
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      errorCode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error_code'],
      ),
    );
  }

  @override
  $RunItemRowsTable createAlias(String alias) {
    return $RunItemRowsTable(attachedDatabase, alias);
  }
}

class RunItemRow extends DataClass implements Insertable<RunItemRow> {
  final String runId;
  final String relPath;
  final String action;
  final String status;
  final int bytes;

  /// 文件修改时间（epoch ms）；删除项记录被删文件原本的时间。
  final int? mtime;
  final int durationMs;
  final String? errorCode;
  const RunItemRow({
    required this.runId,
    required this.relPath,
    required this.action,
    required this.status,
    required this.bytes,
    this.mtime,
    required this.durationMs,
    this.errorCode,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['run_id'] = Variable<String>(runId);
    map['rel_path'] = Variable<String>(relPath);
    map['action'] = Variable<String>(action);
    map['status'] = Variable<String>(status);
    map['bytes'] = Variable<int>(bytes);
    if (!nullToAbsent || mtime != null) {
      map['mtime'] = Variable<int>(mtime);
    }
    map['duration_ms'] = Variable<int>(durationMs);
    if (!nullToAbsent || errorCode != null) {
      map['error_code'] = Variable<String>(errorCode);
    }
    return map;
  }

  RunItemRowsCompanion toCompanion(bool nullToAbsent) {
    return RunItemRowsCompanion(
      runId: Value(runId),
      relPath: Value(relPath),
      action: Value(action),
      status: Value(status),
      bytes: Value(bytes),
      mtime: mtime == null && nullToAbsent
          ? const Value.absent()
          : Value(mtime),
      durationMs: Value(durationMs),
      errorCode: errorCode == null && nullToAbsent
          ? const Value.absent()
          : Value(errorCode),
    );
  }

  factory RunItemRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RunItemRow(
      runId: serializer.fromJson<String>(json['runId']),
      relPath: serializer.fromJson<String>(json['relPath']),
      action: serializer.fromJson<String>(json['action']),
      status: serializer.fromJson<String>(json['status']),
      bytes: serializer.fromJson<int>(json['bytes']),
      mtime: serializer.fromJson<int?>(json['mtime']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      errorCode: serializer.fromJson<String?>(json['errorCode']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'runId': serializer.toJson<String>(runId),
      'relPath': serializer.toJson<String>(relPath),
      'action': serializer.toJson<String>(action),
      'status': serializer.toJson<String>(status),
      'bytes': serializer.toJson<int>(bytes),
      'mtime': serializer.toJson<int?>(mtime),
      'durationMs': serializer.toJson<int>(durationMs),
      'errorCode': serializer.toJson<String?>(errorCode),
    };
  }

  RunItemRow copyWith({
    String? runId,
    String? relPath,
    String? action,
    String? status,
    int? bytes,
    Value<int?> mtime = const Value.absent(),
    int? durationMs,
    Value<String?> errorCode = const Value.absent(),
  }) => RunItemRow(
    runId: runId ?? this.runId,
    relPath: relPath ?? this.relPath,
    action: action ?? this.action,
    status: status ?? this.status,
    bytes: bytes ?? this.bytes,
    mtime: mtime.present ? mtime.value : this.mtime,
    durationMs: durationMs ?? this.durationMs,
    errorCode: errorCode.present ? errorCode.value : this.errorCode,
  );
  RunItemRow copyWithCompanion(RunItemRowsCompanion data) {
    return RunItemRow(
      runId: data.runId.present ? data.runId.value : this.runId,
      relPath: data.relPath.present ? data.relPath.value : this.relPath,
      action: data.action.present ? data.action.value : this.action,
      status: data.status.present ? data.status.value : this.status,
      bytes: data.bytes.present ? data.bytes.value : this.bytes,
      mtime: data.mtime.present ? data.mtime.value : this.mtime,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      errorCode: data.errorCode.present ? data.errorCode.value : this.errorCode,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RunItemRow(')
          ..write('runId: $runId, ')
          ..write('relPath: $relPath, ')
          ..write('action: $action, ')
          ..write('status: $status, ')
          ..write('bytes: $bytes, ')
          ..write('mtime: $mtime, ')
          ..write('durationMs: $durationMs, ')
          ..write('errorCode: $errorCode')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    runId,
    relPath,
    action,
    status,
    bytes,
    mtime,
    durationMs,
    errorCode,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RunItemRow &&
          other.runId == this.runId &&
          other.relPath == this.relPath &&
          other.action == this.action &&
          other.status == this.status &&
          other.bytes == this.bytes &&
          other.mtime == this.mtime &&
          other.durationMs == this.durationMs &&
          other.errorCode == this.errorCode);
}

class RunItemRowsCompanion extends UpdateCompanion<RunItemRow> {
  final Value<String> runId;
  final Value<String> relPath;
  final Value<String> action;
  final Value<String> status;
  final Value<int> bytes;
  final Value<int?> mtime;
  final Value<int> durationMs;
  final Value<String?> errorCode;
  final Value<int> rowid;
  const RunItemRowsCompanion({
    this.runId = const Value.absent(),
    this.relPath = const Value.absent(),
    this.action = const Value.absent(),
    this.status = const Value.absent(),
    this.bytes = const Value.absent(),
    this.mtime = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RunItemRowsCompanion.insert({
    required String runId,
    required String relPath,
    required String action,
    required String status,
    this.bytes = const Value.absent(),
    this.mtime = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.errorCode = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : runId = Value(runId),
       relPath = Value(relPath),
       action = Value(action),
       status = Value(status);
  static Insertable<RunItemRow> custom({
    Expression<String>? runId,
    Expression<String>? relPath,
    Expression<String>? action,
    Expression<String>? status,
    Expression<int>? bytes,
    Expression<int>? mtime,
    Expression<int>? durationMs,
    Expression<String>? errorCode,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (runId != null) 'run_id': runId,
      if (relPath != null) 'rel_path': relPath,
      if (action != null) 'action': action,
      if (status != null) 'status': status,
      if (bytes != null) 'bytes': bytes,
      if (mtime != null) 'mtime': mtime,
      if (durationMs != null) 'duration_ms': durationMs,
      if (errorCode != null) 'error_code': errorCode,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RunItemRowsCompanion copyWith({
    Value<String>? runId,
    Value<String>? relPath,
    Value<String>? action,
    Value<String>? status,
    Value<int>? bytes,
    Value<int?>? mtime,
    Value<int>? durationMs,
    Value<String?>? errorCode,
    Value<int>? rowid,
  }) {
    return RunItemRowsCompanion(
      runId: runId ?? this.runId,
      relPath: relPath ?? this.relPath,
      action: action ?? this.action,
      status: status ?? this.status,
      bytes: bytes ?? this.bytes,
      mtime: mtime ?? this.mtime,
      durationMs: durationMs ?? this.durationMs,
      errorCode: errorCode ?? this.errorCode,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (runId.present) {
      map['run_id'] = Variable<String>(runId.value);
    }
    if (relPath.present) {
      map['rel_path'] = Variable<String>(relPath.value);
    }
    if (action.present) {
      map['action'] = Variable<String>(action.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (bytes.present) {
      map['bytes'] = Variable<int>(bytes.value);
    }
    if (mtime.present) {
      map['mtime'] = Variable<int>(mtime.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (errorCode.present) {
      map['error_code'] = Variable<String>(errorCode.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RunItemRowsCompanion(')
          ..write('runId: $runId, ')
          ..write('relPath: $relPath, ')
          ..write('action: $action, ')
          ..write('status: $status, ')
          ..write('bytes: $bytes, ')
          ..write('mtime: $mtime, ')
          ..write('durationMs: $durationMs, ')
          ..write('errorCode: $errorCode, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FileIndexRowsTable extends FileIndexRows
    with TableInfo<$FileIndexRowsTable, FileIndexRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FileIndexRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _taskIdMeta = const VerificationMeta('taskId');
  @override
  late final GeneratedColumn<String> taskId = GeneratedColumn<String>(
    'task_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES tasks (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _relPathMeta = const VerificationMeta(
    'relPath',
  );
  @override
  late final GeneratedColumn<String> relPath = GeneratedColumn<String>(
    'rel_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mtimeMeta = const VerificationMeta('mtime');
  @override
  late final GeneratedColumn<int> mtime = GeneratedColumn<int>(
    'mtime',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sha256Meta = const VerificationMeta('sha256');
  @override
  late final GeneratedColumn<String> sha256 = GeneratedColumn<String>(
    'sha256',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _md5Meta = const VerificationMeta('md5');
  @override
  late final GeneratedColumn<String> md5 = GeneratedColumn<String>(
    'md5',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    taskId,
    relPath,
    size,
    mtime,
    sha256,
    md5,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'file_index';
  @override
  VerificationContext validateIntegrity(
    Insertable<FileIndexRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('task_id')) {
      context.handle(
        _taskIdMeta,
        taskId.isAcceptableOrUnknown(data['task_id']!, _taskIdMeta),
      );
    } else if (isInserting) {
      context.missing(_taskIdMeta);
    }
    if (data.containsKey('rel_path')) {
      context.handle(
        _relPathMeta,
        relPath.isAcceptableOrUnknown(data['rel_path']!, _relPathMeta),
      );
    } else if (isInserting) {
      context.missing(_relPathMeta);
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    } else if (isInserting) {
      context.missing(_sizeMeta);
    }
    if (data.containsKey('mtime')) {
      context.handle(
        _mtimeMeta,
        mtime.isAcceptableOrUnknown(data['mtime']!, _mtimeMeta),
      );
    } else if (isInserting) {
      context.missing(_mtimeMeta);
    }
    if (data.containsKey('sha256')) {
      context.handle(
        _sha256Meta,
        sha256.isAcceptableOrUnknown(data['sha256']!, _sha256Meta),
      );
    }
    if (data.containsKey('md5')) {
      context.handle(
        _md5Meta,
        md5.isAcceptableOrUnknown(data['md5']!, _md5Meta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {taskId, relPath};
  @override
  FileIndexRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FileIndexRow(
      taskId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}task_id'],
      )!,
      relPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rel_path'],
      )!,
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      mtime: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}mtime'],
      )!,
      sha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sha256'],
      ),
      md5: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}md5'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $FileIndexRowsTable createAlias(String alias) {
    return $FileIndexRowsTable(attachedDatabase, alias);
  }
}

class FileIndexRow extends DataClass implements Insertable<FileIndexRow> {
  final String taskId;
  final String relPath;
  final int size;
  final int mtime;
  final String? sha256;
  final String? md5;
  final int updatedAt;
  const FileIndexRow({
    required this.taskId,
    required this.relPath,
    required this.size,
    required this.mtime,
    this.sha256,
    this.md5,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['task_id'] = Variable<String>(taskId);
    map['rel_path'] = Variable<String>(relPath);
    map['size'] = Variable<int>(size);
    map['mtime'] = Variable<int>(mtime);
    if (!nullToAbsent || sha256 != null) {
      map['sha256'] = Variable<String>(sha256);
    }
    if (!nullToAbsent || md5 != null) {
      map['md5'] = Variable<String>(md5);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  FileIndexRowsCompanion toCompanion(bool nullToAbsent) {
    return FileIndexRowsCompanion(
      taskId: Value(taskId),
      relPath: Value(relPath),
      size: Value(size),
      mtime: Value(mtime),
      sha256: sha256 == null && nullToAbsent
          ? const Value.absent()
          : Value(sha256),
      md5: md5 == null && nullToAbsent ? const Value.absent() : Value(md5),
      updatedAt: Value(updatedAt),
    );
  }

  factory FileIndexRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FileIndexRow(
      taskId: serializer.fromJson<String>(json['taskId']),
      relPath: serializer.fromJson<String>(json['relPath']),
      size: serializer.fromJson<int>(json['size']),
      mtime: serializer.fromJson<int>(json['mtime']),
      sha256: serializer.fromJson<String?>(json['sha256']),
      md5: serializer.fromJson<String?>(json['md5']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'taskId': serializer.toJson<String>(taskId),
      'relPath': serializer.toJson<String>(relPath),
      'size': serializer.toJson<int>(size),
      'mtime': serializer.toJson<int>(mtime),
      'sha256': serializer.toJson<String?>(sha256),
      'md5': serializer.toJson<String?>(md5),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  FileIndexRow copyWith({
    String? taskId,
    String? relPath,
    int? size,
    int? mtime,
    Value<String?> sha256 = const Value.absent(),
    Value<String?> md5 = const Value.absent(),
    int? updatedAt,
  }) => FileIndexRow(
    taskId: taskId ?? this.taskId,
    relPath: relPath ?? this.relPath,
    size: size ?? this.size,
    mtime: mtime ?? this.mtime,
    sha256: sha256.present ? sha256.value : this.sha256,
    md5: md5.present ? md5.value : this.md5,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  FileIndexRow copyWithCompanion(FileIndexRowsCompanion data) {
    return FileIndexRow(
      taskId: data.taskId.present ? data.taskId.value : this.taskId,
      relPath: data.relPath.present ? data.relPath.value : this.relPath,
      size: data.size.present ? data.size.value : this.size,
      mtime: data.mtime.present ? data.mtime.value : this.mtime,
      sha256: data.sha256.present ? data.sha256.value : this.sha256,
      md5: data.md5.present ? data.md5.value : this.md5,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FileIndexRow(')
          ..write('taskId: $taskId, ')
          ..write('relPath: $relPath, ')
          ..write('size: $size, ')
          ..write('mtime: $mtime, ')
          ..write('sha256: $sha256, ')
          ..write('md5: $md5, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(taskId, relPath, size, mtime, sha256, md5, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FileIndexRow &&
          other.taskId == this.taskId &&
          other.relPath == this.relPath &&
          other.size == this.size &&
          other.mtime == this.mtime &&
          other.sha256 == this.sha256 &&
          other.md5 == this.md5 &&
          other.updatedAt == this.updatedAt);
}

class FileIndexRowsCompanion extends UpdateCompanion<FileIndexRow> {
  final Value<String> taskId;
  final Value<String> relPath;
  final Value<int> size;
  final Value<int> mtime;
  final Value<String?> sha256;
  final Value<String?> md5;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const FileIndexRowsCompanion({
    this.taskId = const Value.absent(),
    this.relPath = const Value.absent(),
    this.size = const Value.absent(),
    this.mtime = const Value.absent(),
    this.sha256 = const Value.absent(),
    this.md5 = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FileIndexRowsCompanion.insert({
    required String taskId,
    required String relPath,
    required int size,
    required int mtime,
    this.sha256 = const Value.absent(),
    this.md5 = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : taskId = Value(taskId),
       relPath = Value(relPath),
       size = Value(size),
       mtime = Value(mtime),
       updatedAt = Value(updatedAt);
  static Insertable<FileIndexRow> custom({
    Expression<String>? taskId,
    Expression<String>? relPath,
    Expression<int>? size,
    Expression<int>? mtime,
    Expression<String>? sha256,
    Expression<String>? md5,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (taskId != null) 'task_id': taskId,
      if (relPath != null) 'rel_path': relPath,
      if (size != null) 'size': size,
      if (mtime != null) 'mtime': mtime,
      if (sha256 != null) 'sha256': sha256,
      if (md5 != null) 'md5': md5,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FileIndexRowsCompanion copyWith({
    Value<String>? taskId,
    Value<String>? relPath,
    Value<int>? size,
    Value<int>? mtime,
    Value<String?>? sha256,
    Value<String?>? md5,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return FileIndexRowsCompanion(
      taskId: taskId ?? this.taskId,
      relPath: relPath ?? this.relPath,
      size: size ?? this.size,
      mtime: mtime ?? this.mtime,
      sha256: sha256 ?? this.sha256,
      md5: md5 ?? this.md5,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (taskId.present) {
      map['task_id'] = Variable<String>(taskId.value);
    }
    if (relPath.present) {
      map['rel_path'] = Variable<String>(relPath.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (mtime.present) {
      map['mtime'] = Variable<int>(mtime.value);
    }
    if (sha256.present) {
      map['sha256'] = Variable<String>(sha256.value);
    }
    if (md5.present) {
      map['md5'] = Variable<String>(md5.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FileIndexRowsCompanion(')
          ..write('taskId: $taskId, ')
          ..write('relPath: $relPath, ')
          ..write('size: $size, ')
          ..write('mtime: $mtime, ')
          ..write('sha256: $sha256, ')
          ..write('md5: $md5, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SettingRowsTable extends SettingRows
    with TableInfo<$SettingRowsTable, SettingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SettingRowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<SettingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SettingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SettingRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $SettingRowsTable createAlias(String alias) {
    return $SettingRowsTable(attachedDatabase, alias);
  }
}

class SettingRow extends DataClass implements Insertable<SettingRow> {
  final String key;
  final String value;
  const SettingRow({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SettingRowsCompanion toCompanion(bool nullToAbsent) {
    return SettingRowsCompanion(key: Value(key), value: Value(value));
  }

  factory SettingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SettingRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  SettingRow copyWith({String? key, String? value}) =>
      SettingRow(key: key ?? this.key, value: value ?? this.value);
  SettingRow copyWithCompanion(SettingRowsCompanion data) {
    return SettingRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SettingRow(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SettingRow &&
          other.key == this.key &&
          other.value == this.value);
}

class SettingRowsCompanion extends UpdateCompanion<SettingRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SettingRowsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SettingRowsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<SettingRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SettingRowsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return SettingRowsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SettingRowsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $TaskRowsTable taskRows = $TaskRowsTable(this);
  late final $RemoteRowsTable remoteRows = $RemoteRowsTable(this);
  late final $LanDeviceRowsTable lanDeviceRows = $LanDeviceRowsTable(this);
  late final $GlobalExcludeRowsTable globalExcludeRows =
      $GlobalExcludeRowsTable(this);
  late final $RunRowsTable runRows = $RunRowsTable(this);
  late final $RunItemRowsTable runItemRows = $RunItemRowsTable(this);
  late final $FileIndexRowsTable fileIndexRows = $FileIndexRowsTable(this);
  late final $SettingRowsTable settingRows = $SettingRowsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    taskRows,
    remoteRows,
    lanDeviceRows,
    globalExcludeRows,
    runRows,
    runItemRows,
    fileIndexRows,
    settingRows,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'tasks',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('runs', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'runs',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('run_items', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'tasks',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('file_index', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$TaskRowsTableCreateCompanionBuilder = TaskRowsCompanion Function({
  required String id,
  required String name,
  Value<String> description,
  required String direction,
  required String mode,
  required String checksum,
  required String localKind,
  required String localPath,
  Value<String?> localUri,
  Value<String?> compressJson,
  required String remoteKind,
  required String remoteId,
  required String remotePath,
  Value<int> uploadConcurrency,
  Value<int> downloadConcurrency,
  Value<bool> deleteGuard,
  Value<int> maxDelete,
  Value<int> modifyWindowMs,
  Value<double> sortOrder,
  required int createdAt,
  required int updatedAt,
  Value<int> rowid,
});
typedef $$TaskRowsTableUpdateCompanionBuilder = TaskRowsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> description,
  Value<String> direction,
  Value<String> mode,
  Value<String> checksum,
  Value<String> localKind,
  Value<String> localPath,
  Value<String?> localUri,
  Value<String?> compressJson,
  Value<String> remoteKind,
  Value<String> remoteId,
  Value<String> remotePath,
  Value<int> uploadConcurrency,
  Value<int> downloadConcurrency,
  Value<bool> deleteGuard,
  Value<int> maxDelete,
  Value<int> modifyWindowMs,
  Value<double> sortOrder,
  Value<int> createdAt,
  Value<int> updatedAt,
  Value<int> rowid,
});

final class $$TaskRowsTableReferences
    extends BaseReferences<_$AppDatabase, $TaskRowsTable, TaskRow> {
  $$TaskRowsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$RunRowsTable, List<RunRow>> _runRowsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.runRows,
    aliasName: 'tasks__id__runs__task_id',
  );

  $$RunRowsTableProcessedTableManager get runRowsRefs {
    final manager = $$RunRowsTableTableManager(
      $_db,
      $_db.runRows,
    ).filter((f) => f.taskId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_runRowsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }

  static MultiTypedResultKey<$FileIndexRowsTable, List<FileIndexRow>>
  _fileIndexRowsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.fileIndexRows,
    aliasName: 'tasks__id__file_index__task_id',
  );

  $$FileIndexRowsTableProcessedTableManager get fileIndexRowsRefs {
    final manager = $$FileIndexRowsTableTableManager(
      $_db,
      $_db.fileIndexRows,
    ).filter((f) => f.taskId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_fileIndexRowsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$TaskRowsTableFilterComposer
    extends Composer<_$AppDatabase, $TaskRowsTable> {
  $$TaskRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get checksum => $composableBuilder(
    column: $table.checksum,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localKind => $composableBuilder(
    column: $table.localKind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localUri => $composableBuilder(
    column: $table.localUri,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get compressJson => $composableBuilder(
    column: $table.compressJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteKind => $composableBuilder(
    column: $table.remoteKind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remotePath => $composableBuilder(
    column: $table.remotePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get uploadConcurrency => $composableBuilder(
    column: $table.uploadConcurrency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get downloadConcurrency => $composableBuilder(
    column: $table.downloadConcurrency,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get deleteGuard => $composableBuilder(
    column: $table.deleteGuard,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get maxDelete => $composableBuilder(
    column: $table.maxDelete,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get modifyWindowMs => $composableBuilder(
    column: $table.modifyWindowMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> runRowsRefs(
    Expression<bool> Function($$RunRowsTableFilterComposer f) f,
  ) {
    final $$RunRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runRows,
      getReferencedColumn: (t) => t.taskId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunRowsTableFilterComposer(
            $db: $db,
            $table: $db.runRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> fileIndexRowsRefs(
    Expression<bool> Function($$FileIndexRowsTableFilterComposer f) f,
  ) {
    final $$FileIndexRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.fileIndexRows,
      getReferencedColumn: (t) => t.taskId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$FileIndexRowsTableFilterComposer(
            $db: $db,
            $table: $db.fileIndexRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TaskRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $TaskRowsTable> {
  $$TaskRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get direction => $composableBuilder(
    column: $table.direction,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get checksum => $composableBuilder(
    column: $table.checksum,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localKind => $composableBuilder(
    column: $table.localKind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localUri => $composableBuilder(
    column: $table.localUri,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get compressJson => $composableBuilder(
    column: $table.compressJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteKind => $composableBuilder(
    column: $table.remoteKind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remotePath => $composableBuilder(
    column: $table.remotePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get uploadConcurrency => $composableBuilder(
    column: $table.uploadConcurrency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get downloadConcurrency => $composableBuilder(
    column: $table.downloadConcurrency,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get deleteGuard => $composableBuilder(
    column: $table.deleteGuard,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get maxDelete => $composableBuilder(
    column: $table.maxDelete,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get modifyWindowMs => $composableBuilder(
    column: $table.modifyWindowMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TaskRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TaskRowsTable> {
  $$TaskRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  GeneratedColumn<String> get direction =>
      $composableBuilder(column: $table.direction, builder: (column) => column);

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<String> get checksum =>
      $composableBuilder(column: $table.checksum, builder: (column) => column);

  GeneratedColumn<String> get localKind =>
      $composableBuilder(column: $table.localKind, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<String> get localUri =>
      $composableBuilder(column: $table.localUri, builder: (column) => column);

  GeneratedColumn<String> get compressJson => $composableBuilder(
    column: $table.compressJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get remoteKind => $composableBuilder(
    column: $table.remoteKind,
    builder: (column) => column,
  );

  GeneratedColumn<String> get remoteId =>
      $composableBuilder(column: $table.remoteId, builder: (column) => column);

  GeneratedColumn<String> get remotePath => $composableBuilder(
    column: $table.remotePath,
    builder: (column) => column,
  );

  GeneratedColumn<int> get uploadConcurrency => $composableBuilder(
    column: $table.uploadConcurrency,
    builder: (column) => column,
  );

  GeneratedColumn<int> get downloadConcurrency => $composableBuilder(
    column: $table.downloadConcurrency,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get deleteGuard => $composableBuilder(
    column: $table.deleteGuard,
    builder: (column) => column,
  );

  GeneratedColumn<int> get maxDelete =>
      $composableBuilder(column: $table.maxDelete, builder: (column) => column);

  GeneratedColumn<int> get modifyWindowMs => $composableBuilder(
    column: $table.modifyWindowMs,
    builder: (column) => column,
  );

  GeneratedColumn<double> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> runRowsRefs<T extends Object>(
    Expression<T> Function($$RunRowsTableAnnotationComposer a) f,
  ) {
    final $$RunRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runRows,
      getReferencedColumn: (t) => t.taskId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.runRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> fileIndexRowsRefs<T extends Object>(
    Expression<T> Function($$FileIndexRowsTableAnnotationComposer a) f,
  ) {
    final $$FileIndexRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.fileIndexRows,
      getReferencedColumn: (t) => t.taskId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$FileIndexRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.fileIndexRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TaskRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TaskRowsTable,
          TaskRow,
          $$TaskRowsTableFilterComposer,
          $$TaskRowsTableOrderingComposer,
          $$TaskRowsTableAnnotationComposer,
          $$TaskRowsTableCreateCompanionBuilder,
          $$TaskRowsTableUpdateCompanionBuilder,
          (TaskRow, $$TaskRowsTableReferences),
          TaskRow,
          PrefetchHooks Function({bool runRowsRefs, bool fileIndexRowsRefs})
        > {
  $$TaskRowsTableTableManager(_$AppDatabase db, $TaskRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TaskRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TaskRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TaskRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> description = const Value.absent(),
                Value<String> direction = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<String> checksum = const Value.absent(),
                Value<String> localKind = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<String?> localUri = const Value.absent(),
                Value<String?> compressJson = const Value.absent(),
                Value<String> remoteKind = const Value.absent(),
                Value<String> remoteId = const Value.absent(),
                Value<String> remotePath = const Value.absent(),
                Value<int> uploadConcurrency = const Value.absent(),
                Value<int> downloadConcurrency = const Value.absent(),
                Value<bool> deleteGuard = const Value.absent(),
                Value<int> maxDelete = const Value.absent(),
                Value<int> modifyWindowMs = const Value.absent(),
                Value<double> sortOrder = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TaskRowsCompanion(
                id: id,
                name: name,
                description: description,
                direction: direction,
                mode: mode,
                checksum: checksum,
                localKind: localKind,
                localPath: localPath,
                localUri: localUri,
                compressJson: compressJson,
                remoteKind: remoteKind,
                remoteId: remoteId,
                remotePath: remotePath,
                uploadConcurrency: uploadConcurrency,
                downloadConcurrency: downloadConcurrency,
                deleteGuard: deleteGuard,
                maxDelete: maxDelete,
                modifyWindowMs: modifyWindowMs,
                sortOrder: sortOrder,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<String> description = const Value.absent(),
                required String direction,
                required String mode,
                required String checksum,
                required String localKind,
                required String localPath,
                Value<String?> localUri = const Value.absent(),
                Value<String?> compressJson = const Value.absent(),
                required String remoteKind,
                required String remoteId,
                required String remotePath,
                Value<int> uploadConcurrency = const Value.absent(),
                Value<int> downloadConcurrency = const Value.absent(),
                Value<bool> deleteGuard = const Value.absent(),
                Value<int> maxDelete = const Value.absent(),
                Value<int> modifyWindowMs = const Value.absent(),
                Value<double> sortOrder = const Value.absent(),
                required int createdAt,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => TaskRowsCompanion.insert(
                id: id,
                name: name,
                description: description,
                direction: direction,
                mode: mode,
                checksum: checksum,
                localKind: localKind,
                localPath: localPath,
                localUri: localUri,
                compressJson: compressJson,
                remoteKind: remoteKind,
                remoteId: remoteId,
                remotePath: remotePath,
                uploadConcurrency: uploadConcurrency,
                downloadConcurrency: downloadConcurrency,
                deleteGuard: deleteGuard,
                maxDelete: maxDelete,
                modifyWindowMs: modifyWindowMs,
                sortOrder: sortOrder,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TaskRowsTable, TaskRow>(table),
                  $$TaskRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback:
              ({runRowsRefs = false, fileIndexRowsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (runRowsRefs) db.runRows,
                    if (fileIndexRowsRefs) db.fileIndexRows,
                  ],
                  addJoins: null,
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (runRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          TaskRow,
                          $TaskRowsTable,
                          RunRow,
                          $RunRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$TaskRowsTableReferences
                              ._runRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$TaskRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).runRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'task_id',
                          typedResults: items,
                        ),
                      if (fileIndexRowsRefs)
                        await $_getPrefetchedDataByColumns<
                          TaskRow,
                          $TaskRowsTable,
                          FileIndexRow,
                          $FileIndexRowsTable
                        >(
                          currentTable: table,
                          referencedTable: $$TaskRowsTableReferences
                              ._fileIndexRowsRefsTable(db),
                          managerFromTypedResult: (p0) =>
                              $$TaskRowsTableReferences(
                                db,
                                table,
                                p0,
                              ).fileIndexRowsRefs,
                          currentColumn: 'id',
                          referencedColumn: 'task_id',
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$TaskRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TaskRowsTable,
      TaskRow,
      $$TaskRowsTableFilterComposer,
      $$TaskRowsTableOrderingComposer,
      $$TaskRowsTableAnnotationComposer,
      $$TaskRowsTableCreateCompanionBuilder,
      $$TaskRowsTableUpdateCompanionBuilder,
      (TaskRow, $$TaskRowsTableReferences),
      TaskRow,
      PrefetchHooks Function({bool runRowsRefs, bool fileIndexRowsRefs})
    >;
typedef $$RemoteRowsTableCreateCompanionBuilder = RemoteRowsCompanion Function({
  required String id,
  required String name,
  required String kind,
  required String configJson,
  required int createdAt,
  required int updatedAt,
  Value<int> rowid,
});
typedef $$RemoteRowsTableUpdateCompanionBuilder = RemoteRowsCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<String> kind,
  Value<String> configJson,
  Value<int> createdAt,
  Value<int> updatedAt,
  Value<int> rowid,
});

class $$RemoteRowsTableFilterComposer
    extends Composer<_$AppDatabase, $RemoteRowsTable> {
  $$RemoteRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get configJson => $composableBuilder(
    column: $table.configJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RemoteRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $RemoteRowsTable> {
  $$RemoteRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get configJson => $composableBuilder(
    column: $table.configJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RemoteRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RemoteRowsTable> {
  $$RemoteRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get configJson => $composableBuilder(
    column: $table.configJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$RemoteRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RemoteRowsTable,
          RemoteRow,
          $$RemoteRowsTableFilterComposer,
          $$RemoteRowsTableOrderingComposer,
          $$RemoteRowsTableAnnotationComposer,
          $$RemoteRowsTableCreateCompanionBuilder,
          $$RemoteRowsTableUpdateCompanionBuilder,
          (
            RemoteRow,
            BaseReferences<_$AppDatabase, $RemoteRowsTable, RemoteRow>,
          ),
          RemoteRow,
          PrefetchHooks Function()
        > {
  $$RemoteRowsTableTableManager(_$AppDatabase db, $RemoteRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RemoteRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RemoteRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RemoteRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> configJson = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RemoteRowsCompanion(
                id: id,
                name: name,
                kind: kind,
                configJson: configJson,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String kind,
                required String configJson,
                required int createdAt,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => RemoteRowsCompanion.insert(
                id: id,
                name: name,
                kind: kind,
                configJson: configJson,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RemoteRowsTable, RemoteRow>(table),
                  BaseReferences<_$AppDatabase, $RemoteRowsTable, RemoteRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RemoteRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RemoteRowsTable,
      RemoteRow,
      $$RemoteRowsTableFilterComposer,
      $$RemoteRowsTableOrderingComposer,
      $$RemoteRowsTableAnnotationComposer,
      $$RemoteRowsTableCreateCompanionBuilder,
      $$RemoteRowsTableUpdateCompanionBuilder,
      (RemoteRow, BaseReferences<_$AppDatabase, $RemoteRowsTable, RemoteRow>),
      RemoteRow,
      PrefetchHooks Function()
    >;
typedef $$LanDeviceRowsTableCreateCompanionBuilder =
    LanDeviceRowsCompanion Function({
      required String fingerprint,
      required String alias,
      Value<String?> host,
      Value<int?> port,
      Value<bool> trusted,
      Value<int?> lastSeen,
      Value<int> rowid,
    });
typedef $$LanDeviceRowsTableUpdateCompanionBuilder =
    LanDeviceRowsCompanion Function({
      Value<String> fingerprint,
      Value<String> alias,
      Value<String?> host,
      Value<int?> port,
      Value<bool> trusted,
      Value<int?> lastSeen,
      Value<int> rowid,
    });

class $$LanDeviceRowsTableFilterComposer
    extends Composer<_$AppDatabase, $LanDeviceRowsTable> {
  $$LanDeviceRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get alias => $composableBuilder(
    column: $table.alias,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get port => $composableBuilder(
    column: $table.port,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get trusted => $composableBuilder(
    column: $table.trusted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LanDeviceRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $LanDeviceRowsTable> {
  $$LanDeviceRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get alias => $composableBuilder(
    column: $table.alias,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get host => $composableBuilder(
    column: $table.host,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get port => $composableBuilder(
    column: $table.port,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get trusted => $composableBuilder(
    column: $table.trusted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get lastSeen => $composableBuilder(
    column: $table.lastSeen,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LanDeviceRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $LanDeviceRowsTable> {
  $$LanDeviceRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get fingerprint => $composableBuilder(
    column: $table.fingerprint,
    builder: (column) => column,
  );

  GeneratedColumn<String> get alias =>
      $composableBuilder(column: $table.alias, builder: (column) => column);

  GeneratedColumn<String> get host =>
      $composableBuilder(column: $table.host, builder: (column) => column);

  GeneratedColumn<int> get port =>
      $composableBuilder(column: $table.port, builder: (column) => column);

  GeneratedColumn<bool> get trusted =>
      $composableBuilder(column: $table.trusted, builder: (column) => column);

  GeneratedColumn<int> get lastSeen =>
      $composableBuilder(column: $table.lastSeen, builder: (column) => column);
}

class $$LanDeviceRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LanDeviceRowsTable,
          LanDeviceRow,
          $$LanDeviceRowsTableFilterComposer,
          $$LanDeviceRowsTableOrderingComposer,
          $$LanDeviceRowsTableAnnotationComposer,
          $$LanDeviceRowsTableCreateCompanionBuilder,
          $$LanDeviceRowsTableUpdateCompanionBuilder,
          (
            LanDeviceRow,
            BaseReferences<_$AppDatabase, $LanDeviceRowsTable, LanDeviceRow>,
          ),
          LanDeviceRow,
          PrefetchHooks Function()
        > {
  $$LanDeviceRowsTableTableManager(_$AppDatabase db, $LanDeviceRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LanDeviceRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LanDeviceRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LanDeviceRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> fingerprint = const Value.absent(),
                Value<String> alias = const Value.absent(),
                Value<String?> host = const Value.absent(),
                Value<int?> port = const Value.absent(),
                Value<bool> trusted = const Value.absent(),
                Value<int?> lastSeen = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LanDeviceRowsCompanion(
                fingerprint: fingerprint,
                alias: alias,
                host: host,
                port: port,
                trusted: trusted,
                lastSeen: lastSeen,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String fingerprint,
                required String alias,
                Value<String?> host = const Value.absent(),
                Value<int?> port = const Value.absent(),
                Value<bool> trusted = const Value.absent(),
                Value<int?> lastSeen = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LanDeviceRowsCompanion.insert(
                fingerprint: fingerprint,
                alias: alias,
                host: host,
                port: port,
                trusted: trusted,
                lastSeen: lastSeen,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LanDeviceRowsTable, LanDeviceRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $LanDeviceRowsTable,
                    LanDeviceRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LanDeviceRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LanDeviceRowsTable,
      LanDeviceRow,
      $$LanDeviceRowsTableFilterComposer,
      $$LanDeviceRowsTableOrderingComposer,
      $$LanDeviceRowsTableAnnotationComposer,
      $$LanDeviceRowsTableCreateCompanionBuilder,
      $$LanDeviceRowsTableUpdateCompanionBuilder,
      (
        LanDeviceRow,
        BaseReferences<_$AppDatabase, $LanDeviceRowsTable, LanDeviceRow>,
      ),
      LanDeviceRow,
      PrefetchHooks Function()
    >;
typedef $$GlobalExcludeRowsTableCreateCompanionBuilder =
    GlobalExcludeRowsCompanion Function({
      required String id,
      required String kind,
      required String pattern,
      Value<bool> isRegex,
      required int createdAt,
      Value<int> rowid,
    });
typedef $$GlobalExcludeRowsTableUpdateCompanionBuilder =
    GlobalExcludeRowsCompanion Function({
      Value<String> id,
      Value<String> kind,
      Value<String> pattern,
      Value<bool> isRegex,
      Value<int> createdAt,
      Value<int> rowid,
    });

class $$GlobalExcludeRowsTableFilterComposer
    extends Composer<_$AppDatabase, $GlobalExcludeRowsTable> {
  $$GlobalExcludeRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pattern => $composableBuilder(
    column: $table.pattern,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isRegex => $composableBuilder(
    column: $table.isRegex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$GlobalExcludeRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $GlobalExcludeRowsTable> {
  $$GlobalExcludeRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pattern => $composableBuilder(
    column: $table.pattern,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isRegex => $composableBuilder(
    column: $table.isRegex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$GlobalExcludeRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $GlobalExcludeRowsTable> {
  $$GlobalExcludeRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get pattern =>
      $composableBuilder(column: $table.pattern, builder: (column) => column);

  GeneratedColumn<bool> get isRegex =>
      $composableBuilder(column: $table.isRegex, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$GlobalExcludeRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $GlobalExcludeRowsTable,
          GlobalExcludeRow,
          $$GlobalExcludeRowsTableFilterComposer,
          $$GlobalExcludeRowsTableOrderingComposer,
          $$GlobalExcludeRowsTableAnnotationComposer,
          $$GlobalExcludeRowsTableCreateCompanionBuilder,
          $$GlobalExcludeRowsTableUpdateCompanionBuilder,
          (
            GlobalExcludeRow,
            BaseReferences<
              _$AppDatabase,
              $GlobalExcludeRowsTable,
              GlobalExcludeRow
            >,
          ),
          GlobalExcludeRow,
          PrefetchHooks Function()
        > {
  $$GlobalExcludeRowsTableTableManager(
    _$AppDatabase db,
    $GlobalExcludeRowsTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$GlobalExcludeRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$GlobalExcludeRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$GlobalExcludeRowsTableAnnotationComposer(
                $db: db,
                $table: table,
              ),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> pattern = const Value.absent(),
                Value<bool> isRegex = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GlobalExcludeRowsCompanion(
                id: id,
                kind: kind,
                pattern: pattern,
                isRegex: isRegex,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String kind,
                required String pattern,
                Value<bool> isRegex = const Value.absent(),
                required int createdAt,
                Value<int> rowid = const Value.absent(),
              }) => GlobalExcludeRowsCompanion.insert(
                id: id,
                kind: kind,
                pattern: pattern,
                isRegex: isRegex,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$GlobalExcludeRowsTable, GlobalExcludeRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $GlobalExcludeRowsTable,
                    GlobalExcludeRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$GlobalExcludeRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $GlobalExcludeRowsTable,
      GlobalExcludeRow,
      $$GlobalExcludeRowsTableFilterComposer,
      $$GlobalExcludeRowsTableOrderingComposer,
      $$GlobalExcludeRowsTableAnnotationComposer,
      $$GlobalExcludeRowsTableCreateCompanionBuilder,
      $$GlobalExcludeRowsTableUpdateCompanionBuilder,
      (
        GlobalExcludeRow,
        BaseReferences<
          _$AppDatabase,
          $GlobalExcludeRowsTable,
          GlobalExcludeRow
        >,
      ),
      GlobalExcludeRow,
      PrefetchHooks Function()
    >;
typedef $$RunRowsTableCreateCompanionBuilder = RunRowsCompanion Function({
  required String id,
  required String taskId,
  required String status,
  required String phase,
  required int startedAt,
  Value<int?> finishedAt,
  Value<int> plannedFiles,
  Value<int> plannedBytes,
  Value<int> doneFiles,
  Value<int> doneBytes,
  Value<int> deletedFiles,
  Value<int> skippedFiles,
  Value<String?> errorCode,
  Value<String?> errorMessage,
  Value<String?> checkpointJson,
  Value<int> rowid,
});
typedef $$RunRowsTableUpdateCompanionBuilder = RunRowsCompanion Function({
  Value<String> id,
  Value<String> taskId,
  Value<String> status,
  Value<String> phase,
  Value<int> startedAt,
  Value<int?> finishedAt,
  Value<int> plannedFiles,
  Value<int> plannedBytes,
  Value<int> doneFiles,
  Value<int> doneBytes,
  Value<int> deletedFiles,
  Value<int> skippedFiles,
  Value<String?> errorCode,
  Value<String?> errorMessage,
  Value<String?> checkpointJson,
  Value<int> rowid,
});

final class $$RunRowsTableReferences
    extends BaseReferences<_$AppDatabase, $RunRowsTable, RunRow> {
  $$RunRowsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $TaskRowsTable _taskIdTable(_$AppDatabase db) =>
      db.taskRows.createAlias('runs__task_id__tasks__id');

  $$TaskRowsTableProcessedTableManager get taskId {
    final $_column = $_itemColumn<String>('task_id')!;

    final manager = $$TaskRowsTableTableManager(
      $_db,
      $_db.taskRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_taskIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static MultiTypedResultKey<$RunItemRowsTable, List<RunItemRow>>
  _runItemRowsRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.runItemRows,
    aliasName: 'runs__id__run_items__run_id',
  );

  $$RunItemRowsTableProcessedTableManager get runItemRowsRefs {
    final manager = $$RunItemRowsTableTableManager(
      $_db,
      $_db.runItemRows,
    ).filter((f) => f.runId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_runItemRowsRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$RunRowsTableFilterComposer
    extends Composer<_$AppDatabase, $RunRowsTable> {
  $$RunRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get phase => $composableBuilder(
    column: $table.phase,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get plannedFiles => $composableBuilder(
    column: $table.plannedFiles,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get plannedBytes => $composableBuilder(
    column: $table.plannedBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get doneFiles => $composableBuilder(
    column: $table.doneFiles,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get doneBytes => $composableBuilder(
    column: $table.doneBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get deletedFiles => $composableBuilder(
    column: $table.deletedFiles,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get skippedFiles => $composableBuilder(
    column: $table.skippedFiles,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get checkpointJson => $composableBuilder(
    column: $table.checkpointJson,
    builder: (column) => ColumnFilters(column),
  );

  $$TaskRowsTableFilterComposer get taskId {
    final $$TaskRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableFilterComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> runItemRowsRefs(
    Expression<bool> Function($$RunItemRowsTableFilterComposer f) f,
  ) {
    final $$RunItemRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runItemRows,
      getReferencedColumn: (t) => t.runId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunItemRowsTableFilterComposer(
            $db: $db,
            $table: $db.runItemRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$RunRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $RunRowsTable> {
  $$RunRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get phase => $composableBuilder(
    column: $table.phase,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startedAt => $composableBuilder(
    column: $table.startedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get plannedFiles => $composableBuilder(
    column: $table.plannedFiles,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get plannedBytes => $composableBuilder(
    column: $table.plannedBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get doneFiles => $composableBuilder(
    column: $table.doneFiles,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get doneBytes => $composableBuilder(
    column: $table.doneBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get deletedFiles => $composableBuilder(
    column: $table.deletedFiles,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get skippedFiles => $composableBuilder(
    column: $table.skippedFiles,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get checkpointJson => $composableBuilder(
    column: $table.checkpointJson,
    builder: (column) => ColumnOrderings(column),
  );

  $$TaskRowsTableOrderingComposer get taskId {
    final $$TaskRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableOrderingComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RunRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RunRowsTable> {
  $$RunRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get phase =>
      $composableBuilder(column: $table.phase, builder: (column) => column);

  GeneratedColumn<int> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<int> get finishedAt => $composableBuilder(
    column: $table.finishedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get plannedFiles => $composableBuilder(
    column: $table.plannedFiles,
    builder: (column) => column,
  );

  GeneratedColumn<int> get plannedBytes => $composableBuilder(
    column: $table.plannedBytes,
    builder: (column) => column,
  );

  GeneratedColumn<int> get doneFiles =>
      $composableBuilder(column: $table.doneFiles, builder: (column) => column);

  GeneratedColumn<int> get doneBytes =>
      $composableBuilder(column: $table.doneBytes, builder: (column) => column);

  GeneratedColumn<int> get deletedFiles => $composableBuilder(
    column: $table.deletedFiles,
    builder: (column) => column,
  );

  GeneratedColumn<int> get skippedFiles => $composableBuilder(
    column: $table.skippedFiles,
    builder: (column) => column,
  );

  GeneratedColumn<String> get errorCode =>
      $composableBuilder(column: $table.errorCode, builder: (column) => column);

  GeneratedColumn<String> get errorMessage => $composableBuilder(
    column: $table.errorMessage,
    builder: (column) => column,
  );

  GeneratedColumn<String> get checkpointJson => $composableBuilder(
    column: $table.checkpointJson,
    builder: (column) => column,
  );

  $$TaskRowsTableAnnotationComposer get taskId {
    final $$TaskRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> runItemRowsRefs<T extends Object>(
    Expression<T> Function($$RunItemRowsTableAnnotationComposer a) f,
  ) {
    final $$RunItemRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.runItemRows,
      getReferencedColumn: (t) => t.runId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunItemRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.runItemRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$RunRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RunRowsTable,
          RunRow,
          $$RunRowsTableFilterComposer,
          $$RunRowsTableOrderingComposer,
          $$RunRowsTableAnnotationComposer,
          $$RunRowsTableCreateCompanionBuilder,
          $$RunRowsTableUpdateCompanionBuilder,
          (RunRow, $$RunRowsTableReferences),
          RunRow,
          PrefetchHooks Function({bool taskId, bool runItemRowsRefs})
        > {
  $$RunRowsTableTableManager(_$AppDatabase db, $RunRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RunRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RunRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RunRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> taskId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String> phase = const Value.absent(),
                Value<int> startedAt = const Value.absent(),
                Value<int?> finishedAt = const Value.absent(),
                Value<int> plannedFiles = const Value.absent(),
                Value<int> plannedBytes = const Value.absent(),
                Value<int> doneFiles = const Value.absent(),
                Value<int> doneBytes = const Value.absent(),
                Value<int> deletedFiles = const Value.absent(),
                Value<int> skippedFiles = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<String?> checkpointJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RunRowsCompanion(
                id: id,
                taskId: taskId,
                status: status,
                phase: phase,
                startedAt: startedAt,
                finishedAt: finishedAt,
                plannedFiles: plannedFiles,
                plannedBytes: plannedBytes,
                doneFiles: doneFiles,
                doneBytes: doneBytes,
                deletedFiles: deletedFiles,
                skippedFiles: skippedFiles,
                errorCode: errorCode,
                errorMessage: errorMessage,
                checkpointJson: checkpointJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String taskId,
                required String status,
                required String phase,
                required int startedAt,
                Value<int?> finishedAt = const Value.absent(),
                Value<int> plannedFiles = const Value.absent(),
                Value<int> plannedBytes = const Value.absent(),
                Value<int> doneFiles = const Value.absent(),
                Value<int> doneBytes = const Value.absent(),
                Value<int> deletedFiles = const Value.absent(),
                Value<int> skippedFiles = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<String?> checkpointJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RunRowsCompanion.insert(
                id: id,
                taskId: taskId,
                status: status,
                phase: phase,
                startedAt: startedAt,
                finishedAt: finishedAt,
                plannedFiles: plannedFiles,
                plannedBytes: plannedBytes,
                doneFiles: doneFiles,
                doneBytes: doneBytes,
                deletedFiles: deletedFiles,
                skippedFiles: skippedFiles,
                errorCode: errorCode,
                errorMessage: errorMessage,
                checkpointJson: checkpointJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RunRowsTable, RunRow>(table),
                  $$RunRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({taskId = false, runItemRowsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (runItemRowsRefs) db.runItemRows],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (taskId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.taskId,
                        referencedTable: $$RunRowsTableReferences._taskIdTable(
                          db,
                        ),
                        referencedColumn: $$RunRowsTableReferences
                            ._taskIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (runItemRowsRefs)
                    await $_getPrefetchedDataByColumns<
                      RunRow,
                      $RunRowsTable,
                      RunItemRow,
                      $RunItemRowsTable
                    >(
                      currentTable: table,
                      referencedTable: $$RunRowsTableReferences
                          ._runItemRowsRefsTable(db),
                      managerFromTypedResult: (p0) => $$RunRowsTableReferences(
                        db,
                        table,
                        p0,
                      ).runItemRowsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'run_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$RunRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RunRowsTable,
      RunRow,
      $$RunRowsTableFilterComposer,
      $$RunRowsTableOrderingComposer,
      $$RunRowsTableAnnotationComposer,
      $$RunRowsTableCreateCompanionBuilder,
      $$RunRowsTableUpdateCompanionBuilder,
      (RunRow, $$RunRowsTableReferences),
      RunRow,
      PrefetchHooks Function({bool taskId, bool runItemRowsRefs})
    >;
typedef $$RunItemRowsTableCreateCompanionBuilder =
    RunItemRowsCompanion Function({
      required String runId,
      required String relPath,
      required String action,
      required String status,
      Value<int> bytes,
      Value<int?> mtime,
      Value<int> durationMs,
      Value<String?> errorCode,
      Value<int> rowid,
    });
typedef $$RunItemRowsTableUpdateCompanionBuilder =
    RunItemRowsCompanion Function({
      Value<String> runId,
      Value<String> relPath,
      Value<String> action,
      Value<String> status,
      Value<int> bytes,
      Value<int?> mtime,
      Value<int> durationMs,
      Value<String?> errorCode,
      Value<int> rowid,
    });

final class $$RunItemRowsTableReferences
    extends BaseReferences<_$AppDatabase, $RunItemRowsTable, RunItemRow> {
  $$RunItemRowsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $RunRowsTable _runIdTable(_$AppDatabase db) =>
      db.runRows.createAlias('run_items__run_id__runs__id');

  $$RunRowsTableProcessedTableManager get runId {
    final $_column = $_itemColumn<String>('run_id')!;

    final manager = $$RunRowsTableTableManager(
      $_db,
      $_db.runRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_runIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$RunItemRowsTableFilterComposer
    extends Composer<_$AppDatabase, $RunItemRowsTable> {
  $$RunItemRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get relPath => $composableBuilder(
    column: $table.relPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get mtime => $composableBuilder(
    column: $table.mtime,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnFilters(column),
  );

  $$RunRowsTableFilterComposer get runId {
    final $$RunRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.runId,
      referencedTable: $db.runRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunRowsTableFilterComposer(
            $db: $db,
            $table: $db.runRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RunItemRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $RunItemRowsTable> {
  $$RunItemRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get relPath => $composableBuilder(
    column: $table.relPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bytes => $composableBuilder(
    column: $table.bytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get mtime => $composableBuilder(
    column: $table.mtime,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get errorCode => $composableBuilder(
    column: $table.errorCode,
    builder: (column) => ColumnOrderings(column),
  );

  $$RunRowsTableOrderingComposer get runId {
    final $$RunRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.runId,
      referencedTable: $db.runRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunRowsTableOrderingComposer(
            $db: $db,
            $table: $db.runRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RunItemRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RunItemRowsTable> {
  $$RunItemRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get relPath =>
      $composableBuilder(column: $table.relPath, builder: (column) => column);

  GeneratedColumn<String> get action =>
      $composableBuilder(column: $table.action, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get bytes =>
      $composableBuilder(column: $table.bytes, builder: (column) => column);

  GeneratedColumn<int> get mtime =>
      $composableBuilder(column: $table.mtime, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get errorCode =>
      $composableBuilder(column: $table.errorCode, builder: (column) => column);

  $$RunRowsTableAnnotationComposer get runId {
    final $$RunRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.runId,
      referencedTable: $db.runRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$RunRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.runRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$RunItemRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RunItemRowsTable,
          RunItemRow,
          $$RunItemRowsTableFilterComposer,
          $$RunItemRowsTableOrderingComposer,
          $$RunItemRowsTableAnnotationComposer,
          $$RunItemRowsTableCreateCompanionBuilder,
          $$RunItemRowsTableUpdateCompanionBuilder,
          (RunItemRow, $$RunItemRowsTableReferences),
          RunItemRow,
          PrefetchHooks Function({bool runId})
        > {
  $$RunItemRowsTableTableManager(_$AppDatabase db, $RunItemRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RunItemRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RunItemRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RunItemRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> runId = const Value.absent(),
                Value<String> relPath = const Value.absent(),
                Value<String> action = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> bytes = const Value.absent(),
                Value<int?> mtime = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RunItemRowsCompanion(
                runId: runId,
                relPath: relPath,
                action: action,
                status: status,
                bytes: bytes,
                mtime: mtime,
                durationMs: durationMs,
                errorCode: errorCode,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String runId,
                required String relPath,
                required String action,
                required String status,
                Value<int> bytes = const Value.absent(),
                Value<int?> mtime = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String?> errorCode = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RunItemRowsCompanion.insert(
                runId: runId,
                relPath: relPath,
                action: action,
                status: status,
                bytes: bytes,
                mtime: mtime,
                durationMs: durationMs,
                errorCode: errorCode,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$RunItemRowsTable, RunItemRow>(table),
                  $$RunItemRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({runId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (runId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.runId,
                        referencedTable: $$RunItemRowsTableReferences
                            ._runIdTable(db),
                        referencedColumn: $$RunItemRowsTableReferences
                            ._runIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$RunItemRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RunItemRowsTable,
      RunItemRow,
      $$RunItemRowsTableFilterComposer,
      $$RunItemRowsTableOrderingComposer,
      $$RunItemRowsTableAnnotationComposer,
      $$RunItemRowsTableCreateCompanionBuilder,
      $$RunItemRowsTableUpdateCompanionBuilder,
      (RunItemRow, $$RunItemRowsTableReferences),
      RunItemRow,
      PrefetchHooks Function({bool runId})
    >;
typedef $$FileIndexRowsTableCreateCompanionBuilder =
    FileIndexRowsCompanion Function({
      required String taskId,
      required String relPath,
      required int size,
      required int mtime,
      Value<String?> sha256,
      Value<String?> md5,
      required int updatedAt,
      Value<int> rowid,
    });
typedef $$FileIndexRowsTableUpdateCompanionBuilder =
    FileIndexRowsCompanion Function({
      Value<String> taskId,
      Value<String> relPath,
      Value<int> size,
      Value<int> mtime,
      Value<String?> sha256,
      Value<String?> md5,
      Value<int> updatedAt,
      Value<int> rowid,
    });

final class $$FileIndexRowsTableReferences
    extends BaseReferences<_$AppDatabase, $FileIndexRowsTable, FileIndexRow> {
  $$FileIndexRowsTableReferences(
    super.$_db,
    super.$_table,
    super.$_typedResult,
  );

  static $TaskRowsTable _taskIdTable(_$AppDatabase db) =>
      db.taskRows.createAlias('file_index__task_id__tasks__id');

  $$TaskRowsTableProcessedTableManager get taskId {
    final $_column = $_itemColumn<String>('task_id')!;

    final manager = $$TaskRowsTableTableManager(
      $_db,
      $_db.taskRows,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_taskIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$FileIndexRowsTableFilterComposer
    extends Composer<_$AppDatabase, $FileIndexRowsTable> {
  $$FileIndexRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get relPath => $composableBuilder(
    column: $table.relPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get mtime => $composableBuilder(
    column: $table.mtime,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get md5 => $composableBuilder(
    column: $table.md5,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  $$TaskRowsTableFilterComposer get taskId {
    final $$TaskRowsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableFilterComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FileIndexRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $FileIndexRowsTable> {
  $$FileIndexRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get relPath => $composableBuilder(
    column: $table.relPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get mtime => $composableBuilder(
    column: $table.mtime,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sha256 => $composableBuilder(
    column: $table.sha256,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get md5 => $composableBuilder(
    column: $table.md5,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  $$TaskRowsTableOrderingComposer get taskId {
    final $$TaskRowsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableOrderingComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FileIndexRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $FileIndexRowsTable> {
  $$FileIndexRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get relPath =>
      $composableBuilder(column: $table.relPath, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<int> get mtime =>
      $composableBuilder(column: $table.mtime, builder: (column) => column);

  GeneratedColumn<String> get sha256 =>
      $composableBuilder(column: $table.sha256, builder: (column) => column);

  GeneratedColumn<String> get md5 =>
      $composableBuilder(column: $table.md5, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$TaskRowsTableAnnotationComposer get taskId {
    final $$TaskRowsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.taskId,
      referencedTable: $db.taskRows,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TaskRowsTableAnnotationComposer(
            $db: $db,
            $table: $db.taskRows,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FileIndexRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $FileIndexRowsTable,
          FileIndexRow,
          $$FileIndexRowsTableFilterComposer,
          $$FileIndexRowsTableOrderingComposer,
          $$FileIndexRowsTableAnnotationComposer,
          $$FileIndexRowsTableCreateCompanionBuilder,
          $$FileIndexRowsTableUpdateCompanionBuilder,
          (FileIndexRow, $$FileIndexRowsTableReferences),
          FileIndexRow,
          PrefetchHooks Function({bool taskId})
        > {
  $$FileIndexRowsTableTableManager(_$AppDatabase db, $FileIndexRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$FileIndexRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$FileIndexRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$FileIndexRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> taskId = const Value.absent(),
                Value<String> relPath = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<int> mtime = const Value.absent(),
                Value<String?> sha256 = const Value.absent(),
                Value<String?> md5 = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FileIndexRowsCompanion(
                taskId: taskId,
                relPath: relPath,
                size: size,
                mtime: mtime,
                sha256: sha256,
                md5: md5,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String taskId,
                required String relPath,
                required int size,
                required int mtime,
                Value<String?> sha256 = const Value.absent(),
                Value<String?> md5 = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => FileIndexRowsCompanion.insert(
                taskId: taskId,
                relPath: relPath,
                size: size,
                mtime: mtime,
                sha256: sha256,
                md5: md5,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$FileIndexRowsTable, FileIndexRow>(table),
                  $$FileIndexRowsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({taskId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (taskId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.taskId,
                        referencedTable: $$FileIndexRowsTableReferences
                            ._taskIdTable(db),
                        referencedColumn: $$FileIndexRowsTableReferences
                            ._taskIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$FileIndexRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $FileIndexRowsTable,
      FileIndexRow,
      $$FileIndexRowsTableFilterComposer,
      $$FileIndexRowsTableOrderingComposer,
      $$FileIndexRowsTableAnnotationComposer,
      $$FileIndexRowsTableCreateCompanionBuilder,
      $$FileIndexRowsTableUpdateCompanionBuilder,
      (FileIndexRow, $$FileIndexRowsTableReferences),
      FileIndexRow,
      PrefetchHooks Function({bool taskId})
    >;
typedef $$SettingRowsTableCreateCompanionBuilder =
    SettingRowsCompanion Function({
      required String key,
      required String value,
      Value<int> rowid,
    });
typedef $$SettingRowsTableUpdateCompanionBuilder =
    SettingRowsCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$SettingRowsTableFilterComposer
    extends Composer<_$AppDatabase, $SettingRowsTable> {
  $$SettingRowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$SettingRowsTableOrderingComposer
    extends Composer<_$AppDatabase, $SettingRowsTable> {
  $$SettingRowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$SettingRowsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SettingRowsTable> {
  $$SettingRowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$SettingRowsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SettingRowsTable,
          SettingRow,
          $$SettingRowsTableFilterComposer,
          $$SettingRowsTableOrderingComposer,
          $$SettingRowsTableAnnotationComposer,
          $$SettingRowsTableCreateCompanionBuilder,
          $$SettingRowsTableUpdateCompanionBuilder,
          (
            SettingRow,
            BaseReferences<_$AppDatabase, $SettingRowsTable, SettingRow>,
          ),
          SettingRow,
          PrefetchHooks Function()
        > {
  $$SettingRowsTableTableManager(_$AppDatabase db, $SettingRowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SettingRowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SettingRowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SettingRowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => SettingRowsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => SettingRowsCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$SettingRowsTable, SettingRow>(table),
                  BaseReferences<_$AppDatabase, $SettingRowsTable, SettingRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SettingRowsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SettingRowsTable,
      SettingRow,
      $$SettingRowsTableFilterComposer,
      $$SettingRowsTableOrderingComposer,
      $$SettingRowsTableAnnotationComposer,
      $$SettingRowsTableCreateCompanionBuilder,
      $$SettingRowsTableUpdateCompanionBuilder,
      (
        SettingRow,
        BaseReferences<_$AppDatabase, $SettingRowsTable, SettingRow>,
      ),
      SettingRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$TaskRowsTableTableManager get taskRows =>
      $$TaskRowsTableTableManager(_db, _db.taskRows);
  $$RemoteRowsTableTableManager get remoteRows =>
      $$RemoteRowsTableTableManager(_db, _db.remoteRows);
  $$LanDeviceRowsTableTableManager get lanDeviceRows =>
      $$LanDeviceRowsTableTableManager(_db, _db.lanDeviceRows);
  $$GlobalExcludeRowsTableTableManager get globalExcludeRows =>
      $$GlobalExcludeRowsTableTableManager(_db, _db.globalExcludeRows);
  $$RunRowsTableTableManager get runRows =>
      $$RunRowsTableTableManager(_db, _db.runRows);
  $$RunItemRowsTableTableManager get runItemRows =>
      $$RunItemRowsTableTableManager(_db, _db.runItemRows);
  $$FileIndexRowsTableTableManager get fileIndexRows =>
      $$FileIndexRowsTableTableManager(_db, _db.fileIndexRows);
  $$SettingRowsTableTableManager get settingRows =>
      $$SettingRowsTableTableManager(_db, _db.settingRows);
}
