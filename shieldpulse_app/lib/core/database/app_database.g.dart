// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $CachedUserProfilesTable extends CachedUserProfiles
    with TableInfo<$CachedUserProfilesTable, CachedUserProfile> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CachedUserProfilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _emailMeta = const VerificationMeta('email');
  @override
  late final GeneratedColumn<String> email = GeneratedColumn<String>(
      'email', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _fullNameMeta =
      const VerificationMeta('fullName');
  @override
  late final GeneratedColumn<String> fullName = GeneratedColumn<String>(
      'full_name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _phoneNumberMeta =
      const VerificationMeta('phoneNumber');
  @override
  late final GeneratedColumn<String> phoneNumber = GeneratedColumn<String>(
      'phone_number', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _emergencyNoteMeta =
      const VerificationMeta('emergencyNote');
  @override
  late final GeneratedColumn<String> emergencyNote = GeneratedColumn<String>(
      'emergency_note', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _profileCompletedMeta =
      const VerificationMeta('profileCompleted');
  @override
  late final GeneratedColumn<bool> profileCompleted = GeneratedColumn<bool>(
      'profile_completed', aliasedName, false,
      type: DriftSqlType.bool,
      requiredDuringInsert: false,
      defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("profile_completed" IN (0, 1))'),
      defaultValue: const Constant(false));
  static const VerificationMeta _syncedAtMeta =
      const VerificationMeta('syncedAt');
  @override
  late final GeneratedColumn<DateTime> syncedAt = GeneratedColumn<DateTime>(
      'synced_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        email,
        fullName,
        phoneNumber,
        emergencyNote,
        profileCompleted,
        syncedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cached_user_profiles';
  @override
  VerificationContext validateIntegrity(Insertable<CachedUserProfile> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('email')) {
      context.handle(
          _emailMeta, email.isAcceptableOrUnknown(data['email']!, _emailMeta));
    } else if (isInserting) {
      context.missing(_emailMeta);
    }
    if (data.containsKey('full_name')) {
      context.handle(_fullNameMeta,
          fullName.isAcceptableOrUnknown(data['full_name']!, _fullNameMeta));
    } else if (isInserting) {
      context.missing(_fullNameMeta);
    }
    if (data.containsKey('phone_number')) {
      context.handle(
          _phoneNumberMeta,
          phoneNumber.isAcceptableOrUnknown(
              data['phone_number']!, _phoneNumberMeta));
    }
    if (data.containsKey('emergency_note')) {
      context.handle(
          _emergencyNoteMeta,
          emergencyNote.isAcceptableOrUnknown(
              data['emergency_note']!, _emergencyNoteMeta));
    }
    if (data.containsKey('profile_completed')) {
      context.handle(
          _profileCompletedMeta,
          profileCompleted.isAcceptableOrUnknown(
              data['profile_completed']!, _profileCompletedMeta));
    }
    if (data.containsKey('synced_at')) {
      context.handle(_syncedAtMeta,
          syncedAt.isAcceptableOrUnknown(data['synced_at']!, _syncedAtMeta));
    } else if (isInserting) {
      context.missing(_syncedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CachedUserProfile map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CachedUserProfile(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      email: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}email'])!,
      fullName: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}full_name'])!,
      phoneNumber: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}phone_number']),
      emergencyNote: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}emergency_note']),
      profileCompleted: attachedDatabase.typeMapping.read(
          DriftSqlType.bool, data['${effectivePrefix}profile_completed'])!,
      syncedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}synced_at'])!,
    );
  }

  @override
  $CachedUserProfilesTable createAlias(String alias) {
    return $CachedUserProfilesTable(attachedDatabase, alias);
  }
}

class CachedUserProfile extends DataClass
    implements Insertable<CachedUserProfile> {
  final String id;
  final String email;
  final String fullName;
  final String? phoneNumber;
  final String? emergencyNote;
  final bool profileCompleted;
  final DateTime syncedAt;
  const CachedUserProfile(
      {required this.id,
      required this.email,
      required this.fullName,
      this.phoneNumber,
      this.emergencyNote,
      required this.profileCompleted,
      required this.syncedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['email'] = Variable<String>(email);
    map['full_name'] = Variable<String>(fullName);
    if (!nullToAbsent || phoneNumber != null) {
      map['phone_number'] = Variable<String>(phoneNumber);
    }
    if (!nullToAbsent || emergencyNote != null) {
      map['emergency_note'] = Variable<String>(emergencyNote);
    }
    map['profile_completed'] = Variable<bool>(profileCompleted);
    map['synced_at'] = Variable<DateTime>(syncedAt);
    return map;
  }

  CachedUserProfilesCompanion toCompanion(bool nullToAbsent) {
    return CachedUserProfilesCompanion(
      id: Value(id),
      email: Value(email),
      fullName: Value(fullName),
      phoneNumber: phoneNumber == null && nullToAbsent
          ? const Value.absent()
          : Value(phoneNumber),
      emergencyNote: emergencyNote == null && nullToAbsent
          ? const Value.absent()
          : Value(emergencyNote),
      profileCompleted: Value(profileCompleted),
      syncedAt: Value(syncedAt),
    );
  }

  factory CachedUserProfile.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CachedUserProfile(
      id: serializer.fromJson<String>(json['id']),
      email: serializer.fromJson<String>(json['email']),
      fullName: serializer.fromJson<String>(json['fullName']),
      phoneNumber: serializer.fromJson<String?>(json['phoneNumber']),
      emergencyNote: serializer.fromJson<String?>(json['emergencyNote']),
      profileCompleted: serializer.fromJson<bool>(json['profileCompleted']),
      syncedAt: serializer.fromJson<DateTime>(json['syncedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'email': serializer.toJson<String>(email),
      'fullName': serializer.toJson<String>(fullName),
      'phoneNumber': serializer.toJson<String?>(phoneNumber),
      'emergencyNote': serializer.toJson<String?>(emergencyNote),
      'profileCompleted': serializer.toJson<bool>(profileCompleted),
      'syncedAt': serializer.toJson<DateTime>(syncedAt),
    };
  }

  CachedUserProfile copyWith(
          {String? id,
          String? email,
          String? fullName,
          Value<String?> phoneNumber = const Value.absent(),
          Value<String?> emergencyNote = const Value.absent(),
          bool? profileCompleted,
          DateTime? syncedAt}) =>
      CachedUserProfile(
        id: id ?? this.id,
        email: email ?? this.email,
        fullName: fullName ?? this.fullName,
        phoneNumber: phoneNumber.present ? phoneNumber.value : this.phoneNumber,
        emergencyNote:
            emergencyNote.present ? emergencyNote.value : this.emergencyNote,
        profileCompleted: profileCompleted ?? this.profileCompleted,
        syncedAt: syncedAt ?? this.syncedAt,
      );
  CachedUserProfile copyWithCompanion(CachedUserProfilesCompanion data) {
    return CachedUserProfile(
      id: data.id.present ? data.id.value : this.id,
      email: data.email.present ? data.email.value : this.email,
      fullName: data.fullName.present ? data.fullName.value : this.fullName,
      phoneNumber:
          data.phoneNumber.present ? data.phoneNumber.value : this.phoneNumber,
      emergencyNote: data.emergencyNote.present
          ? data.emergencyNote.value
          : this.emergencyNote,
      profileCompleted: data.profileCompleted.present
          ? data.profileCompleted.value
          : this.profileCompleted,
      syncedAt: data.syncedAt.present ? data.syncedAt.value : this.syncedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CachedUserProfile(')
          ..write('id: $id, ')
          ..write('email: $email, ')
          ..write('fullName: $fullName, ')
          ..write('phoneNumber: $phoneNumber, ')
          ..write('emergencyNote: $emergencyNote, ')
          ..write('profileCompleted: $profileCompleted, ')
          ..write('syncedAt: $syncedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, email, fullName, phoneNumber,
      emergencyNote, profileCompleted, syncedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CachedUserProfile &&
          other.id == this.id &&
          other.email == this.email &&
          other.fullName == this.fullName &&
          other.phoneNumber == this.phoneNumber &&
          other.emergencyNote == this.emergencyNote &&
          other.profileCompleted == this.profileCompleted &&
          other.syncedAt == this.syncedAt);
}

class CachedUserProfilesCompanion extends UpdateCompanion<CachedUserProfile> {
  final Value<String> id;
  final Value<String> email;
  final Value<String> fullName;
  final Value<String?> phoneNumber;
  final Value<String?> emergencyNote;
  final Value<bool> profileCompleted;
  final Value<DateTime> syncedAt;
  final Value<int> rowid;
  const CachedUserProfilesCompanion({
    this.id = const Value.absent(),
    this.email = const Value.absent(),
    this.fullName = const Value.absent(),
    this.phoneNumber = const Value.absent(),
    this.emergencyNote = const Value.absent(),
    this.profileCompleted = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CachedUserProfilesCompanion.insert({
    required String id,
    required String email,
    required String fullName,
    this.phoneNumber = const Value.absent(),
    this.emergencyNote = const Value.absent(),
    this.profileCompleted = const Value.absent(),
    required DateTime syncedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        email = Value(email),
        fullName = Value(fullName),
        syncedAt = Value(syncedAt);
  static Insertable<CachedUserProfile> custom({
    Expression<String>? id,
    Expression<String>? email,
    Expression<String>? fullName,
    Expression<String>? phoneNumber,
    Expression<String>? emergencyNote,
    Expression<bool>? profileCompleted,
    Expression<DateTime>? syncedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (email != null) 'email': email,
      if (fullName != null) 'full_name': fullName,
      if (phoneNumber != null) 'phone_number': phoneNumber,
      if (emergencyNote != null) 'emergency_note': emergencyNote,
      if (profileCompleted != null) 'profile_completed': profileCompleted,
      if (syncedAt != null) 'synced_at': syncedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CachedUserProfilesCompanion copyWith(
      {Value<String>? id,
      Value<String>? email,
      Value<String>? fullName,
      Value<String?>? phoneNumber,
      Value<String?>? emergencyNote,
      Value<bool>? profileCompleted,
      Value<DateTime>? syncedAt,
      Value<int>? rowid}) {
    return CachedUserProfilesCompanion(
      id: id ?? this.id,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      emergencyNote: emergencyNote ?? this.emergencyNote,
      profileCompleted: profileCompleted ?? this.profileCompleted,
      syncedAt: syncedAt ?? this.syncedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (email.present) {
      map['email'] = Variable<String>(email.value);
    }
    if (fullName.present) {
      map['full_name'] = Variable<String>(fullName.value);
    }
    if (phoneNumber.present) {
      map['phone_number'] = Variable<String>(phoneNumber.value);
    }
    if (emergencyNote.present) {
      map['emergency_note'] = Variable<String>(emergencyNote.value);
    }
    if (profileCompleted.present) {
      map['profile_completed'] = Variable<bool>(profileCompleted.value);
    }
    if (syncedAt.present) {
      map['synced_at'] = Variable<DateTime>(syncedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CachedUserProfilesCompanion(')
          ..write('id: $id, ')
          ..write('email: $email, ')
          ..write('fullName: $fullName, ')
          ..write('phoneNumber: $phoneNumber, ')
          ..write('emergencyNote: $emergencyNote, ')
          ..write('profileCompleted: $profileCompleted, ')
          ..write('syncedAt: $syncedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CachedCirclesTable extends CachedCircles
    with TableInfo<$CachedCirclesTable, CachedCircle> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CachedCirclesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _ownerIdMeta =
      const VerificationMeta('ownerId');
  @override
  late final GeneratedColumn<String> ownerId = GeneratedColumn<String>(
      'owner_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _descriptionMeta =
      const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
      'description', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _myRoleMeta = const VerificationMeta('myRole');
  @override
  late final GeneratedColumn<String> myRole = GeneratedColumn<String>(
      'my_role', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _myStatusMeta =
      const VerificationMeta('myStatus');
  @override
  late final GeneratedColumn<String> myStatus = GeneratedColumn<String>(
      'my_status', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _keyVersionMeta =
      const VerificationMeta('keyVersion');
  @override
  late final GeneratedColumn<int> keyVersion = GeneratedColumn<int>(
      'key_version', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(1));
  static const VerificationMeta _inviteCodeMeta =
      const VerificationMeta('inviteCode');
  @override
  late final GeneratedColumn<String> inviteCode = GeneratedColumn<String>(
      'invite_code', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _inviteExpiresAtMeta =
      const VerificationMeta('inviteExpiresAt');
  @override
  late final GeneratedColumn<DateTime> inviteExpiresAt =
      GeneratedColumn<DateTime>('invite_expires_at', aliasedName, true,
          type: DriftSqlType.dateTime, requiredDuringInsert: false);
  static const VerificationMeta _activeMemberCountMeta =
      const VerificationMeta('activeMemberCount');
  @override
  late final GeneratedColumn<int> activeMemberCount = GeneratedColumn<int>(
      'active_member_count', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(1));
  static const VerificationMeta _pendingMemberCountMeta =
      const VerificationMeta('pendingMemberCount');
  @override
  late final GeneratedColumn<int> pendingMemberCount = GeneratedColumn<int>(
      'pending_member_count', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _syncedAtMeta =
      const VerificationMeta('syncedAt');
  @override
  late final GeneratedColumn<DateTime> syncedAt = GeneratedColumn<DateTime>(
      'synced_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        ownerId,
        name,
        description,
        myRole,
        myStatus,
        keyVersion,
        inviteCode,
        inviteExpiresAt,
        activeMemberCount,
        pendingMemberCount,
        createdAt,
        syncedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cached_circles';
  @override
  VerificationContext validateIntegrity(Insertable<CachedCircle> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('owner_id')) {
      context.handle(_ownerIdMeta,
          ownerId.isAcceptableOrUnknown(data['owner_id']!, _ownerIdMeta));
    } else if (isInserting) {
      context.missing(_ownerIdMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
          _descriptionMeta,
          description.isAcceptableOrUnknown(
              data['description']!, _descriptionMeta));
    }
    if (data.containsKey('my_role')) {
      context.handle(_myRoleMeta,
          myRole.isAcceptableOrUnknown(data['my_role']!, _myRoleMeta));
    } else if (isInserting) {
      context.missing(_myRoleMeta);
    }
    if (data.containsKey('my_status')) {
      context.handle(_myStatusMeta,
          myStatus.isAcceptableOrUnknown(data['my_status']!, _myStatusMeta));
    } else if (isInserting) {
      context.missing(_myStatusMeta);
    }
    if (data.containsKey('key_version')) {
      context.handle(
          _keyVersionMeta,
          keyVersion.isAcceptableOrUnknown(
              data['key_version']!, _keyVersionMeta));
    }
    if (data.containsKey('invite_code')) {
      context.handle(
          _inviteCodeMeta,
          inviteCode.isAcceptableOrUnknown(
              data['invite_code']!, _inviteCodeMeta));
    }
    if (data.containsKey('invite_expires_at')) {
      context.handle(
          _inviteExpiresAtMeta,
          inviteExpiresAt.isAcceptableOrUnknown(
              data['invite_expires_at']!, _inviteExpiresAtMeta));
    }
    if (data.containsKey('active_member_count')) {
      context.handle(
          _activeMemberCountMeta,
          activeMemberCount.isAcceptableOrUnknown(
              data['active_member_count']!, _activeMemberCountMeta));
    }
    if (data.containsKey('pending_member_count')) {
      context.handle(
          _pendingMemberCountMeta,
          pendingMemberCount.isAcceptableOrUnknown(
              data['pending_member_count']!, _pendingMemberCountMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('synced_at')) {
      context.handle(_syncedAtMeta,
          syncedAt.isAcceptableOrUnknown(data['synced_at']!, _syncedAtMeta));
    } else if (isInserting) {
      context.missing(_syncedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CachedCircle map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CachedCircle(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      ownerId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}owner_id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      description: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}description']),
      myRole: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}my_role'])!,
      myStatus: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}my_status'])!,
      keyVersion: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}key_version'])!,
      inviteCode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}invite_code']),
      inviteExpiresAt: attachedDatabase.typeMapping.read(
          DriftSqlType.dateTime, data['${effectivePrefix}invite_expires_at']),
      activeMemberCount: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}active_member_count'])!,
      pendingMemberCount: attachedDatabase.typeMapping.read(
          DriftSqlType.int, data['${effectivePrefix}pending_member_count'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      syncedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}synced_at'])!,
    );
  }

  @override
  $CachedCirclesTable createAlias(String alias) {
    return $CachedCirclesTable(attachedDatabase, alias);
  }
}

class CachedCircle extends DataClass implements Insertable<CachedCircle> {
  final String id;
  final String ownerId;
  final String name;
  final String? description;
  final String myRole;
  final String myStatus;
  final int keyVersion;
  final String? inviteCode;
  final DateTime? inviteExpiresAt;
  final int activeMemberCount;
  final int pendingMemberCount;
  final DateTime createdAt;
  final DateTime syncedAt;
  const CachedCircle(
      {required this.id,
      required this.ownerId,
      required this.name,
      this.description,
      required this.myRole,
      required this.myStatus,
      required this.keyVersion,
      this.inviteCode,
      this.inviteExpiresAt,
      required this.activeMemberCount,
      required this.pendingMemberCount,
      required this.createdAt,
      required this.syncedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['owner_id'] = Variable<String>(ownerId);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    map['my_role'] = Variable<String>(myRole);
    map['my_status'] = Variable<String>(myStatus);
    map['key_version'] = Variable<int>(keyVersion);
    if (!nullToAbsent || inviteCode != null) {
      map['invite_code'] = Variable<String>(inviteCode);
    }
    if (!nullToAbsent || inviteExpiresAt != null) {
      map['invite_expires_at'] = Variable<DateTime>(inviteExpiresAt);
    }
    map['active_member_count'] = Variable<int>(activeMemberCount);
    map['pending_member_count'] = Variable<int>(pendingMemberCount);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['synced_at'] = Variable<DateTime>(syncedAt);
    return map;
  }

  CachedCirclesCompanion toCompanion(bool nullToAbsent) {
    return CachedCirclesCompanion(
      id: Value(id),
      ownerId: Value(ownerId),
      name: Value(name),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      myRole: Value(myRole),
      myStatus: Value(myStatus),
      keyVersion: Value(keyVersion),
      inviteCode: inviteCode == null && nullToAbsent
          ? const Value.absent()
          : Value(inviteCode),
      inviteExpiresAt: inviteExpiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(inviteExpiresAt),
      activeMemberCount: Value(activeMemberCount),
      pendingMemberCount: Value(pendingMemberCount),
      createdAt: Value(createdAt),
      syncedAt: Value(syncedAt),
    );
  }

  factory CachedCircle.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CachedCircle(
      id: serializer.fromJson<String>(json['id']),
      ownerId: serializer.fromJson<String>(json['ownerId']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String?>(json['description']),
      myRole: serializer.fromJson<String>(json['myRole']),
      myStatus: serializer.fromJson<String>(json['myStatus']),
      keyVersion: serializer.fromJson<int>(json['keyVersion']),
      inviteCode: serializer.fromJson<String?>(json['inviteCode']),
      inviteExpiresAt: serializer.fromJson<DateTime?>(json['inviteExpiresAt']),
      activeMemberCount: serializer.fromJson<int>(json['activeMemberCount']),
      pendingMemberCount: serializer.fromJson<int>(json['pendingMemberCount']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      syncedAt: serializer.fromJson<DateTime>(json['syncedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'ownerId': serializer.toJson<String>(ownerId),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String?>(description),
      'myRole': serializer.toJson<String>(myRole),
      'myStatus': serializer.toJson<String>(myStatus),
      'keyVersion': serializer.toJson<int>(keyVersion),
      'inviteCode': serializer.toJson<String?>(inviteCode),
      'inviteExpiresAt': serializer.toJson<DateTime?>(inviteExpiresAt),
      'activeMemberCount': serializer.toJson<int>(activeMemberCount),
      'pendingMemberCount': serializer.toJson<int>(pendingMemberCount),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'syncedAt': serializer.toJson<DateTime>(syncedAt),
    };
  }

  CachedCircle copyWith(
          {String? id,
          String? ownerId,
          String? name,
          Value<String?> description = const Value.absent(),
          String? myRole,
          String? myStatus,
          int? keyVersion,
          Value<String?> inviteCode = const Value.absent(),
          Value<DateTime?> inviteExpiresAt = const Value.absent(),
          int? activeMemberCount,
          int? pendingMemberCount,
          DateTime? createdAt,
          DateTime? syncedAt}) =>
      CachedCircle(
        id: id ?? this.id,
        ownerId: ownerId ?? this.ownerId,
        name: name ?? this.name,
        description: description.present ? description.value : this.description,
        myRole: myRole ?? this.myRole,
        myStatus: myStatus ?? this.myStatus,
        keyVersion: keyVersion ?? this.keyVersion,
        inviteCode: inviteCode.present ? inviteCode.value : this.inviteCode,
        inviteExpiresAt: inviteExpiresAt.present
            ? inviteExpiresAt.value
            : this.inviteExpiresAt,
        activeMemberCount: activeMemberCount ?? this.activeMemberCount,
        pendingMemberCount: pendingMemberCount ?? this.pendingMemberCount,
        createdAt: createdAt ?? this.createdAt,
        syncedAt: syncedAt ?? this.syncedAt,
      );
  CachedCircle copyWithCompanion(CachedCirclesCompanion data) {
    return CachedCircle(
      id: data.id.present ? data.id.value : this.id,
      ownerId: data.ownerId.present ? data.ownerId.value : this.ownerId,
      name: data.name.present ? data.name.value : this.name,
      description:
          data.description.present ? data.description.value : this.description,
      myRole: data.myRole.present ? data.myRole.value : this.myRole,
      myStatus: data.myStatus.present ? data.myStatus.value : this.myStatus,
      keyVersion:
          data.keyVersion.present ? data.keyVersion.value : this.keyVersion,
      inviteCode:
          data.inviteCode.present ? data.inviteCode.value : this.inviteCode,
      inviteExpiresAt: data.inviteExpiresAt.present
          ? data.inviteExpiresAt.value
          : this.inviteExpiresAt,
      activeMemberCount: data.activeMemberCount.present
          ? data.activeMemberCount.value
          : this.activeMemberCount,
      pendingMemberCount: data.pendingMemberCount.present
          ? data.pendingMemberCount.value
          : this.pendingMemberCount,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      syncedAt: data.syncedAt.present ? data.syncedAt.value : this.syncedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CachedCircle(')
          ..write('id: $id, ')
          ..write('ownerId: $ownerId, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('myRole: $myRole, ')
          ..write('myStatus: $myStatus, ')
          ..write('keyVersion: $keyVersion, ')
          ..write('inviteCode: $inviteCode, ')
          ..write('inviteExpiresAt: $inviteExpiresAt, ')
          ..write('activeMemberCount: $activeMemberCount, ')
          ..write('pendingMemberCount: $pendingMemberCount, ')
          ..write('createdAt: $createdAt, ')
          ..write('syncedAt: $syncedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
      id,
      ownerId,
      name,
      description,
      myRole,
      myStatus,
      keyVersion,
      inviteCode,
      inviteExpiresAt,
      activeMemberCount,
      pendingMemberCount,
      createdAt,
      syncedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CachedCircle &&
          other.id == this.id &&
          other.ownerId == this.ownerId &&
          other.name == this.name &&
          other.description == this.description &&
          other.myRole == this.myRole &&
          other.myStatus == this.myStatus &&
          other.keyVersion == this.keyVersion &&
          other.inviteCode == this.inviteCode &&
          other.inviteExpiresAt == this.inviteExpiresAt &&
          other.activeMemberCount == this.activeMemberCount &&
          other.pendingMemberCount == this.pendingMemberCount &&
          other.createdAt == this.createdAt &&
          other.syncedAt == this.syncedAt);
}

class CachedCirclesCompanion extends UpdateCompanion<CachedCircle> {
  final Value<String> id;
  final Value<String> ownerId;
  final Value<String> name;
  final Value<String?> description;
  final Value<String> myRole;
  final Value<String> myStatus;
  final Value<int> keyVersion;
  final Value<String?> inviteCode;
  final Value<DateTime?> inviteExpiresAt;
  final Value<int> activeMemberCount;
  final Value<int> pendingMemberCount;
  final Value<DateTime> createdAt;
  final Value<DateTime> syncedAt;
  final Value<int> rowid;
  const CachedCirclesCompanion({
    this.id = const Value.absent(),
    this.ownerId = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.myRole = const Value.absent(),
    this.myStatus = const Value.absent(),
    this.keyVersion = const Value.absent(),
    this.inviteCode = const Value.absent(),
    this.inviteExpiresAt = const Value.absent(),
    this.activeMemberCount = const Value.absent(),
    this.pendingMemberCount = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.syncedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CachedCirclesCompanion.insert({
    required String id,
    required String ownerId,
    required String name,
    this.description = const Value.absent(),
    required String myRole,
    required String myStatus,
    this.keyVersion = const Value.absent(),
    this.inviteCode = const Value.absent(),
    this.inviteExpiresAt = const Value.absent(),
    this.activeMemberCount = const Value.absent(),
    this.pendingMemberCount = const Value.absent(),
    required DateTime createdAt,
    required DateTime syncedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        ownerId = Value(ownerId),
        name = Value(name),
        myRole = Value(myRole),
        myStatus = Value(myStatus),
        createdAt = Value(createdAt),
        syncedAt = Value(syncedAt);
  static Insertable<CachedCircle> custom({
    Expression<String>? id,
    Expression<String>? ownerId,
    Expression<String>? name,
    Expression<String>? description,
    Expression<String>? myRole,
    Expression<String>? myStatus,
    Expression<int>? keyVersion,
    Expression<String>? inviteCode,
    Expression<DateTime>? inviteExpiresAt,
    Expression<int>? activeMemberCount,
    Expression<int>? pendingMemberCount,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? syncedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (ownerId != null) 'owner_id': ownerId,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (myRole != null) 'my_role': myRole,
      if (myStatus != null) 'my_status': myStatus,
      if (keyVersion != null) 'key_version': keyVersion,
      if (inviteCode != null) 'invite_code': inviteCode,
      if (inviteExpiresAt != null) 'invite_expires_at': inviteExpiresAt,
      if (activeMemberCount != null) 'active_member_count': activeMemberCount,
      if (pendingMemberCount != null)
        'pending_member_count': pendingMemberCount,
      if (createdAt != null) 'created_at': createdAt,
      if (syncedAt != null) 'synced_at': syncedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CachedCirclesCompanion copyWith(
      {Value<String>? id,
      Value<String>? ownerId,
      Value<String>? name,
      Value<String?>? description,
      Value<String>? myRole,
      Value<String>? myStatus,
      Value<int>? keyVersion,
      Value<String?>? inviteCode,
      Value<DateTime?>? inviteExpiresAt,
      Value<int>? activeMemberCount,
      Value<int>? pendingMemberCount,
      Value<DateTime>? createdAt,
      Value<DateTime>? syncedAt,
      Value<int>? rowid}) {
    return CachedCirclesCompanion(
      id: id ?? this.id,
      ownerId: ownerId ?? this.ownerId,
      name: name ?? this.name,
      description: description ?? this.description,
      myRole: myRole ?? this.myRole,
      myStatus: myStatus ?? this.myStatus,
      keyVersion: keyVersion ?? this.keyVersion,
      inviteCode: inviteCode ?? this.inviteCode,
      inviteExpiresAt: inviteExpiresAt ?? this.inviteExpiresAt,
      activeMemberCount: activeMemberCount ?? this.activeMemberCount,
      pendingMemberCount: pendingMemberCount ?? this.pendingMemberCount,
      createdAt: createdAt ?? this.createdAt,
      syncedAt: syncedAt ?? this.syncedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (ownerId.present) {
      map['owner_id'] = Variable<String>(ownerId.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (myRole.present) {
      map['my_role'] = Variable<String>(myRole.value);
    }
    if (myStatus.present) {
      map['my_status'] = Variable<String>(myStatus.value);
    }
    if (keyVersion.present) {
      map['key_version'] = Variable<int>(keyVersion.value);
    }
    if (inviteCode.present) {
      map['invite_code'] = Variable<String>(inviteCode.value);
    }
    if (inviteExpiresAt.present) {
      map['invite_expires_at'] = Variable<DateTime>(inviteExpiresAt.value);
    }
    if (activeMemberCount.present) {
      map['active_member_count'] = Variable<int>(activeMemberCount.value);
    }
    if (pendingMemberCount.present) {
      map['pending_member_count'] = Variable<int>(pendingMemberCount.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (syncedAt.present) {
      map['synced_at'] = Variable<DateTime>(syncedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CachedCirclesCompanion(')
          ..write('id: $id, ')
          ..write('ownerId: $ownerId, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('myRole: $myRole, ')
          ..write('myStatus: $myStatus, ')
          ..write('keyVersion: $keyVersion, ')
          ..write('inviteCode: $inviteCode, ')
          ..write('inviteExpiresAt: $inviteExpiresAt, ')
          ..write('activeMemberCount: $activeMemberCount, ')
          ..write('pendingMemberCount: $pendingMemberCount, ')
          ..write('createdAt: $createdAt, ')
          ..write('syncedAt: $syncedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SafetyEventLogsTable extends SafetyEventLogs
    with TableInfo<$SafetyEventLogsTable, SafetyEventLog> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SafetyEventLogsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _eventTypeMeta =
      const VerificationMeta('eventType');
  @override
  late final GeneratedColumn<String> eventType = GeneratedColumn<String>(
      'event_type', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _statusCodeMeta =
      const VerificationMeta('statusCode');
  @override
  late final GeneratedColumn<String> statusCode = GeneratedColumn<String>(
      'status_code', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _detailMeta = const VerificationMeta('detail');
  @override
  late final GeneratedColumn<String> detail = GeneratedColumn<String>(
      'detail', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, eventType, statusCode, detail, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'safety_event_logs';
  @override
  VerificationContext validateIntegrity(Insertable<SafetyEventLog> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('event_type')) {
      context.handle(_eventTypeMeta,
          eventType.isAcceptableOrUnknown(data['event_type']!, _eventTypeMeta));
    } else if (isInserting) {
      context.missing(_eventTypeMeta);
    }
    if (data.containsKey('status_code')) {
      context.handle(
          _statusCodeMeta,
          statusCode.isAcceptableOrUnknown(
              data['status_code']!, _statusCodeMeta));
    } else if (isInserting) {
      context.missing(_statusCodeMeta);
    }
    if (data.containsKey('detail')) {
      context.handle(_detailMeta,
          detail.isAcceptableOrUnknown(data['detail']!, _detailMeta));
    } else if (isInserting) {
      context.missing(_detailMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SafetyEventLog map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SafetyEventLog(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      eventType: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}event_type'])!,
      statusCode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}status_code'])!,
      detail: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}detail'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $SafetyEventLogsTable createAlias(String alias) {
    return $SafetyEventLogsTable(attachedDatabase, alias);
  }
}

class SafetyEventLog extends DataClass implements Insertable<SafetyEventLog> {
  final int id;
  final String eventType;
  final String statusCode;
  final String detail;
  final DateTime createdAt;
  const SafetyEventLog(
      {required this.id,
      required this.eventType,
      required this.statusCode,
      required this.detail,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['event_type'] = Variable<String>(eventType);
    map['status_code'] = Variable<String>(statusCode);
    map['detail'] = Variable<String>(detail);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SafetyEventLogsCompanion toCompanion(bool nullToAbsent) {
    return SafetyEventLogsCompanion(
      id: Value(id),
      eventType: Value(eventType),
      statusCode: Value(statusCode),
      detail: Value(detail),
      createdAt: Value(createdAt),
    );
  }

  factory SafetyEventLog.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SafetyEventLog(
      id: serializer.fromJson<int>(json['id']),
      eventType: serializer.fromJson<String>(json['eventType']),
      statusCode: serializer.fromJson<String>(json['statusCode']),
      detail: serializer.fromJson<String>(json['detail']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'eventType': serializer.toJson<String>(eventType),
      'statusCode': serializer.toJson<String>(statusCode),
      'detail': serializer.toJson<String>(detail),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SafetyEventLog copyWith(
          {int? id,
          String? eventType,
          String? statusCode,
          String? detail,
          DateTime? createdAt}) =>
      SafetyEventLog(
        id: id ?? this.id,
        eventType: eventType ?? this.eventType,
        statusCode: statusCode ?? this.statusCode,
        detail: detail ?? this.detail,
        createdAt: createdAt ?? this.createdAt,
      );
  SafetyEventLog copyWithCompanion(SafetyEventLogsCompanion data) {
    return SafetyEventLog(
      id: data.id.present ? data.id.value : this.id,
      eventType: data.eventType.present ? data.eventType.value : this.eventType,
      statusCode:
          data.statusCode.present ? data.statusCode.value : this.statusCode,
      detail: data.detail.present ? data.detail.value : this.detail,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SafetyEventLog(')
          ..write('id: $id, ')
          ..write('eventType: $eventType, ')
          ..write('statusCode: $statusCode, ')
          ..write('detail: $detail, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, eventType, statusCode, detail, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SafetyEventLog &&
          other.id == this.id &&
          other.eventType == this.eventType &&
          other.statusCode == this.statusCode &&
          other.detail == this.detail &&
          other.createdAt == this.createdAt);
}

class SafetyEventLogsCompanion extends UpdateCompanion<SafetyEventLog> {
  final Value<int> id;
  final Value<String> eventType;
  final Value<String> statusCode;
  final Value<String> detail;
  final Value<DateTime> createdAt;
  const SafetyEventLogsCompanion({
    this.id = const Value.absent(),
    this.eventType = const Value.absent(),
    this.statusCode = const Value.absent(),
    this.detail = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  SafetyEventLogsCompanion.insert({
    this.id = const Value.absent(),
    required String eventType,
    required String statusCode,
    required String detail,
    required DateTime createdAt,
  })  : eventType = Value(eventType),
        statusCode = Value(statusCode),
        detail = Value(detail),
        createdAt = Value(createdAt);
  static Insertable<SafetyEventLog> custom({
    Expression<int>? id,
    Expression<String>? eventType,
    Expression<String>? statusCode,
    Expression<String>? detail,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (eventType != null) 'event_type': eventType,
      if (statusCode != null) 'status_code': statusCode,
      if (detail != null) 'detail': detail,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  SafetyEventLogsCompanion copyWith(
      {Value<int>? id,
      Value<String>? eventType,
      Value<String>? statusCode,
      Value<String>? detail,
      Value<DateTime>? createdAt}) {
    return SafetyEventLogsCompanion(
      id: id ?? this.id,
      eventType: eventType ?? this.eventType,
      statusCode: statusCode ?? this.statusCode,
      detail: detail ?? this.detail,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (eventType.present) {
      map['event_type'] = Variable<String>(eventType.value);
    }
    if (statusCode.present) {
      map['status_code'] = Variable<String>(statusCode.value);
    }
    if (detail.present) {
      map['detail'] = Variable<String>(detail.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SafetyEventLogsCompanion(')
          ..write('id: $id, ')
          ..write('eventType: $eventType, ')
          ..write('statusCode: $statusCode, ')
          ..write('detail: $detail, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $PendingSyncActionsTable extends PendingSyncActions
    with TableInfo<$PendingSyncActionsTable, PendingSyncAction> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PendingSyncActionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
      'id', aliasedName, false,
      hasAutoIncrement: true,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultConstraints:
          GeneratedColumn.constraintIsAlways('PRIMARY KEY AUTOINCREMENT'));
  static const VerificationMeta _actionTypeMeta =
      const VerificationMeta('actionType');
  @override
  late final GeneratedColumn<String> actionType = GeneratedColumn<String>(
      'action_type', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _httpMethodMeta =
      const VerificationMeta('httpMethod');
  @override
  late final GeneratedColumn<String> httpMethod = GeneratedColumn<String>(
      'http_method', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _endpointPathMeta =
      const VerificationMeta('endpointPath');
  @override
  late final GeneratedColumn<String> endpointPath = GeneratedColumn<String>(
      'endpoint_path', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _payloadJsonMeta =
      const VerificationMeta('payloadJson');
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
      'payload_json', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _retryCountMeta =
      const VerificationMeta('retryCount');
  @override
  late final GeneratedColumn<int> retryCount = GeneratedColumn<int>(
      'retry_count', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _createdAtMeta =
      const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
      'created_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        actionType,
        httpMethod,
        endpointPath,
        payloadJson,
        retryCount,
        createdAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pending_sync_actions';
  @override
  VerificationContext validateIntegrity(Insertable<PendingSyncAction> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('action_type')) {
      context.handle(
          _actionTypeMeta,
          actionType.isAcceptableOrUnknown(
              data['action_type']!, _actionTypeMeta));
    } else if (isInserting) {
      context.missing(_actionTypeMeta);
    }
    if (data.containsKey('http_method')) {
      context.handle(
          _httpMethodMeta,
          httpMethod.isAcceptableOrUnknown(
              data['http_method']!, _httpMethodMeta));
    } else if (isInserting) {
      context.missing(_httpMethodMeta);
    }
    if (data.containsKey('endpoint_path')) {
      context.handle(
          _endpointPathMeta,
          endpointPath.isAcceptableOrUnknown(
              data['endpoint_path']!, _endpointPathMeta));
    } else if (isInserting) {
      context.missing(_endpointPathMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(
          _payloadJsonMeta,
          payloadJson.isAcceptableOrUnknown(
              data['payload_json']!, _payloadJsonMeta));
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('retry_count')) {
      context.handle(
          _retryCountMeta,
          retryCount.isAcceptableOrUnknown(
              data['retry_count']!, _retryCountMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta,
          createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PendingSyncAction map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PendingSyncAction(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}id'])!,
      actionType: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}action_type'])!,
      httpMethod: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}http_method'])!,
      endpointPath: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}endpoint_path'])!,
      payloadJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}payload_json'])!,
      retryCount: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}retry_count'])!,
      createdAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $PendingSyncActionsTable createAlias(String alias) {
    return $PendingSyncActionsTable(attachedDatabase, alias);
  }
}

class PendingSyncAction extends DataClass
    implements Insertable<PendingSyncAction> {
  final int id;
  final String actionType;
  final String httpMethod;
  final String endpointPath;
  final String payloadJson;
  final int retryCount;
  final DateTime createdAt;
  const PendingSyncAction(
      {required this.id,
      required this.actionType,
      required this.httpMethod,
      required this.endpointPath,
      required this.payloadJson,
      required this.retryCount,
      required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['action_type'] = Variable<String>(actionType);
    map['http_method'] = Variable<String>(httpMethod);
    map['endpoint_path'] = Variable<String>(endpointPath);
    map['payload_json'] = Variable<String>(payloadJson);
    map['retry_count'] = Variable<int>(retryCount);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  PendingSyncActionsCompanion toCompanion(bool nullToAbsent) {
    return PendingSyncActionsCompanion(
      id: Value(id),
      actionType: Value(actionType),
      httpMethod: Value(httpMethod),
      endpointPath: Value(endpointPath),
      payloadJson: Value(payloadJson),
      retryCount: Value(retryCount),
      createdAt: Value(createdAt),
    );
  }

  factory PendingSyncAction.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PendingSyncAction(
      id: serializer.fromJson<int>(json['id']),
      actionType: serializer.fromJson<String>(json['actionType']),
      httpMethod: serializer.fromJson<String>(json['httpMethod']),
      endpointPath: serializer.fromJson<String>(json['endpointPath']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      retryCount: serializer.fromJson<int>(json['retryCount']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'actionType': serializer.toJson<String>(actionType),
      'httpMethod': serializer.toJson<String>(httpMethod),
      'endpointPath': serializer.toJson<String>(endpointPath),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'retryCount': serializer.toJson<int>(retryCount),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  PendingSyncAction copyWith(
          {int? id,
          String? actionType,
          String? httpMethod,
          String? endpointPath,
          String? payloadJson,
          int? retryCount,
          DateTime? createdAt}) =>
      PendingSyncAction(
        id: id ?? this.id,
        actionType: actionType ?? this.actionType,
        httpMethod: httpMethod ?? this.httpMethod,
        endpointPath: endpointPath ?? this.endpointPath,
        payloadJson: payloadJson ?? this.payloadJson,
        retryCount: retryCount ?? this.retryCount,
        createdAt: createdAt ?? this.createdAt,
      );
  PendingSyncAction copyWithCompanion(PendingSyncActionsCompanion data) {
    return PendingSyncAction(
      id: data.id.present ? data.id.value : this.id,
      actionType:
          data.actionType.present ? data.actionType.value : this.actionType,
      httpMethod:
          data.httpMethod.present ? data.httpMethod.value : this.httpMethod,
      endpointPath: data.endpointPath.present
          ? data.endpointPath.value
          : this.endpointPath,
      payloadJson:
          data.payloadJson.present ? data.payloadJson.value : this.payloadJson,
      retryCount:
          data.retryCount.present ? data.retryCount.value : this.retryCount,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PendingSyncAction(')
          ..write('id: $id, ')
          ..write('actionType: $actionType, ')
          ..write('httpMethod: $httpMethod, ')
          ..write('endpointPath: $endpointPath, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('retryCount: $retryCount, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, actionType, httpMethod, endpointPath,
      payloadJson, retryCount, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PendingSyncAction &&
          other.id == this.id &&
          other.actionType == this.actionType &&
          other.httpMethod == this.httpMethod &&
          other.endpointPath == this.endpointPath &&
          other.payloadJson == this.payloadJson &&
          other.retryCount == this.retryCount &&
          other.createdAt == this.createdAt);
}

class PendingSyncActionsCompanion extends UpdateCompanion<PendingSyncAction> {
  final Value<int> id;
  final Value<String> actionType;
  final Value<String> httpMethod;
  final Value<String> endpointPath;
  final Value<String> payloadJson;
  final Value<int> retryCount;
  final Value<DateTime> createdAt;
  const PendingSyncActionsCompanion({
    this.id = const Value.absent(),
    this.actionType = const Value.absent(),
    this.httpMethod = const Value.absent(),
    this.endpointPath = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.retryCount = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  PendingSyncActionsCompanion.insert({
    this.id = const Value.absent(),
    required String actionType,
    required String httpMethod,
    required String endpointPath,
    required String payloadJson,
    this.retryCount = const Value.absent(),
    required DateTime createdAt,
  })  : actionType = Value(actionType),
        httpMethod = Value(httpMethod),
        endpointPath = Value(endpointPath),
        payloadJson = Value(payloadJson),
        createdAt = Value(createdAt);
  static Insertable<PendingSyncAction> custom({
    Expression<int>? id,
    Expression<String>? actionType,
    Expression<String>? httpMethod,
    Expression<String>? endpointPath,
    Expression<String>? payloadJson,
    Expression<int>? retryCount,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (actionType != null) 'action_type': actionType,
      if (httpMethod != null) 'http_method': httpMethod,
      if (endpointPath != null) 'endpoint_path': endpointPath,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (retryCount != null) 'retry_count': retryCount,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  PendingSyncActionsCompanion copyWith(
      {Value<int>? id,
      Value<String>? actionType,
      Value<String>? httpMethod,
      Value<String>? endpointPath,
      Value<String>? payloadJson,
      Value<int>? retryCount,
      Value<DateTime>? createdAt}) {
    return PendingSyncActionsCompanion(
      id: id ?? this.id,
      actionType: actionType ?? this.actionType,
      httpMethod: httpMethod ?? this.httpMethod,
      endpointPath: endpointPath ?? this.endpointPath,
      payloadJson: payloadJson ?? this.payloadJson,
      retryCount: retryCount ?? this.retryCount,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (actionType.present) {
      map['action_type'] = Variable<String>(actionType.value);
    }
    if (httpMethod.present) {
      map['http_method'] = Variable<String>(httpMethod.value);
    }
    if (endpointPath.present) {
      map['endpoint_path'] = Variable<String>(endpointPath.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (retryCount.present) {
      map['retry_count'] = Variable<int>(retryCount.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PendingSyncActionsCompanion(')
          ..write('id: $id, ')
          ..write('actionType: $actionType, ')
          ..write('httpMethod: $httpMethod, ')
          ..write('endpointPath: $endpointPath, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('retryCount: $retryCount, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $CachedUserProfilesTable cachedUserProfiles =
      $CachedUserProfilesTable(this);
  late final $CachedCirclesTable cachedCircles = $CachedCirclesTable(this);
  late final $SafetyEventLogsTable safetyEventLogs =
      $SafetyEventLogsTable(this);
  late final $PendingSyncActionsTable pendingSyncActions =
      $PendingSyncActionsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities =>
      [cachedUserProfiles, cachedCircles, safetyEventLogs, pendingSyncActions];
}

typedef $$CachedUserProfilesTableCreateCompanionBuilder
    = CachedUserProfilesCompanion Function({
  required String id,
  required String email,
  required String fullName,
  Value<String?> phoneNumber,
  Value<String?> emergencyNote,
  Value<bool> profileCompleted,
  required DateTime syncedAt,
  Value<int> rowid,
});
typedef $$CachedUserProfilesTableUpdateCompanionBuilder
    = CachedUserProfilesCompanion Function({
  Value<String> id,
  Value<String> email,
  Value<String> fullName,
  Value<String?> phoneNumber,
  Value<String?> emergencyNote,
  Value<bool> profileCompleted,
  Value<DateTime> syncedAt,
  Value<int> rowid,
});

class $$CachedUserProfilesTableFilterComposer
    extends Composer<_$AppDatabase, $CachedUserProfilesTable> {
  $$CachedUserProfilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get email => $composableBuilder(
      column: $table.email, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fullName => $composableBuilder(
      column: $table.fullName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get phoneNumber => $composableBuilder(
      column: $table.phoneNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get emergencyNote => $composableBuilder(
      column: $table.emergencyNote, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get profileCompleted => $composableBuilder(
      column: $table.profileCompleted,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get syncedAt => $composableBuilder(
      column: $table.syncedAt, builder: (column) => ColumnFilters(column));
}

class $$CachedUserProfilesTableOrderingComposer
    extends Composer<_$AppDatabase, $CachedUserProfilesTable> {
  $$CachedUserProfilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get email => $composableBuilder(
      column: $table.email, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fullName => $composableBuilder(
      column: $table.fullName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get phoneNumber => $composableBuilder(
      column: $table.phoneNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get emergencyNote => $composableBuilder(
      column: $table.emergencyNote,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get profileCompleted => $composableBuilder(
      column: $table.profileCompleted,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get syncedAt => $composableBuilder(
      column: $table.syncedAt, builder: (column) => ColumnOrderings(column));
}

class $$CachedUserProfilesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CachedUserProfilesTable> {
  $$CachedUserProfilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get email =>
      $composableBuilder(column: $table.email, builder: (column) => column);

  GeneratedColumn<String> get fullName =>
      $composableBuilder(column: $table.fullName, builder: (column) => column);

  GeneratedColumn<String> get phoneNumber => $composableBuilder(
      column: $table.phoneNumber, builder: (column) => column);

  GeneratedColumn<String> get emergencyNote => $composableBuilder(
      column: $table.emergencyNote, builder: (column) => column);

  GeneratedColumn<bool> get profileCompleted => $composableBuilder(
      column: $table.profileCompleted, builder: (column) => column);

  GeneratedColumn<DateTime> get syncedAt =>
      $composableBuilder(column: $table.syncedAt, builder: (column) => column);
}

class $$CachedUserProfilesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CachedUserProfilesTable,
    CachedUserProfile,
    $$CachedUserProfilesTableFilterComposer,
    $$CachedUserProfilesTableOrderingComposer,
    $$CachedUserProfilesTableAnnotationComposer,
    $$CachedUserProfilesTableCreateCompanionBuilder,
    $$CachedUserProfilesTableUpdateCompanionBuilder,
    (
      CachedUserProfile,
      BaseReferences<_$AppDatabase, $CachedUserProfilesTable, CachedUserProfile>
    ),
    CachedUserProfile,
    PrefetchHooks Function()> {
  $$CachedUserProfilesTableTableManager(
      _$AppDatabase db, $CachedUserProfilesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CachedUserProfilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CachedUserProfilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CachedUserProfilesTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> email = const Value.absent(),
            Value<String> fullName = const Value.absent(),
            Value<String?> phoneNumber = const Value.absent(),
            Value<String?> emergencyNote = const Value.absent(),
            Value<bool> profileCompleted = const Value.absent(),
            Value<DateTime> syncedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CachedUserProfilesCompanion(
            id: id,
            email: email,
            fullName: fullName,
            phoneNumber: phoneNumber,
            emergencyNote: emergencyNote,
            profileCompleted: profileCompleted,
            syncedAt: syncedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String email,
            required String fullName,
            Value<String?> phoneNumber = const Value.absent(),
            Value<String?> emergencyNote = const Value.absent(),
            Value<bool> profileCompleted = const Value.absent(),
            required DateTime syncedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CachedUserProfilesCompanion.insert(
            id: id,
            email: email,
            fullName: fullName,
            phoneNumber: phoneNumber,
            emergencyNote: emergencyNote,
            profileCompleted: profileCompleted,
            syncedAt: syncedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$CachedUserProfilesTable, CachedUserProfile>(
                        table),
                    BaseReferences<_$AppDatabase, $CachedUserProfilesTable,
                        CachedUserProfile>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CachedUserProfilesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CachedUserProfilesTable,
    CachedUserProfile,
    $$CachedUserProfilesTableFilterComposer,
    $$CachedUserProfilesTableOrderingComposer,
    $$CachedUserProfilesTableAnnotationComposer,
    $$CachedUserProfilesTableCreateCompanionBuilder,
    $$CachedUserProfilesTableUpdateCompanionBuilder,
    (
      CachedUserProfile,
      BaseReferences<_$AppDatabase, $CachedUserProfilesTable, CachedUserProfile>
    ),
    CachedUserProfile,
    PrefetchHooks Function()>;
typedef $$CachedCirclesTableCreateCompanionBuilder = CachedCirclesCompanion
    Function({
  required String id,
  required String ownerId,
  required String name,
  Value<String?> description,
  required String myRole,
  required String myStatus,
  Value<int> keyVersion,
  Value<String?> inviteCode,
  Value<DateTime?> inviteExpiresAt,
  Value<int> activeMemberCount,
  Value<int> pendingMemberCount,
  required DateTime createdAt,
  required DateTime syncedAt,
  Value<int> rowid,
});
typedef $$CachedCirclesTableUpdateCompanionBuilder = CachedCirclesCompanion
    Function({
  Value<String> id,
  Value<String> ownerId,
  Value<String> name,
  Value<String?> description,
  Value<String> myRole,
  Value<String> myStatus,
  Value<int> keyVersion,
  Value<String?> inviteCode,
  Value<DateTime?> inviteExpiresAt,
  Value<int> activeMemberCount,
  Value<int> pendingMemberCount,
  Value<DateTime> createdAt,
  Value<DateTime> syncedAt,
  Value<int> rowid,
});

class $$CachedCirclesTableFilterComposer
    extends Composer<_$AppDatabase, $CachedCirclesTable> {
  $$CachedCirclesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get ownerId => $composableBuilder(
      column: $table.ownerId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get myRole => $composableBuilder(
      column: $table.myRole, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get myStatus => $composableBuilder(
      column: $table.myStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get keyVersion => $composableBuilder(
      column: $table.keyVersion, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get inviteCode => $composableBuilder(
      column: $table.inviteCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get inviteExpiresAt => $composableBuilder(
      column: $table.inviteExpiresAt,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get activeMemberCount => $composableBuilder(
      column: $table.activeMemberCount,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get pendingMemberCount => $composableBuilder(
      column: $table.pendingMemberCount,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get syncedAt => $composableBuilder(
      column: $table.syncedAt, builder: (column) => ColumnFilters(column));
}

class $$CachedCirclesTableOrderingComposer
    extends Composer<_$AppDatabase, $CachedCirclesTable> {
  $$CachedCirclesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get ownerId => $composableBuilder(
      column: $table.ownerId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get myRole => $composableBuilder(
      column: $table.myRole, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get myStatus => $composableBuilder(
      column: $table.myStatus, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get keyVersion => $composableBuilder(
      column: $table.keyVersion, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get inviteCode => $composableBuilder(
      column: $table.inviteCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get inviteExpiresAt => $composableBuilder(
      column: $table.inviteExpiresAt,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get activeMemberCount => $composableBuilder(
      column: $table.activeMemberCount,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get pendingMemberCount => $composableBuilder(
      column: $table.pendingMemberCount,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get syncedAt => $composableBuilder(
      column: $table.syncedAt, builder: (column) => ColumnOrderings(column));
}

class $$CachedCirclesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CachedCirclesTable> {
  $$CachedCirclesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get ownerId =>
      $composableBuilder(column: $table.ownerId, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(
      column: $table.description, builder: (column) => column);

  GeneratedColumn<String> get myRole =>
      $composableBuilder(column: $table.myRole, builder: (column) => column);

  GeneratedColumn<String> get myStatus =>
      $composableBuilder(column: $table.myStatus, builder: (column) => column);

  GeneratedColumn<int> get keyVersion => $composableBuilder(
      column: $table.keyVersion, builder: (column) => column);

  GeneratedColumn<String> get inviteCode => $composableBuilder(
      column: $table.inviteCode, builder: (column) => column);

  GeneratedColumn<DateTime> get inviteExpiresAt => $composableBuilder(
      column: $table.inviteExpiresAt, builder: (column) => column);

  GeneratedColumn<int> get activeMemberCount => $composableBuilder(
      column: $table.activeMemberCount, builder: (column) => column);

  GeneratedColumn<int> get pendingMemberCount => $composableBuilder(
      column: $table.pendingMemberCount, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get syncedAt =>
      $composableBuilder(column: $table.syncedAt, builder: (column) => column);
}

class $$CachedCirclesTableTableManager extends RootTableManager<
    _$AppDatabase,
    $CachedCirclesTable,
    CachedCircle,
    $$CachedCirclesTableFilterComposer,
    $$CachedCirclesTableOrderingComposer,
    $$CachedCirclesTableAnnotationComposer,
    $$CachedCirclesTableCreateCompanionBuilder,
    $$CachedCirclesTableUpdateCompanionBuilder,
    (
      CachedCircle,
      BaseReferences<_$AppDatabase, $CachedCirclesTable, CachedCircle>
    ),
    CachedCircle,
    PrefetchHooks Function()> {
  $$CachedCirclesTableTableManager(_$AppDatabase db, $CachedCirclesTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CachedCirclesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CachedCirclesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CachedCirclesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> ownerId = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String?> description = const Value.absent(),
            Value<String> myRole = const Value.absent(),
            Value<String> myStatus = const Value.absent(),
            Value<int> keyVersion = const Value.absent(),
            Value<String?> inviteCode = const Value.absent(),
            Value<DateTime?> inviteExpiresAt = const Value.absent(),
            Value<int> activeMemberCount = const Value.absent(),
            Value<int> pendingMemberCount = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
            Value<DateTime> syncedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              CachedCirclesCompanion(
            id: id,
            ownerId: ownerId,
            name: name,
            description: description,
            myRole: myRole,
            myStatus: myStatus,
            keyVersion: keyVersion,
            inviteCode: inviteCode,
            inviteExpiresAt: inviteExpiresAt,
            activeMemberCount: activeMemberCount,
            pendingMemberCount: pendingMemberCount,
            createdAt: createdAt,
            syncedAt: syncedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String ownerId,
            required String name,
            Value<String?> description = const Value.absent(),
            required String myRole,
            required String myStatus,
            Value<int> keyVersion = const Value.absent(),
            Value<String?> inviteCode = const Value.absent(),
            Value<DateTime?> inviteExpiresAt = const Value.absent(),
            Value<int> activeMemberCount = const Value.absent(),
            Value<int> pendingMemberCount = const Value.absent(),
            required DateTime createdAt,
            required DateTime syncedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              CachedCirclesCompanion.insert(
            id: id,
            ownerId: ownerId,
            name: name,
            description: description,
            myRole: myRole,
            myStatus: myStatus,
            keyVersion: keyVersion,
            inviteCode: inviteCode,
            inviteExpiresAt: inviteExpiresAt,
            activeMemberCount: activeMemberCount,
            pendingMemberCount: pendingMemberCount,
            createdAt: createdAt,
            syncedAt: syncedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$CachedCirclesTable, CachedCircle>(table),
                    BaseReferences<_$AppDatabase, $CachedCirclesTable,
                        CachedCircle>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$CachedCirclesTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $CachedCirclesTable,
    CachedCircle,
    $$CachedCirclesTableFilterComposer,
    $$CachedCirclesTableOrderingComposer,
    $$CachedCirclesTableAnnotationComposer,
    $$CachedCirclesTableCreateCompanionBuilder,
    $$CachedCirclesTableUpdateCompanionBuilder,
    (
      CachedCircle,
      BaseReferences<_$AppDatabase, $CachedCirclesTable, CachedCircle>
    ),
    CachedCircle,
    PrefetchHooks Function()>;
typedef $$SafetyEventLogsTableCreateCompanionBuilder = SafetyEventLogsCompanion
    Function({
  Value<int> id,
  required String eventType,
  required String statusCode,
  required String detail,
  required DateTime createdAt,
});
typedef $$SafetyEventLogsTableUpdateCompanionBuilder = SafetyEventLogsCompanion
    Function({
  Value<int> id,
  Value<String> eventType,
  Value<String> statusCode,
  Value<String> detail,
  Value<DateTime> createdAt,
});

class $$SafetyEventLogsTableFilterComposer
    extends Composer<_$AppDatabase, $SafetyEventLogsTable> {
  $$SafetyEventLogsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get eventType => $composableBuilder(
      column: $table.eventType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get statusCode => $composableBuilder(
      column: $table.statusCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get detail => $composableBuilder(
      column: $table.detail, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$SafetyEventLogsTableOrderingComposer
    extends Composer<_$AppDatabase, $SafetyEventLogsTable> {
  $$SafetyEventLogsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get eventType => $composableBuilder(
      column: $table.eventType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get statusCode => $composableBuilder(
      column: $table.statusCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get detail => $composableBuilder(
      column: $table.detail, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$SafetyEventLogsTableAnnotationComposer
    extends Composer<_$AppDatabase, $SafetyEventLogsTable> {
  $$SafetyEventLogsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get eventType =>
      $composableBuilder(column: $table.eventType, builder: (column) => column);

  GeneratedColumn<String> get statusCode => $composableBuilder(
      column: $table.statusCode, builder: (column) => column);

  GeneratedColumn<String> get detail =>
      $composableBuilder(column: $table.detail, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$SafetyEventLogsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $SafetyEventLogsTable,
    SafetyEventLog,
    $$SafetyEventLogsTableFilterComposer,
    $$SafetyEventLogsTableOrderingComposer,
    $$SafetyEventLogsTableAnnotationComposer,
    $$SafetyEventLogsTableCreateCompanionBuilder,
    $$SafetyEventLogsTableUpdateCompanionBuilder,
    (
      SafetyEventLog,
      BaseReferences<_$AppDatabase, $SafetyEventLogsTable, SafetyEventLog>
    ),
    SafetyEventLog,
    PrefetchHooks Function()> {
  $$SafetyEventLogsTableTableManager(
      _$AppDatabase db, $SafetyEventLogsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SafetyEventLogsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SafetyEventLogsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SafetyEventLogsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> eventType = const Value.absent(),
            Value<String> statusCode = const Value.absent(),
            Value<String> detail = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
          }) =>
              SafetyEventLogsCompanion(
            id: id,
            eventType: eventType,
            statusCode: statusCode,
            detail: detail,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String eventType,
            required String statusCode,
            required String detail,
            required DateTime createdAt,
          }) =>
              SafetyEventLogsCompanion.insert(
            id: id,
            eventType: eventType,
            statusCode: statusCode,
            detail: detail,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$SafetyEventLogsTable, SafetyEventLog>(table),
                    BaseReferences<_$AppDatabase, $SafetyEventLogsTable,
                        SafetyEventLog>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$SafetyEventLogsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $SafetyEventLogsTable,
    SafetyEventLog,
    $$SafetyEventLogsTableFilterComposer,
    $$SafetyEventLogsTableOrderingComposer,
    $$SafetyEventLogsTableAnnotationComposer,
    $$SafetyEventLogsTableCreateCompanionBuilder,
    $$SafetyEventLogsTableUpdateCompanionBuilder,
    (
      SafetyEventLog,
      BaseReferences<_$AppDatabase, $SafetyEventLogsTable, SafetyEventLog>
    ),
    SafetyEventLog,
    PrefetchHooks Function()>;
typedef $$PendingSyncActionsTableCreateCompanionBuilder
    = PendingSyncActionsCompanion Function({
  Value<int> id,
  required String actionType,
  required String httpMethod,
  required String endpointPath,
  required String payloadJson,
  Value<int> retryCount,
  required DateTime createdAt,
});
typedef $$PendingSyncActionsTableUpdateCompanionBuilder
    = PendingSyncActionsCompanion Function({
  Value<int> id,
  Value<String> actionType,
  Value<String> httpMethod,
  Value<String> endpointPath,
  Value<String> payloadJson,
  Value<int> retryCount,
  Value<DateTime> createdAt,
});

class $$PendingSyncActionsTableFilterComposer
    extends Composer<_$AppDatabase, $PendingSyncActionsTable> {
  $$PendingSyncActionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get actionType => $composableBuilder(
      column: $table.actionType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get httpMethod => $composableBuilder(
      column: $table.httpMethod, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get endpointPath => $composableBuilder(
      column: $table.endpointPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get retryCount => $composableBuilder(
      column: $table.retryCount, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$PendingSyncActionsTableOrderingComposer
    extends Composer<_$AppDatabase, $PendingSyncActionsTable> {
  $$PendingSyncActionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get actionType => $composableBuilder(
      column: $table.actionType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get httpMethod => $composableBuilder(
      column: $table.httpMethod, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get endpointPath => $composableBuilder(
      column: $table.endpointPath,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get retryCount => $composableBuilder(
      column: $table.retryCount, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
      column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$PendingSyncActionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $PendingSyncActionsTable> {
  $$PendingSyncActionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get actionType => $composableBuilder(
      column: $table.actionType, builder: (column) => column);

  GeneratedColumn<String> get httpMethod => $composableBuilder(
      column: $table.httpMethod, builder: (column) => column);

  GeneratedColumn<String> get endpointPath => $composableBuilder(
      column: $table.endpointPath, builder: (column) => column);

  GeneratedColumn<String> get payloadJson => $composableBuilder(
      column: $table.payloadJson, builder: (column) => column);

  GeneratedColumn<int> get retryCount => $composableBuilder(
      column: $table.retryCount, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$PendingSyncActionsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $PendingSyncActionsTable,
    PendingSyncAction,
    $$PendingSyncActionsTableFilterComposer,
    $$PendingSyncActionsTableOrderingComposer,
    $$PendingSyncActionsTableAnnotationComposer,
    $$PendingSyncActionsTableCreateCompanionBuilder,
    $$PendingSyncActionsTableUpdateCompanionBuilder,
    (
      PendingSyncAction,
      BaseReferences<_$AppDatabase, $PendingSyncActionsTable, PendingSyncAction>
    ),
    PendingSyncAction,
    PrefetchHooks Function()> {
  $$PendingSyncActionsTableTableManager(
      _$AppDatabase db, $PendingSyncActionsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PendingSyncActionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PendingSyncActionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PendingSyncActionsTableAnnotationComposer(
                  $db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> actionType = const Value.absent(),
            Value<String> httpMethod = const Value.absent(),
            Value<String> endpointPath = const Value.absent(),
            Value<String> payloadJson = const Value.absent(),
            Value<int> retryCount = const Value.absent(),
            Value<DateTime> createdAt = const Value.absent(),
          }) =>
              PendingSyncActionsCompanion(
            id: id,
            actionType: actionType,
            httpMethod: httpMethod,
            endpointPath: endpointPath,
            payloadJson: payloadJson,
            retryCount: retryCount,
            createdAt: createdAt,
          ),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String actionType,
            required String httpMethod,
            required String endpointPath,
            required String payloadJson,
            Value<int> retryCount = const Value.absent(),
            required DateTime createdAt,
          }) =>
              PendingSyncActionsCompanion.insert(
            id: id,
            actionType: actionType,
            httpMethod: httpMethod,
            endpointPath: endpointPath,
            payloadJson: payloadJson,
            retryCount: retryCount,
            createdAt: createdAt,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$PendingSyncActionsTable, PendingSyncAction>(
                        table),
                    BaseReferences<_$AppDatabase, $PendingSyncActionsTable,
                        PendingSyncAction>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$PendingSyncActionsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $PendingSyncActionsTable,
    PendingSyncAction,
    $$PendingSyncActionsTableFilterComposer,
    $$PendingSyncActionsTableOrderingComposer,
    $$PendingSyncActionsTableAnnotationComposer,
    $$PendingSyncActionsTableCreateCompanionBuilder,
    $$PendingSyncActionsTableUpdateCompanionBuilder,
    (
      PendingSyncAction,
      BaseReferences<_$AppDatabase, $PendingSyncActionsTable, PendingSyncAction>
    ),
    PendingSyncAction,
    PrefetchHooks Function()>;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$CachedUserProfilesTableTableManager get cachedUserProfiles =>
      $$CachedUserProfilesTableTableManager(_db, _db.cachedUserProfiles);
  $$CachedCirclesTableTableManager get cachedCircles =>
      $$CachedCirclesTableTableManager(_db, _db.cachedCircles);
  $$SafetyEventLogsTableTableManager get safetyEventLogs =>
      $$SafetyEventLogsTableTableManager(_db, _db.safetyEventLogs);
  $$PendingSyncActionsTableTableManager get pendingSyncActions =>
      $$PendingSyncActionsTableTableManager(_db, _db.pendingSyncActions);
}
