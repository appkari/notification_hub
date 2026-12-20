// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $MessagesTable extends Messages
    with TableInfo<$MessagesTable, StoredMessage> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _rowIdMeta = const VerificationMeta('rowId');
  @override
  late final GeneratedColumn<int> rowId = GeneratedColumn<int>(
    'row_id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _packageNameMeta = const VerificationMeta(
    'packageName',
  );
  @override
  late final GeneratedColumn<String> packageName = GeneratedColumn<String>(
    'package_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _appNameMeta = const VerificationMeta(
    'appName',
  );
  @override
  late final GeneratedColumn<String> appName = GeneratedColumn<String>(
    'app_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timestampMeta = const VerificationMeta(
    'timestamp',
  );
  @override
  late final GeneratedColumn<DateTime> timestamp = GeneratedColumn<DateTime>(
    'timestamp',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isRemovedMeta = const VerificationMeta(
    'isRemoved',
  );
  @override
  late final GeneratedColumn<bool> isRemoved = GeneratedColumn<bool>(
    'is_removed',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_removed" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _hasContentIntentMeta = const VerificationMeta(
    'hasContentIntent',
  );
  @override
  late final GeneratedColumn<bool> hasContentIntent = GeneratedColumn<bool>(
    'has_content_intent',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("has_content_intent" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _channelIdMeta = const VerificationMeta(
    'channelId',
  );
  @override
  late final GeneratedColumn<String> channelId = GeneratedColumn<String>(
    'channel_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _channelNameMeta = const VerificationMeta(
    'channelName',
  );
  @override
  late final GeneratedColumn<String> channelName = GeneratedColumn<String>(
    'channel_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _savedMeta = const VerificationMeta('saved');
  @override
  late final GeneratedColumn<bool> saved = GeneratedColumn<bool>(
    'saved',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("saved" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    check: () => state.isIn(const ['active', 'archived']),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('active'),
  );
  static const VerificationMeta _archivedAtMeta = const VerificationMeta(
    'archivedAt',
  );
  @override
  late final GeneratedColumn<DateTime> archivedAt = GeneratedColumn<DateTime>(
    'archived_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _snoozedUntilMeta = const VerificationMeta(
    'snoozedUntil',
  );
  @override
  late final GeneratedColumn<int> snoozedUntil = GeneratedColumn<int>(
    'snoozed_until',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _heldUntilMeta = const VerificationMeta(
    'heldUntil',
  );
  @override
  late final GeneratedColumn<int> heldUntil = GeneratedColumn<int>(
    'held_until',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    rowId,
    id,
    packageName,
    appName,
    title,
    body,
    timestamp,
    isRemoved,
    key,
    hasContentIntent,
    channelId,
    channelName,
    saved,
    state,
    archivedAt,
    snoozedUntil,
    heldUntil,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'messages';
  @override
  VerificationContext validateIntegrity(
    Insertable<StoredMessage> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('row_id')) {
      context.handle(
        _rowIdMeta,
        rowId.isAcceptableOrUnknown(data['row_id']!, _rowIdMeta),
      );
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('package_name')) {
      context.handle(
        _packageNameMeta,
        packageName.isAcceptableOrUnknown(
          data['package_name']!,
          _packageNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_packageNameMeta);
    }
    if (data.containsKey('app_name')) {
      context.handle(
        _appNameMeta,
        appName.isAcceptableOrUnknown(data['app_name']!, _appNameMeta),
      );
    } else if (isInserting) {
      context.missing(_appNameMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('timestamp')) {
      context.handle(
        _timestampMeta,
        timestamp.isAcceptableOrUnknown(data['timestamp']!, _timestampMeta),
      );
    } else if (isInserting) {
      context.missing(_timestampMeta);
    }
    if (data.containsKey('is_removed')) {
      context.handle(
        _isRemovedMeta,
        isRemoved.isAcceptableOrUnknown(data['is_removed']!, _isRemovedMeta),
      );
    }
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    }
    if (data.containsKey('has_content_intent')) {
      context.handle(
        _hasContentIntentMeta,
        hasContentIntent.isAcceptableOrUnknown(
          data['has_content_intent']!,
          _hasContentIntentMeta,
        ),
      );
    }
    if (data.containsKey('channel_id')) {
      context.handle(
        _channelIdMeta,
        channelId.isAcceptableOrUnknown(data['channel_id']!, _channelIdMeta),
      );
    }
    if (data.containsKey('channel_name')) {
      context.handle(
        _channelNameMeta,
        channelName.isAcceptableOrUnknown(
          data['channel_name']!,
          _channelNameMeta,
        ),
      );
    }
    if (data.containsKey('saved')) {
      context.handle(
        _savedMeta,
        saved.isAcceptableOrUnknown(data['saved']!, _savedMeta),
      );
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    }
    if (data.containsKey('archived_at')) {
      context.handle(
        _archivedAtMeta,
        archivedAt.isAcceptableOrUnknown(data['archived_at']!, _archivedAtMeta),
      );
    }
    if (data.containsKey('snoozed_until')) {
      context.handle(
        _snoozedUntilMeta,
        snoozedUntil.isAcceptableOrUnknown(
          data['snoozed_until']!,
          _snoozedUntilMeta,
        ),
      );
    }
    if (data.containsKey('held_until')) {
      context.handle(
        _heldUntilMeta,
        heldUntil.isAcceptableOrUnknown(data['held_until']!, _heldUntilMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {rowId};
  @override
  StoredMessage map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StoredMessage(
      rowId:
          attachedDatabase.typeMapping.read(
            DriftSqlType.int,
            data['${effectivePrefix}row_id'],
          )!,
      id:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}id'],
          )!,
      packageName:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}package_name'],
          )!,
      appName:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}app_name'],
          )!,
      title:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}title'],
          )!,
      body:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}body'],
          )!,
      timestamp:
          attachedDatabase.typeMapping.read(
            DriftSqlType.dateTime,
            data['${effectivePrefix}timestamp'],
          )!,
      isRemoved:
          attachedDatabase.typeMapping.read(
            DriftSqlType.bool,
            data['${effectivePrefix}is_removed'],
          )!,
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      ),
      hasContentIntent:
          attachedDatabase.typeMapping.read(
            DriftSqlType.bool,
            data['${effectivePrefix}has_content_intent'],
          )!,
      channelId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_id'],
      ),
      channelName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}channel_name'],
      ),
      saved:
          attachedDatabase.typeMapping.read(
            DriftSqlType.bool,
            data['${effectivePrefix}saved'],
          )!,
      state:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}state'],
          )!,
      archivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}archived_at'],
      ),
      snoozedUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}snoozed_until'],
      ),
      heldUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}held_until'],
      ),
    );
  }

  @override
  $MessagesTable createAlias(String alias) {
    return $MessagesTable(attachedDatabase, alias);
  }
}

class StoredMessage extends DataClass implements Insertable<StoredMessage> {
  /// Row identity. The provider hands out the values for active rows (clock
  /// microseconds, never reused, see `NotificationProvider`); a row keeps its
  /// identity when it is archived and again when it is restored. Rows that the
  /// database numbers itself (imports, migrated history) get values above every
  /// stored one. Package plus id is not unique: an app can reuse an id, and a
  /// message is told apart by [MessageKey] (package, id, title, text, time to
  /// the second).
  final int rowId;
  final String id;
  final String packageName;
  final String appName;
  final String title;
  final String body;
  final DateTime timestamp;
  final bool isRemoved;
  final String? key;
  final bool hasContentIntent;
  final String? channelId;
  final String? channelName;

  /// Bookmarked by the user. Saved rows survive history pruning and clearing.
  final bool saved;

  /// `active` (the notification list) or `archived` (history).
  final String state;

  /// When the entry was archived. Retention counts from here, not from the time
  /// the notification was posted. Null for active rows.
  final DateTime? archivedAt;

  /// Epoch millis until which a snooze rule hides the row; null when it is not
  /// snoozed. Only active rows have one.
  final int? snoozedUntil;

  /// Epoch millis until which quiet hours hold the row back; null when it is
  /// not held. Only active rows have one.
  final int? heldUntil;
  const StoredMessage({
    required this.rowId,
    required this.id,
    required this.packageName,
    required this.appName,
    required this.title,
    required this.body,
    required this.timestamp,
    required this.isRemoved,
    this.key,
    required this.hasContentIntent,
    this.channelId,
    this.channelName,
    required this.saved,
    required this.state,
    this.archivedAt,
    this.snoozedUntil,
    this.heldUntil,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['row_id'] = Variable<int>(rowId);
    map['id'] = Variable<String>(id);
    map['package_name'] = Variable<String>(packageName);
    map['app_name'] = Variable<String>(appName);
    map['title'] = Variable<String>(title);
    map['body'] = Variable<String>(body);
    map['timestamp'] = Variable<DateTime>(timestamp);
    map['is_removed'] = Variable<bool>(isRemoved);
    if (!nullToAbsent || key != null) {
      map['key'] = Variable<String>(key);
    }
    map['has_content_intent'] = Variable<bool>(hasContentIntent);
    if (!nullToAbsent || channelId != null) {
      map['channel_id'] = Variable<String>(channelId);
    }
    if (!nullToAbsent || channelName != null) {
      map['channel_name'] = Variable<String>(channelName);
    }
    map['saved'] = Variable<bool>(saved);
    map['state'] = Variable<String>(state);
    if (!nullToAbsent || archivedAt != null) {
      map['archived_at'] = Variable<DateTime>(archivedAt);
    }
    if (!nullToAbsent || snoozedUntil != null) {
      map['snoozed_until'] = Variable<int>(snoozedUntil);
    }
    if (!nullToAbsent || heldUntil != null) {
      map['held_until'] = Variable<int>(heldUntil);
    }
    return map;
  }

  MessagesCompanion toCompanion(bool nullToAbsent) {
    return MessagesCompanion(
      rowId: Value(rowId),
      id: Value(id),
      packageName: Value(packageName),
      appName: Value(appName),
      title: Value(title),
      body: Value(body),
      timestamp: Value(timestamp),
      isRemoved: Value(isRemoved),
      key: key == null && nullToAbsent ? const Value.absent() : Value(key),
      hasContentIntent: Value(hasContentIntent),
      channelId:
          channelId == null && nullToAbsent
              ? const Value.absent()
              : Value(channelId),
      channelName:
          channelName == null && nullToAbsent
              ? const Value.absent()
              : Value(channelName),
      saved: Value(saved),
      state: Value(state),
      archivedAt:
          archivedAt == null && nullToAbsent
              ? const Value.absent()
              : Value(archivedAt),
      snoozedUntil:
          snoozedUntil == null && nullToAbsent
              ? const Value.absent()
              : Value(snoozedUntil),
      heldUntil:
          heldUntil == null && nullToAbsent
              ? const Value.absent()
              : Value(heldUntil),
    );
  }

  factory StoredMessage.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StoredMessage(
      rowId: serializer.fromJson<int>(json['rowId']),
      id: serializer.fromJson<String>(json['id']),
      packageName: serializer.fromJson<String>(json['packageName']),
      appName: serializer.fromJson<String>(json['appName']),
      title: serializer.fromJson<String>(json['title']),
      body: serializer.fromJson<String>(json['body']),
      timestamp: serializer.fromJson<DateTime>(json['timestamp']),
      isRemoved: serializer.fromJson<bool>(json['isRemoved']),
      key: serializer.fromJson<String?>(json['key']),
      hasContentIntent: serializer.fromJson<bool>(json['hasContentIntent']),
      channelId: serializer.fromJson<String?>(json['channelId']),
      channelName: serializer.fromJson<String?>(json['channelName']),
      saved: serializer.fromJson<bool>(json['saved']),
      state: serializer.fromJson<String>(json['state']),
      archivedAt: serializer.fromJson<DateTime?>(json['archivedAt']),
      snoozedUntil: serializer.fromJson<int?>(json['snoozedUntil']),
      heldUntil: serializer.fromJson<int?>(json['heldUntil']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'rowId': serializer.toJson<int>(rowId),
      'id': serializer.toJson<String>(id),
      'packageName': serializer.toJson<String>(packageName),
      'appName': serializer.toJson<String>(appName),
      'title': serializer.toJson<String>(title),
      'body': serializer.toJson<String>(body),
      'timestamp': serializer.toJson<DateTime>(timestamp),
      'isRemoved': serializer.toJson<bool>(isRemoved),
      'key': serializer.toJson<String?>(key),
      'hasContentIntent': serializer.toJson<bool>(hasContentIntent),
      'channelId': serializer.toJson<String?>(channelId),
      'channelName': serializer.toJson<String?>(channelName),
      'saved': serializer.toJson<bool>(saved),
      'state': serializer.toJson<String>(state),
      'archivedAt': serializer.toJson<DateTime?>(archivedAt),
      'snoozedUntil': serializer.toJson<int?>(snoozedUntil),
      'heldUntil': serializer.toJson<int?>(heldUntil),
    };
  }

  StoredMessage copyWith({
    int? rowId,
    String? id,
    String? packageName,
    String? appName,
    String? title,
    String? body,
    DateTime? timestamp,
    bool? isRemoved,
    Value<String?> key = const Value.absent(),
    bool? hasContentIntent,
    Value<String?> channelId = const Value.absent(),
    Value<String?> channelName = const Value.absent(),
    bool? saved,
    String? state,
    Value<DateTime?> archivedAt = const Value.absent(),
    Value<int?> snoozedUntil = const Value.absent(),
    Value<int?> heldUntil = const Value.absent(),
  }) => StoredMessage(
    rowId: rowId ?? this.rowId,
    id: id ?? this.id,
    packageName: packageName ?? this.packageName,
    appName: appName ?? this.appName,
    title: title ?? this.title,
    body: body ?? this.body,
    timestamp: timestamp ?? this.timestamp,
    isRemoved: isRemoved ?? this.isRemoved,
    key: key.present ? key.value : this.key,
    hasContentIntent: hasContentIntent ?? this.hasContentIntent,
    channelId: channelId.present ? channelId.value : this.channelId,
    channelName: channelName.present ? channelName.value : this.channelName,
    saved: saved ?? this.saved,
    state: state ?? this.state,
    archivedAt: archivedAt.present ? archivedAt.value : this.archivedAt,
    snoozedUntil: snoozedUntil.present ? snoozedUntil.value : this.snoozedUntil,
    heldUntil: heldUntil.present ? heldUntil.value : this.heldUntil,
  );
  StoredMessage copyWithCompanion(MessagesCompanion data) {
    return StoredMessage(
      rowId: data.rowId.present ? data.rowId.value : this.rowId,
      id: data.id.present ? data.id.value : this.id,
      packageName:
          data.packageName.present ? data.packageName.value : this.packageName,
      appName: data.appName.present ? data.appName.value : this.appName,
      title: data.title.present ? data.title.value : this.title,
      body: data.body.present ? data.body.value : this.body,
      timestamp: data.timestamp.present ? data.timestamp.value : this.timestamp,
      isRemoved: data.isRemoved.present ? data.isRemoved.value : this.isRemoved,
      key: data.key.present ? data.key.value : this.key,
      hasContentIntent:
          data.hasContentIntent.present
              ? data.hasContentIntent.value
              : this.hasContentIntent,
      channelId: data.channelId.present ? data.channelId.value : this.channelId,
      channelName:
          data.channelName.present ? data.channelName.value : this.channelName,
      saved: data.saved.present ? data.saved.value : this.saved,
      state: data.state.present ? data.state.value : this.state,
      archivedAt:
          data.archivedAt.present ? data.archivedAt.value : this.archivedAt,
      snoozedUntil:
          data.snoozedUntil.present
              ? data.snoozedUntil.value
              : this.snoozedUntil,
      heldUntil: data.heldUntil.present ? data.heldUntil.value : this.heldUntil,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StoredMessage(')
          ..write('rowId: $rowId, ')
          ..write('id: $id, ')
          ..write('packageName: $packageName, ')
          ..write('appName: $appName, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('timestamp: $timestamp, ')
          ..write('isRemoved: $isRemoved, ')
          ..write('key: $key, ')
          ..write('hasContentIntent: $hasContentIntent, ')
          ..write('channelId: $channelId, ')
          ..write('channelName: $channelName, ')
          ..write('saved: $saved, ')
          ..write('state: $state, ')
          ..write('archivedAt: $archivedAt, ')
          ..write('snoozedUntil: $snoozedUntil, ')
          ..write('heldUntil: $heldUntil')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    rowId,
    id,
    packageName,
    appName,
    title,
    body,
    timestamp,
    isRemoved,
    key,
    hasContentIntent,
    channelId,
    channelName,
    saved,
    state,
    archivedAt,
    snoozedUntil,
    heldUntil,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StoredMessage &&
          other.rowId == this.rowId &&
          other.id == this.id &&
          other.packageName == this.packageName &&
          other.appName == this.appName &&
          other.title == this.title &&
          other.body == this.body &&
          other.timestamp == this.timestamp &&
          other.isRemoved == this.isRemoved &&
          other.key == this.key &&
          other.hasContentIntent == this.hasContentIntent &&
          other.channelId == this.channelId &&
          other.channelName == this.channelName &&
          other.saved == this.saved &&
          other.state == this.state &&
          other.archivedAt == this.archivedAt &&
          other.snoozedUntil == this.snoozedUntil &&
          other.heldUntil == this.heldUntil);
}

class MessagesCompanion extends UpdateCompanion<StoredMessage> {
  final Value<int> rowId;
  final Value<String> id;
  final Value<String> packageName;
  final Value<String> appName;
  final Value<String> title;
  final Value<String> body;
  final Value<DateTime> timestamp;
  final Value<bool> isRemoved;
  final Value<String?> key;
  final Value<bool> hasContentIntent;
  final Value<String?> channelId;
  final Value<String?> channelName;
  final Value<bool> saved;
  final Value<String> state;
  final Value<DateTime?> archivedAt;
  final Value<int?> snoozedUntil;
  final Value<int?> heldUntil;
  const MessagesCompanion({
    this.rowId = const Value.absent(),
    this.id = const Value.absent(),
    this.packageName = const Value.absent(),
    this.appName = const Value.absent(),
    this.title = const Value.absent(),
    this.body = const Value.absent(),
    this.timestamp = const Value.absent(),
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.saved = const Value.absent(),
    this.state = const Value.absent(),
    this.archivedAt = const Value.absent(),
    this.snoozedUntil = const Value.absent(),
    this.heldUntil = const Value.absent(),
  });
  MessagesCompanion.insert({
    this.rowId = const Value.absent(),
    required String id,
    required String packageName,
    required String appName,
    required String title,
    required String body,
    required DateTime timestamp,
    this.isRemoved = const Value.absent(),
    this.key = const Value.absent(),
    this.hasContentIntent = const Value.absent(),
    this.channelId = const Value.absent(),
    this.channelName = const Value.absent(),
    this.saved = const Value.absent(),
    this.state = const Value.absent(),
    this.archivedAt = const Value.absent(),
    this.snoozedUntil = const Value.absent(),
    this.heldUntil = const Value.absent(),
  }) : id = Value(id),
       packageName = Value(packageName),
       appName = Value(appName),
       title = Value(title),
       body = Value(body),
       timestamp = Value(timestamp);
  static Insertable<StoredMessage> custom({
    Expression<int>? rowId,
    Expression<String>? id,
    Expression<String>? packageName,
    Expression<String>? appName,
    Expression<String>? title,
    Expression<String>? body,
    Expression<DateTime>? timestamp,
    Expression<bool>? isRemoved,
    Expression<String>? key,
    Expression<bool>? hasContentIntent,
    Expression<String>? channelId,
    Expression<String>? channelName,
    Expression<bool>? saved,
    Expression<String>? state,
    Expression<DateTime>? archivedAt,
    Expression<int>? snoozedUntil,
    Expression<int>? heldUntil,
  }) {
    return RawValuesInsertable({
      if (rowId != null) 'row_id': rowId,
      if (id != null) 'id': id,
      if (packageName != null) 'package_name': packageName,
      if (appName != null) 'app_name': appName,
      if (title != null) 'title': title,
      if (body != null) 'body': body,
      if (timestamp != null) 'timestamp': timestamp,
      if (isRemoved != null) 'is_removed': isRemoved,
      if (key != null) 'key': key,
      if (hasContentIntent != null) 'has_content_intent': hasContentIntent,
      if (channelId != null) 'channel_id': channelId,
      if (channelName != null) 'channel_name': channelName,
      if (saved != null) 'saved': saved,
      if (state != null) 'state': state,
      if (archivedAt != null) 'archived_at': archivedAt,
      if (snoozedUntil != null) 'snoozed_until': snoozedUntil,
      if (heldUntil != null) 'held_until': heldUntil,
    });
  }

  MessagesCompanion copyWith({
    Value<int>? rowId,
    Value<String>? id,
    Value<String>? packageName,
    Value<String>? appName,
    Value<String>? title,
    Value<String>? body,
    Value<DateTime>? timestamp,
    Value<bool>? isRemoved,
    Value<String?>? key,
    Value<bool>? hasContentIntent,
    Value<String?>? channelId,
    Value<String?>? channelName,
    Value<bool>? saved,
    Value<String>? state,
    Value<DateTime?>? archivedAt,
    Value<int?>? snoozedUntil,
    Value<int?>? heldUntil,
  }) {
    return MessagesCompanion(
      rowId: rowId ?? this.rowId,
      id: id ?? this.id,
      packageName: packageName ?? this.packageName,
      appName: appName ?? this.appName,
      title: title ?? this.title,
      body: body ?? this.body,
      timestamp: timestamp ?? this.timestamp,
      isRemoved: isRemoved ?? this.isRemoved,
      key: key ?? this.key,
      hasContentIntent: hasContentIntent ?? this.hasContentIntent,
      channelId: channelId ?? this.channelId,
      channelName: channelName ?? this.channelName,
      saved: saved ?? this.saved,
      state: state ?? this.state,
      archivedAt: archivedAt ?? this.archivedAt,
      snoozedUntil: snoozedUntil ?? this.snoozedUntil,
      heldUntil: heldUntil ?? this.heldUntil,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (rowId.present) {
      map['row_id'] = Variable<int>(rowId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (packageName.present) {
      map['package_name'] = Variable<String>(packageName.value);
    }
    if (appName.present) {
      map['app_name'] = Variable<String>(appName.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (timestamp.present) {
      map['timestamp'] = Variable<DateTime>(timestamp.value);
    }
    if (isRemoved.present) {
      map['is_removed'] = Variable<bool>(isRemoved.value);
    }
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (hasContentIntent.present) {
      map['has_content_intent'] = Variable<bool>(hasContentIntent.value);
    }
    if (channelId.present) {
      map['channel_id'] = Variable<String>(channelId.value);
    }
    if (channelName.present) {
      map['channel_name'] = Variable<String>(channelName.value);
    }
    if (saved.present) {
      map['saved'] = Variable<bool>(saved.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (archivedAt.present) {
      map['archived_at'] = Variable<DateTime>(archivedAt.value);
    }
    if (snoozedUntil.present) {
      map['snoozed_until'] = Variable<int>(snoozedUntil.value);
    }
    if (heldUntil.present) {
      map['held_until'] = Variable<int>(heldUntil.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MessagesCompanion(')
          ..write('rowId: $rowId, ')
          ..write('id: $id, ')
          ..write('packageName: $packageName, ')
          ..write('appName: $appName, ')
          ..write('title: $title, ')
          ..write('body: $body, ')
          ..write('timestamp: $timestamp, ')
          ..write('isRemoved: $isRemoved, ')
          ..write('key: $key, ')
          ..write('hasContentIntent: $hasContentIntent, ')
          ..write('channelId: $channelId, ')
          ..write('channelName: $channelName, ')
          ..write('saved: $saved, ')
          ..write('state: $state, ')
          ..write('archivedAt: $archivedAt, ')
          ..write('snoozedUntil: $snoozedUntil, ')
          ..write('heldUntil: $heldUntil')
          ..write(')'))
        .toString();
  }
}

class $AppIconsTable extends AppIcons with TableInfo<$AppIconsTable, AppIcon> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppIconsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _packageMeta = const VerificationMeta(
    'package',
  );
  @override
  late final GeneratedColumn<String> package = GeneratedColumn<String>(
    'package',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _iconMeta = const VerificationMeta('icon');
  @override
  late final GeneratedColumn<String> icon = GeneratedColumn<String>(
    'icon',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [package, icon, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'app_icons';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppIcon> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('package')) {
      context.handle(
        _packageMeta,
        package.isAcceptableOrUnknown(data['package']!, _packageMeta),
      );
    } else if (isInserting) {
      context.missing(_packageMeta);
    }
    if (data.containsKey('icon')) {
      context.handle(
        _iconMeta,
        icon.isAcceptableOrUnknown(data['icon']!, _iconMeta),
      );
    } else if (isInserting) {
      context.missing(_iconMeta);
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
  Set<GeneratedColumn> get $primaryKey => {package};
  @override
  AppIcon map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppIcon(
      package:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}package'],
          )!,
      icon:
          attachedDatabase.typeMapping.read(
            DriftSqlType.string,
            data['${effectivePrefix}icon'],
          )!,
      updatedAt:
          attachedDatabase.typeMapping.read(
            DriftSqlType.dateTime,
            data['${effectivePrefix}updated_at'],
          )!,
    );
  }

  @override
  $AppIconsTable createAlias(String alias) {
    return $AppIconsTable(attachedDatabase, alias);
  }
}

class AppIcon extends DataClass implements Insertable<AppIcon> {
  final String package;
  final String icon;
  final DateTime updatedAt;
  const AppIcon({
    required this.package,
    required this.icon,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['package'] = Variable<String>(package);
    map['icon'] = Variable<String>(icon);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AppIconsCompanion toCompanion(bool nullToAbsent) {
    return AppIconsCompanion(
      package: Value(package),
      icon: Value(icon),
      updatedAt: Value(updatedAt),
    );
  }

  factory AppIcon.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppIcon(
      package: serializer.fromJson<String>(json['package']),
      icon: serializer.fromJson<String>(json['icon']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'package': serializer.toJson<String>(package),
      'icon': serializer.toJson<String>(icon),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AppIcon copyWith({String? package, String? icon, DateTime? updatedAt}) =>
      AppIcon(
        package: package ?? this.package,
        icon: icon ?? this.icon,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  AppIcon copyWithCompanion(AppIconsCompanion data) {
    return AppIcon(
      package: data.package.present ? data.package.value : this.package,
      icon: data.icon.present ? data.icon.value : this.icon,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppIcon(')
          ..write('package: $package, ')
          ..write('icon: $icon, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(package, icon, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppIcon &&
          other.package == this.package &&
          other.icon == this.icon &&
          other.updatedAt == this.updatedAt);
}

class AppIconsCompanion extends UpdateCompanion<AppIcon> {
  final Value<String> package;
  final Value<String> icon;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const AppIconsCompanion({
    this.package = const Value.absent(),
    this.icon = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AppIconsCompanion.insert({
    required String package,
    required String icon,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : package = Value(package),
       icon = Value(icon),
       updatedAt = Value(updatedAt);
  static Insertable<AppIcon> custom({
    Expression<String>? package,
    Expression<String>? icon,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (package != null) 'package': package,
      if (icon != null) 'icon': icon,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AppIconsCompanion copyWith({
    Value<String>? package,
    Value<String>? icon,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return AppIconsCompanion(
      package: package ?? this.package,
      icon: icon ?? this.icon,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (package.present) {
      map['package'] = Variable<String>(package.value);
    }
    if (icon.present) {
      map['icon'] = Variable<String>(icon.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppIconsCompanion(')
          ..write('package: $package, ')
          ..write('icon: $icon, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $MessagesTable messages = $MessagesTable(this);
  late final $AppIconsTable appIcons = $AppIconsTable(this);
  late final Index idxMessagesStateTimestamp = Index(
    'idx_messages_state_timestamp',
    'CREATE INDEX idx_messages_state_timestamp ON messages (state, timestamp)',
  );
  late final Index idxMessagesStateArchivedAt = Index(
    'idx_messages_state_archived_at',
    'CREATE INDEX idx_messages_state_archived_at ON messages (state, archived_at)',
  );
  late final Index idxMessagesPackageId = Index(
    'idx_messages_package_id',
    'CREATE INDEX idx_messages_package_id ON messages (package_name, id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    messages,
    appIcons,
    idxMessagesStateTimestamp,
    idxMessagesStateArchivedAt,
    idxMessagesPackageId,
  ];
}

typedef $$MessagesTableCreateCompanionBuilder =
    MessagesCompanion Function({
      Value<int> rowId,
      required String id,
      required String packageName,
      required String appName,
      required String title,
      required String body,
      required DateTime timestamp,
      Value<bool> isRemoved,
      Value<String?> key,
      Value<bool> hasContentIntent,
      Value<String?> channelId,
      Value<String?> channelName,
      Value<bool> saved,
      Value<String> state,
      Value<DateTime?> archivedAt,
      Value<int?> snoozedUntil,
      Value<int?> heldUntil,
    });
typedef $$MessagesTableUpdateCompanionBuilder =
    MessagesCompanion Function({
      Value<int> rowId,
      Value<String> id,
      Value<String> packageName,
      Value<String> appName,
      Value<String> title,
      Value<String> body,
      Value<DateTime> timestamp,
      Value<bool> isRemoved,
      Value<String?> key,
      Value<bool> hasContentIntent,
      Value<String?> channelId,
      Value<String?> channelName,
      Value<bool> saved,
      Value<String> state,
      Value<DateTime?> archivedAt,
      Value<int?> snoozedUntil,
      Value<int?> heldUntil,
    });

class $$MessagesTableFilterComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get rowId => $composableBuilder(
    column: $table.rowId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get packageName => $composableBuilder(
    column: $table.packageName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get appName => $composableBuilder(
    column: $table.appName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get timestamp => $composableBuilder(
    column: $table.timestamp,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isRemoved => $composableBuilder(
    column: $table.isRemoved,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hasContentIntent => $composableBuilder(
    column: $table.hasContentIntent,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get channelId => $composableBuilder(
    column: $table.channelId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get channelName => $composableBuilder(
    column: $table.channelName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get saved => $composableBuilder(
    column: $table.saved,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get archivedAt => $composableBuilder(
    column: $table.archivedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get snoozedUntil => $composableBuilder(
    column: $table.snoozedUntil,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get heldUntil => $composableBuilder(
    column: $table.heldUntil,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MessagesTableOrderingComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get rowId => $composableBuilder(
    column: $table.rowId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get packageName => $composableBuilder(
    column: $table.packageName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get appName => $composableBuilder(
    column: $table.appName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get timestamp => $composableBuilder(
    column: $table.timestamp,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isRemoved => $composableBuilder(
    column: $table.isRemoved,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hasContentIntent => $composableBuilder(
    column: $table.hasContentIntent,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get channelId => $composableBuilder(
    column: $table.channelId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get channelName => $composableBuilder(
    column: $table.channelName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get saved => $composableBuilder(
    column: $table.saved,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get archivedAt => $composableBuilder(
    column: $table.archivedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get snoozedUntil => $composableBuilder(
    column: $table.snoozedUntil,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get heldUntil => $composableBuilder(
    column: $table.heldUntil,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MessagesTableAnnotationComposer
    extends Composer<_$AppDatabase, $MessagesTable> {
  $$MessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get rowId =>
      $composableBuilder(column: $table.rowId, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get packageName => $composableBuilder(
    column: $table.packageName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get appName =>
      $composableBuilder(column: $table.appName, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<DateTime> get timestamp =>
      $composableBuilder(column: $table.timestamp, builder: (column) => column);

  GeneratedColumn<bool> get isRemoved =>
      $composableBuilder(column: $table.isRemoved, builder: (column) => column);

  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<bool> get hasContentIntent => $composableBuilder(
    column: $table.hasContentIntent,
    builder: (column) => column,
  );

  GeneratedColumn<String> get channelId =>
      $composableBuilder(column: $table.channelId, builder: (column) => column);

  GeneratedColumn<String> get channelName => $composableBuilder(
    column: $table.channelName,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get saved =>
      $composableBuilder(column: $table.saved, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<DateTime> get archivedAt => $composableBuilder(
    column: $table.archivedAt,
    builder: (column) => column,
  );

  GeneratedColumn<int> get snoozedUntil => $composableBuilder(
    column: $table.snoozedUntil,
    builder: (column) => column,
  );

  GeneratedColumn<int> get heldUntil =>
      $composableBuilder(column: $table.heldUntil, builder: (column) => column);
}

class $$MessagesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MessagesTable,
          StoredMessage,
          $$MessagesTableFilterComposer,
          $$MessagesTableOrderingComposer,
          $$MessagesTableAnnotationComposer,
          $$MessagesTableCreateCompanionBuilder,
          $$MessagesTableUpdateCompanionBuilder,
          (
            StoredMessage,
            BaseReferences<_$AppDatabase, $MessagesTable, StoredMessage>,
          ),
          StoredMessage,
          PrefetchHooks Function()
        > {
  $$MessagesTableTableManager(_$AppDatabase db, $MessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer:
              () => $$MessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer:
              () => $$MessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer:
              () => $$MessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> rowId = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<String> packageName = const Value.absent(),
                Value<String> appName = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<DateTime> timestamp = const Value.absent(),
                Value<bool> isRemoved = const Value.absent(),
                Value<String?> key = const Value.absent(),
                Value<bool> hasContentIntent = const Value.absent(),
                Value<String?> channelId = const Value.absent(),
                Value<String?> channelName = const Value.absent(),
                Value<bool> saved = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<DateTime?> archivedAt = const Value.absent(),
                Value<int?> snoozedUntil = const Value.absent(),
                Value<int?> heldUntil = const Value.absent(),
              }) => MessagesCompanion(
                rowId: rowId,
                id: id,
                packageName: packageName,
                appName: appName,
                title: title,
                body: body,
                timestamp: timestamp,
                isRemoved: isRemoved,
                key: key,
                hasContentIntent: hasContentIntent,
                channelId: channelId,
                channelName: channelName,
                saved: saved,
                state: state,
                archivedAt: archivedAt,
                snoozedUntil: snoozedUntil,
                heldUntil: heldUntil,
              ),
          createCompanionCallback:
              ({
                Value<int> rowId = const Value.absent(),
                required String id,
                required String packageName,
                required String appName,
                required String title,
                required String body,
                required DateTime timestamp,
                Value<bool> isRemoved = const Value.absent(),
                Value<String?> key = const Value.absent(),
                Value<bool> hasContentIntent = const Value.absent(),
                Value<String?> channelId = const Value.absent(),
                Value<String?> channelName = const Value.absent(),
                Value<bool> saved = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<DateTime?> archivedAt = const Value.absent(),
                Value<int?> snoozedUntil = const Value.absent(),
                Value<int?> heldUntil = const Value.absent(),
              }) => MessagesCompanion.insert(
                rowId: rowId,
                id: id,
                packageName: packageName,
                appName: appName,
                title: title,
                body: body,
                timestamp: timestamp,
                isRemoved: isRemoved,
                key: key,
                hasContentIntent: hasContentIntent,
                channelId: channelId,
                channelName: channelName,
                saved: saved,
                state: state,
                archivedAt: archivedAt,
                snoozedUntil: snoozedUntil,
                heldUntil: heldUntil,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable(table),
                          BaseReferences(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MessagesTable,
      StoredMessage,
      $$MessagesTableFilterComposer,
      $$MessagesTableOrderingComposer,
      $$MessagesTableAnnotationComposer,
      $$MessagesTableCreateCompanionBuilder,
      $$MessagesTableUpdateCompanionBuilder,
      (
        StoredMessage,
        BaseReferences<_$AppDatabase, $MessagesTable, StoredMessage>,
      ),
      StoredMessage,
      PrefetchHooks Function()
    >;
typedef $$AppIconsTableCreateCompanionBuilder =
    AppIconsCompanion Function({
      required String package,
      required String icon,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$AppIconsTableUpdateCompanionBuilder =
    AppIconsCompanion Function({
      Value<String> package,
      Value<String> icon,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$AppIconsTableFilterComposer
    extends Composer<_$AppDatabase, $AppIconsTable> {
  $$AppIconsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get package => $composableBuilder(
    column: $table.package,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get icon => $composableBuilder(
    column: $table.icon,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AppIconsTableOrderingComposer
    extends Composer<_$AppDatabase, $AppIconsTable> {
  $$AppIconsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get package => $composableBuilder(
    column: $table.package,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get icon => $composableBuilder(
    column: $table.icon,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AppIconsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AppIconsTable> {
  $$AppIconsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get package =>
      $composableBuilder(column: $table.package, builder: (column) => column);

  GeneratedColumn<String> get icon =>
      $composableBuilder(column: $table.icon, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$AppIconsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AppIconsTable,
          AppIcon,
          $$AppIconsTableFilterComposer,
          $$AppIconsTableOrderingComposer,
          $$AppIconsTableAnnotationComposer,
          $$AppIconsTableCreateCompanionBuilder,
          $$AppIconsTableUpdateCompanionBuilder,
          (AppIcon, BaseReferences<_$AppDatabase, $AppIconsTable, AppIcon>),
          AppIcon,
          PrefetchHooks Function()
        > {
  $$AppIconsTableTableManager(_$AppDatabase db, $AppIconsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer:
              () => $$AppIconsTableFilterComposer($db: db, $table: table),
          createOrderingComposer:
              () => $$AppIconsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer:
              () => $$AppIconsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> package = const Value.absent(),
                Value<String> icon = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AppIconsCompanion(
                package: package,
                icon: icon,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String package,
                required String icon,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => AppIconsCompanion.insert(
                package: package,
                icon: icon,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable(table),
                          BaseReferences(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AppIconsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AppIconsTable,
      AppIcon,
      $$AppIconsTableFilterComposer,
      $$AppIconsTableOrderingComposer,
      $$AppIconsTableAnnotationComposer,
      $$AppIconsTableCreateCompanionBuilder,
      $$AppIconsTableUpdateCompanionBuilder,
      (AppIcon, BaseReferences<_$AppDatabase, $AppIconsTable, AppIcon>),
      AppIcon,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$MessagesTableTableManager get messages =>
      $$MessagesTableTableManager(_db, _db.messages);
  $$AppIconsTableTableManager get appIcons =>
      $$AppIconsTableTableManager(_db, _db.appIcons);
}
