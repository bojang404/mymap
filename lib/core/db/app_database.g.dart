// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $HousePinsTable extends HousePins
    with TableInfo<$HousePinsTable, HousePin> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HousePinsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _versionMeta =
      const VerificationMeta('version');
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
      'version', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(1));
  static const VerificationMeta _houseNoMeta =
      const VerificationMeta('houseNo');
  @override
  late final GeneratedColumn<String> houseNo = GeneratedColumn<String>(
      'house_no', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _mooMeta = const VerificationMeta('moo');
  @override
  late final GeneratedColumn<String> moo = GeneratedColumn<String>(
      'moo', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _roadOrSoiMeta =
      const VerificationMeta('roadOrSoi');
  @override
  late final GeneratedColumn<String> roadOrSoi = GeneratedColumn<String>(
      'road_or_soi', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _subdistrictMeta =
      const VerificationMeta('subdistrict');
  @override
  late final GeneratedColumn<String> subdistrict = GeneratedColumn<String>(
      'subdistrict', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _districtMeta =
      const VerificationMeta('district');
  @override
  late final GeneratedColumn<String> district = GeneratedColumn<String>(
      'district', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _provinceMeta =
      const VerificationMeta('province');
  @override
  late final GeneratedColumn<String> province = GeneratedColumn<String>(
      'province', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('ขอนแก่น'));
  static const VerificationMeta _zoneCodeMeta =
      const VerificationMeta('zoneCode');
  @override
  late final GeneratedColumn<String> zoneCode = GeneratedColumn<String>(
      'zone_code', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _refCodeMeta =
      const VerificationMeta('refCode');
  @override
  late final GeneratedColumn<String> refCode = GeneratedColumn<String>(
      'ref_code', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _latMeta = const VerificationMeta('lat');
  @override
  late final GeneratedColumn<double> lat = GeneratedColumn<double>(
      'lat', aliasedName, false,
      type: DriftSqlType.double, requiredDuringInsert: true);
  static const VerificationMeta _lngMeta = const VerificationMeta('lng');
  @override
  late final GeneratedColumn<double> lng = GeneratedColumn<double>(
      'lng', aliasedName, false,
      type: DriftSqlType.double, requiredDuringInsert: true);
  static const VerificationMeta _gpsAccuracyMeta =
      const VerificationMeta('gpsAccuracy');
  @override
  late final GeneratedColumn<double> gpsAccuracy = GeneratedColumn<double>(
      'gps_accuracy', aliasedName, true,
      type: DriftSqlType.double, requiredDuringInsert: false);
  static const VerificationMeta _visitStatusMeta =
      const VerificationMeta('visitStatus');
  @override
  late final GeneratedColumn<String> visitStatus = GeneratedColumn<String>(
      'visit_status', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('PENDING_VISIT'));
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
      'note', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _photoPathMeta =
      const VerificationMeta('photoPath');
  @override
  late final GeneratedColumn<String> photoPath = GeneratedColumn<String>(
      'photo_path', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _photoDriveIdMeta =
      const VerificationMeta('photoDriveId');
  @override
  late final GeneratedColumn<String> photoDriveId = GeneratedColumn<String>(
      'photo_drive_id', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _assigneeMeta =
      const VerificationMeta('assignee');
  @override
  late final GeneratedColumn<String> assignee = GeneratedColumn<String>(
      'assignee', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _recipientNameMeta =
      const VerificationMeta('recipientName');
  @override
  late final GeneratedColumn<String> recipientName = GeneratedColumn<String>(
      'recipient_name', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _recipientRoleMeta =
      const VerificationMeta('recipientRole');
  @override
  late final GeneratedColumn<String> recipientRole = GeneratedColumn<String>(
      'recipient_role', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _syncStatusMeta =
      const VerificationMeta('syncStatus');
  @override
  late final GeneratedColumn<String> syncStatus = GeneratedColumn<String>(
      'sync_status', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('PENDING'));
  static const VerificationMeta _deletedAtMeta =
      const VerificationMeta('deletedAt');
  @override
  late final GeneratedColumn<DateTime> deletedAt = GeneratedColumn<DateTime>(
      'deleted_at', aliasedName, true,
      type: DriftSqlType.dateTime, requiredDuringInsert: false);
  static const VerificationMeta _updatedAtMeta =
      const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
      'updated_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [
        id,
        version,
        houseNo,
        moo,
        roadOrSoi,
        subdistrict,
        district,
        province,
        zoneCode,
        refCode,
        lat,
        lng,
        gpsAccuracy,
        visitStatus,
        note,
        photoPath,
        photoDriveId,
        assignee,
        recipientName,
        recipientRole,
        syncStatus,
        deletedAt,
        updatedAt
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'house_pins';
  @override
  VerificationContext validateIntegrity(Insertable<HousePin> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('version')) {
      context.handle(_versionMeta,
          version.isAcceptableOrUnknown(data['version']!, _versionMeta));
    }
    if (data.containsKey('house_no')) {
      context.handle(_houseNoMeta,
          houseNo.isAcceptableOrUnknown(data['house_no']!, _houseNoMeta));
    } else if (isInserting) {
      context.missing(_houseNoMeta);
    }
    if (data.containsKey('moo')) {
      context.handle(
          _mooMeta, moo.isAcceptableOrUnknown(data['moo']!, _mooMeta));
    }
    if (data.containsKey('road_or_soi')) {
      context.handle(
          _roadOrSoiMeta,
          roadOrSoi.isAcceptableOrUnknown(
              data['road_or_soi']!, _roadOrSoiMeta));
    }
    if (data.containsKey('subdistrict')) {
      context.handle(
          _subdistrictMeta,
          subdistrict.isAcceptableOrUnknown(
              data['subdistrict']!, _subdistrictMeta));
    }
    if (data.containsKey('district')) {
      context.handle(_districtMeta,
          district.isAcceptableOrUnknown(data['district']!, _districtMeta));
    }
    if (data.containsKey('province')) {
      context.handle(_provinceMeta,
          province.isAcceptableOrUnknown(data['province']!, _provinceMeta));
    }
    if (data.containsKey('zone_code')) {
      context.handle(_zoneCodeMeta,
          zoneCode.isAcceptableOrUnknown(data['zone_code']!, _zoneCodeMeta));
    }
    if (data.containsKey('ref_code')) {
      context.handle(_refCodeMeta,
          refCode.isAcceptableOrUnknown(data['ref_code']!, _refCodeMeta));
    }
    if (data.containsKey('lat')) {
      context.handle(
          _latMeta, lat.isAcceptableOrUnknown(data['lat']!, _latMeta));
    } else if (isInserting) {
      context.missing(_latMeta);
    }
    if (data.containsKey('lng')) {
      context.handle(
          _lngMeta, lng.isAcceptableOrUnknown(data['lng']!, _lngMeta));
    } else if (isInserting) {
      context.missing(_lngMeta);
    }
    if (data.containsKey('gps_accuracy')) {
      context.handle(
          _gpsAccuracyMeta,
          gpsAccuracy.isAcceptableOrUnknown(
              data['gps_accuracy']!, _gpsAccuracyMeta));
    }
    if (data.containsKey('visit_status')) {
      context.handle(
          _visitStatusMeta,
          visitStatus.isAcceptableOrUnknown(
              data['visit_status']!, _visitStatusMeta));
    }
    if (data.containsKey('note')) {
      context.handle(
          _noteMeta, note.isAcceptableOrUnknown(data['note']!, _noteMeta));
    }
    if (data.containsKey('photo_path')) {
      context.handle(_photoPathMeta,
          photoPath.isAcceptableOrUnknown(data['photo_path']!, _photoPathMeta));
    }
    if (data.containsKey('photo_drive_id')) {
      context.handle(
          _photoDriveIdMeta,
          photoDriveId.isAcceptableOrUnknown(
              data['photo_drive_id']!, _photoDriveIdMeta));
    }
    if (data.containsKey('assignee')) {
      context.handle(_assigneeMeta,
          assignee.isAcceptableOrUnknown(data['assignee']!, _assigneeMeta));
    }
    if (data.containsKey('recipient_name')) {
      context.handle(
          _recipientNameMeta,
          recipientName.isAcceptableOrUnknown(
              data['recipient_name']!, _recipientNameMeta));
    }
    if (data.containsKey('recipient_role')) {
      context.handle(
          _recipientRoleMeta,
          recipientRole.isAcceptableOrUnknown(
              data['recipient_role']!, _recipientRoleMeta));
    }
    if (data.containsKey('sync_status')) {
      context.handle(
          _syncStatusMeta,
          syncStatus.isAcceptableOrUnknown(
              data['sync_status']!, _syncStatusMeta));
    }
    if (data.containsKey('deleted_at')) {
      context.handle(_deletedAtMeta,
          deletedAt.isAcceptableOrUnknown(data['deleted_at']!, _deletedAtMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta,
          updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  HousePin map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HousePin(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      version: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}version'])!,
      houseNo: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}house_no'])!,
      moo: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}moo'])!,
      roadOrSoi: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}road_or_soi'])!,
      subdistrict: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}subdistrict'])!,
      district: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}district'])!,
      province: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}province'])!,
      zoneCode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}zone_code']),
      refCode: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}ref_code']),
      lat: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}lat'])!,
      lng: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}lng'])!,
      gpsAccuracy: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}gps_accuracy']),
      visitStatus: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}visit_status'])!,
      note: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}note'])!,
      photoPath: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}photo_path']),
      photoDriveId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}photo_drive_id']),
      assignee: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}assignee'])!,
      recipientName: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}recipient_name'])!,
      recipientRole: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}recipient_role'])!,
      syncStatus: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}sync_status'])!,
      deletedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}deleted_at']),
      updatedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $HousePinsTable createAlias(String alias) {
    return $HousePinsTable(attachedDatabase, alias);
  }
}

class HousePin extends DataClass implements Insertable<HousePin> {
  final String id;
  final int version;
  final String houseNo;
  final String moo;
  final String roadOrSoi;
  final String subdistrict;
  final String district;
  final String province;
  final String? zoneCode;
  final String? refCode;
  final double lat;
  final double lng;
  final double? gpsAccuracy;
  final String visitStatus;
  final String note;
  final String? photoPath;
  final String? photoDriveId;
  final String assignee;
  final String recipientName;
  final String recipientRole;
  final String syncStatus;
  final DateTime? deletedAt;
  final DateTime updatedAt;
  const HousePin(
      {required this.id,
      required this.version,
      required this.houseNo,
      required this.moo,
      required this.roadOrSoi,
      required this.subdistrict,
      required this.district,
      required this.province,
      this.zoneCode,
      this.refCode,
      required this.lat,
      required this.lng,
      this.gpsAccuracy,
      required this.visitStatus,
      required this.note,
      this.photoPath,
      this.photoDriveId,
      required this.assignee,
      required this.recipientName,
      required this.recipientRole,
      required this.syncStatus,
      this.deletedAt,
      required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['version'] = Variable<int>(version);
    map['house_no'] = Variable<String>(houseNo);
    map['moo'] = Variable<String>(moo);
    map['road_or_soi'] = Variable<String>(roadOrSoi);
    map['subdistrict'] = Variable<String>(subdistrict);
    map['district'] = Variable<String>(district);
    map['province'] = Variable<String>(province);
    if (!nullToAbsent || zoneCode != null) {
      map['zone_code'] = Variable<String>(zoneCode);
    }
    if (!nullToAbsent || refCode != null) {
      map['ref_code'] = Variable<String>(refCode);
    }
    map['lat'] = Variable<double>(lat);
    map['lng'] = Variable<double>(lng);
    if (!nullToAbsent || gpsAccuracy != null) {
      map['gps_accuracy'] = Variable<double>(gpsAccuracy);
    }
    map['visit_status'] = Variable<String>(visitStatus);
    map['note'] = Variable<String>(note);
    if (!nullToAbsent || photoPath != null) {
      map['photo_path'] = Variable<String>(photoPath);
    }
    if (!nullToAbsent || photoDriveId != null) {
      map['photo_drive_id'] = Variable<String>(photoDriveId);
    }
    map['assignee'] = Variable<String>(assignee);
    map['recipient_name'] = Variable<String>(recipientName);
    map['recipient_role'] = Variable<String>(recipientRole);
    map['sync_status'] = Variable<String>(syncStatus);
    if (!nullToAbsent || deletedAt != null) {
      map['deleted_at'] = Variable<DateTime>(deletedAt);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  HousePinsCompanion toCompanion(bool nullToAbsent) {
    return HousePinsCompanion(
      id: Value(id),
      version: Value(version),
      houseNo: Value(houseNo),
      moo: Value(moo),
      roadOrSoi: Value(roadOrSoi),
      subdistrict: Value(subdistrict),
      district: Value(district),
      province: Value(province),
      zoneCode: zoneCode == null && nullToAbsent
          ? const Value.absent()
          : Value(zoneCode),
      refCode: refCode == null && nullToAbsent
          ? const Value.absent()
          : Value(refCode),
      lat: Value(lat),
      lng: Value(lng),
      gpsAccuracy: gpsAccuracy == null && nullToAbsent
          ? const Value.absent()
          : Value(gpsAccuracy),
      visitStatus: Value(visitStatus),
      note: Value(note),
      photoPath: photoPath == null && nullToAbsent
          ? const Value.absent()
          : Value(photoPath),
      photoDriveId: photoDriveId == null && nullToAbsent
          ? const Value.absent()
          : Value(photoDriveId),
      assignee: Value(assignee),
      recipientName: Value(recipientName),
      recipientRole: Value(recipientRole),
      syncStatus: Value(syncStatus),
      deletedAt: deletedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(deletedAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory HousePin.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HousePin(
      id: serializer.fromJson<String>(json['id']),
      version: serializer.fromJson<int>(json['version']),
      houseNo: serializer.fromJson<String>(json['houseNo']),
      moo: serializer.fromJson<String>(json['moo']),
      roadOrSoi: serializer.fromJson<String>(json['roadOrSoi']),
      subdistrict: serializer.fromJson<String>(json['subdistrict']),
      district: serializer.fromJson<String>(json['district']),
      province: serializer.fromJson<String>(json['province']),
      zoneCode: serializer.fromJson<String?>(json['zoneCode']),
      refCode: serializer.fromJson<String?>(json['refCode']),
      lat: serializer.fromJson<double>(json['lat']),
      lng: serializer.fromJson<double>(json['lng']),
      gpsAccuracy: serializer.fromJson<double?>(json['gpsAccuracy']),
      visitStatus: serializer.fromJson<String>(json['visitStatus']),
      note: serializer.fromJson<String>(json['note']),
      photoPath: serializer.fromJson<String?>(json['photoPath']),
      photoDriveId: serializer.fromJson<String?>(json['photoDriveId']),
      assignee: serializer.fromJson<String>(json['assignee']),
      recipientName: serializer.fromJson<String>(json['recipientName']),
      recipientRole: serializer.fromJson<String>(json['recipientRole']),
      syncStatus: serializer.fromJson<String>(json['syncStatus']),
      deletedAt: serializer.fromJson<DateTime?>(json['deletedAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'version': serializer.toJson<int>(version),
      'houseNo': serializer.toJson<String>(houseNo),
      'moo': serializer.toJson<String>(moo),
      'roadOrSoi': serializer.toJson<String>(roadOrSoi),
      'subdistrict': serializer.toJson<String>(subdistrict),
      'district': serializer.toJson<String>(district),
      'province': serializer.toJson<String>(province),
      'zoneCode': serializer.toJson<String?>(zoneCode),
      'refCode': serializer.toJson<String?>(refCode),
      'lat': serializer.toJson<double>(lat),
      'lng': serializer.toJson<double>(lng),
      'gpsAccuracy': serializer.toJson<double?>(gpsAccuracy),
      'visitStatus': serializer.toJson<String>(visitStatus),
      'note': serializer.toJson<String>(note),
      'photoPath': serializer.toJson<String?>(photoPath),
      'photoDriveId': serializer.toJson<String?>(photoDriveId),
      'assignee': serializer.toJson<String>(assignee),
      'recipientName': serializer.toJson<String>(recipientName),
      'recipientRole': serializer.toJson<String>(recipientRole),
      'syncStatus': serializer.toJson<String>(syncStatus),
      'deletedAt': serializer.toJson<DateTime?>(deletedAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  HousePin copyWith(
          {String? id,
          int? version,
          String? houseNo,
          String? moo,
          String? roadOrSoi,
          String? subdistrict,
          String? district,
          String? province,
          Value<String?> zoneCode = const Value.absent(),
          Value<String?> refCode = const Value.absent(),
          double? lat,
          double? lng,
          Value<double?> gpsAccuracy = const Value.absent(),
          String? visitStatus,
          String? note,
          Value<String?> photoPath = const Value.absent(),
          Value<String?> photoDriveId = const Value.absent(),
          String? assignee,
          String? recipientName,
          String? recipientRole,
          String? syncStatus,
          Value<DateTime?> deletedAt = const Value.absent(),
          DateTime? updatedAt}) =>
      HousePin(
        id: id ?? this.id,
        version: version ?? this.version,
        houseNo: houseNo ?? this.houseNo,
        moo: moo ?? this.moo,
        roadOrSoi: roadOrSoi ?? this.roadOrSoi,
        subdistrict: subdistrict ?? this.subdistrict,
        district: district ?? this.district,
        province: province ?? this.province,
        zoneCode: zoneCode.present ? zoneCode.value : this.zoneCode,
        refCode: refCode.present ? refCode.value : this.refCode,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        gpsAccuracy: gpsAccuracy.present ? gpsAccuracy.value : this.gpsAccuracy,
        visitStatus: visitStatus ?? this.visitStatus,
        note: note ?? this.note,
        photoPath: photoPath.present ? photoPath.value : this.photoPath,
        photoDriveId:
            photoDriveId.present ? photoDriveId.value : this.photoDriveId,
        assignee: assignee ?? this.assignee,
        recipientName: recipientName ?? this.recipientName,
        recipientRole: recipientRole ?? this.recipientRole,
        syncStatus: syncStatus ?? this.syncStatus,
        deletedAt: deletedAt.present ? deletedAt.value : this.deletedAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  HousePin copyWithCompanion(HousePinsCompanion data) {
    return HousePin(
      id: data.id.present ? data.id.value : this.id,
      version: data.version.present ? data.version.value : this.version,
      houseNo: data.houseNo.present ? data.houseNo.value : this.houseNo,
      moo: data.moo.present ? data.moo.value : this.moo,
      roadOrSoi: data.roadOrSoi.present ? data.roadOrSoi.value : this.roadOrSoi,
      subdistrict:
          data.subdistrict.present ? data.subdistrict.value : this.subdistrict,
      district: data.district.present ? data.district.value : this.district,
      province: data.province.present ? data.province.value : this.province,
      zoneCode: data.zoneCode.present ? data.zoneCode.value : this.zoneCode,
      refCode: data.refCode.present ? data.refCode.value : this.refCode,
      lat: data.lat.present ? data.lat.value : this.lat,
      lng: data.lng.present ? data.lng.value : this.lng,
      gpsAccuracy:
          data.gpsAccuracy.present ? data.gpsAccuracy.value : this.gpsAccuracy,
      visitStatus:
          data.visitStatus.present ? data.visitStatus.value : this.visitStatus,
      note: data.note.present ? data.note.value : this.note,
      photoPath: data.photoPath.present ? data.photoPath.value : this.photoPath,
      photoDriveId: data.photoDriveId.present
          ? data.photoDriveId.value
          : this.photoDriveId,
      assignee: data.assignee.present ? data.assignee.value : this.assignee,
      recipientName: data.recipientName.present
          ? data.recipientName.value
          : this.recipientName,
      recipientRole: data.recipientRole.present
          ? data.recipientRole.value
          : this.recipientRole,
      syncStatus:
          data.syncStatus.present ? data.syncStatus.value : this.syncStatus,
      deletedAt: data.deletedAt.present ? data.deletedAt.value : this.deletedAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HousePin(')
          ..write('id: $id, ')
          ..write('version: $version, ')
          ..write('houseNo: $houseNo, ')
          ..write('moo: $moo, ')
          ..write('roadOrSoi: $roadOrSoi, ')
          ..write('subdistrict: $subdistrict, ')
          ..write('district: $district, ')
          ..write('province: $province, ')
          ..write('zoneCode: $zoneCode, ')
          ..write('refCode: $refCode, ')
          ..write('lat: $lat, ')
          ..write('lng: $lng, ')
          ..write('gpsAccuracy: $gpsAccuracy, ')
          ..write('visitStatus: $visitStatus, ')
          ..write('note: $note, ')
          ..write('photoPath: $photoPath, ')
          ..write('photoDriveId: $photoDriveId, ')
          ..write('assignee: $assignee, ')
          ..write('recipientName: $recipientName, ')
          ..write('recipientRole: $recipientRole, ')
          ..write('syncStatus: $syncStatus, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
        id,
        version,
        houseNo,
        moo,
        roadOrSoi,
        subdistrict,
        district,
        province,
        zoneCode,
        refCode,
        lat,
        lng,
        gpsAccuracy,
        visitStatus,
        note,
        photoPath,
        photoDriveId,
        assignee,
        recipientName,
        recipientRole,
        syncStatus,
        deletedAt,
        updatedAt
      ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HousePin &&
          other.id == this.id &&
          other.version == this.version &&
          other.houseNo == this.houseNo &&
          other.moo == this.moo &&
          other.roadOrSoi == this.roadOrSoi &&
          other.subdistrict == this.subdistrict &&
          other.district == this.district &&
          other.province == this.province &&
          other.zoneCode == this.zoneCode &&
          other.refCode == this.refCode &&
          other.lat == this.lat &&
          other.lng == this.lng &&
          other.gpsAccuracy == this.gpsAccuracy &&
          other.visitStatus == this.visitStatus &&
          other.note == this.note &&
          other.photoPath == this.photoPath &&
          other.photoDriveId == this.photoDriveId &&
          other.assignee == this.assignee &&
          other.recipientName == this.recipientName &&
          other.recipientRole == this.recipientRole &&
          other.syncStatus == this.syncStatus &&
          other.deletedAt == this.deletedAt &&
          other.updatedAt == this.updatedAt);
}

class HousePinsCompanion extends UpdateCompanion<HousePin> {
  final Value<String> id;
  final Value<int> version;
  final Value<String> houseNo;
  final Value<String> moo;
  final Value<String> roadOrSoi;
  final Value<String> subdistrict;
  final Value<String> district;
  final Value<String> province;
  final Value<String?> zoneCode;
  final Value<String?> refCode;
  final Value<double> lat;
  final Value<double> lng;
  final Value<double?> gpsAccuracy;
  final Value<String> visitStatus;
  final Value<String> note;
  final Value<String?> photoPath;
  final Value<String?> photoDriveId;
  final Value<String> assignee;
  final Value<String> recipientName;
  final Value<String> recipientRole;
  final Value<String> syncStatus;
  final Value<DateTime?> deletedAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const HousePinsCompanion({
    this.id = const Value.absent(),
    this.version = const Value.absent(),
    this.houseNo = const Value.absent(),
    this.moo = const Value.absent(),
    this.roadOrSoi = const Value.absent(),
    this.subdistrict = const Value.absent(),
    this.district = const Value.absent(),
    this.province = const Value.absent(),
    this.zoneCode = const Value.absent(),
    this.refCode = const Value.absent(),
    this.lat = const Value.absent(),
    this.lng = const Value.absent(),
    this.gpsAccuracy = const Value.absent(),
    this.visitStatus = const Value.absent(),
    this.note = const Value.absent(),
    this.photoPath = const Value.absent(),
    this.photoDriveId = const Value.absent(),
    this.assignee = const Value.absent(),
    this.recipientName = const Value.absent(),
    this.recipientRole = const Value.absent(),
    this.syncStatus = const Value.absent(),
    this.deletedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HousePinsCompanion.insert({
    required String id,
    this.version = const Value.absent(),
    required String houseNo,
    this.moo = const Value.absent(),
    this.roadOrSoi = const Value.absent(),
    this.subdistrict = const Value.absent(),
    this.district = const Value.absent(),
    this.province = const Value.absent(),
    this.zoneCode = const Value.absent(),
    this.refCode = const Value.absent(),
    required double lat,
    required double lng,
    this.gpsAccuracy = const Value.absent(),
    this.visitStatus = const Value.absent(),
    this.note = const Value.absent(),
    this.photoPath = const Value.absent(),
    this.photoDriveId = const Value.absent(),
    this.assignee = const Value.absent(),
    this.recipientName = const Value.absent(),
    this.recipientRole = const Value.absent(),
    this.syncStatus = const Value.absent(),
    this.deletedAt = const Value.absent(),
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        houseNo = Value(houseNo),
        lat = Value(lat),
        lng = Value(lng),
        updatedAt = Value(updatedAt);
  static Insertable<HousePin> custom({
    Expression<String>? id,
    Expression<int>? version,
    Expression<String>? houseNo,
    Expression<String>? moo,
    Expression<String>? roadOrSoi,
    Expression<String>? subdistrict,
    Expression<String>? district,
    Expression<String>? province,
    Expression<String>? zoneCode,
    Expression<String>? refCode,
    Expression<double>? lat,
    Expression<double>? lng,
    Expression<double>? gpsAccuracy,
    Expression<String>? visitStatus,
    Expression<String>? note,
    Expression<String>? photoPath,
    Expression<String>? photoDriveId,
    Expression<String>? assignee,
    Expression<String>? recipientName,
    Expression<String>? recipientRole,
    Expression<String>? syncStatus,
    Expression<DateTime>? deletedAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (version != null) 'version': version,
      if (houseNo != null) 'house_no': houseNo,
      if (moo != null) 'moo': moo,
      if (roadOrSoi != null) 'road_or_soi': roadOrSoi,
      if (subdistrict != null) 'subdistrict': subdistrict,
      if (district != null) 'district': district,
      if (province != null) 'province': province,
      if (zoneCode != null) 'zone_code': zoneCode,
      if (refCode != null) 'ref_code': refCode,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (gpsAccuracy != null) 'gps_accuracy': gpsAccuracy,
      if (visitStatus != null) 'visit_status': visitStatus,
      if (note != null) 'note': note,
      if (photoPath != null) 'photo_path': photoPath,
      if (photoDriveId != null) 'photo_drive_id': photoDriveId,
      if (assignee != null) 'assignee': assignee,
      if (recipientName != null) 'recipient_name': recipientName,
      if (recipientRole != null) 'recipient_role': recipientRole,
      if (syncStatus != null) 'sync_status': syncStatus,
      if (deletedAt != null) 'deleted_at': deletedAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HousePinsCompanion copyWith(
      {Value<String>? id,
      Value<int>? version,
      Value<String>? houseNo,
      Value<String>? moo,
      Value<String>? roadOrSoi,
      Value<String>? subdistrict,
      Value<String>? district,
      Value<String>? province,
      Value<String?>? zoneCode,
      Value<String?>? refCode,
      Value<double>? lat,
      Value<double>? lng,
      Value<double?>? gpsAccuracy,
      Value<String>? visitStatus,
      Value<String>? note,
      Value<String?>? photoPath,
      Value<String?>? photoDriveId,
      Value<String>? assignee,
      Value<String>? recipientName,
      Value<String>? recipientRole,
      Value<String>? syncStatus,
      Value<DateTime?>? deletedAt,
      Value<DateTime>? updatedAt,
      Value<int>? rowid}) {
    return HousePinsCompanion(
      id: id ?? this.id,
      version: version ?? this.version,
      houseNo: houseNo ?? this.houseNo,
      moo: moo ?? this.moo,
      roadOrSoi: roadOrSoi ?? this.roadOrSoi,
      subdistrict: subdistrict ?? this.subdistrict,
      district: district ?? this.district,
      province: province ?? this.province,
      zoneCode: zoneCode ?? this.zoneCode,
      refCode: refCode ?? this.refCode,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      gpsAccuracy: gpsAccuracy ?? this.gpsAccuracy,
      visitStatus: visitStatus ?? this.visitStatus,
      note: note ?? this.note,
      photoPath: photoPath ?? this.photoPath,
      photoDriveId: photoDriveId ?? this.photoDriveId,
      assignee: assignee ?? this.assignee,
      recipientName: recipientName ?? this.recipientName,
      recipientRole: recipientRole ?? this.recipientRole,
      syncStatus: syncStatus ?? this.syncStatus,
      deletedAt: deletedAt ?? this.deletedAt,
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
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (houseNo.present) {
      map['house_no'] = Variable<String>(houseNo.value);
    }
    if (moo.present) {
      map['moo'] = Variable<String>(moo.value);
    }
    if (roadOrSoi.present) {
      map['road_or_soi'] = Variable<String>(roadOrSoi.value);
    }
    if (subdistrict.present) {
      map['subdistrict'] = Variable<String>(subdistrict.value);
    }
    if (district.present) {
      map['district'] = Variable<String>(district.value);
    }
    if (province.present) {
      map['province'] = Variable<String>(province.value);
    }
    if (zoneCode.present) {
      map['zone_code'] = Variable<String>(zoneCode.value);
    }
    if (refCode.present) {
      map['ref_code'] = Variable<String>(refCode.value);
    }
    if (lat.present) {
      map['lat'] = Variable<double>(lat.value);
    }
    if (lng.present) {
      map['lng'] = Variable<double>(lng.value);
    }
    if (gpsAccuracy.present) {
      map['gps_accuracy'] = Variable<double>(gpsAccuracy.value);
    }
    if (visitStatus.present) {
      map['visit_status'] = Variable<String>(visitStatus.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (photoPath.present) {
      map['photo_path'] = Variable<String>(photoPath.value);
    }
    if (photoDriveId.present) {
      map['photo_drive_id'] = Variable<String>(photoDriveId.value);
    }
    if (assignee.present) {
      map['assignee'] = Variable<String>(assignee.value);
    }
    if (recipientName.present) {
      map['recipient_name'] = Variable<String>(recipientName.value);
    }
    if (recipientRole.present) {
      map['recipient_role'] = Variable<String>(recipientRole.value);
    }
    if (syncStatus.present) {
      map['sync_status'] = Variable<String>(syncStatus.value);
    }
    if (deletedAt.present) {
      map['deleted_at'] = Variable<DateTime>(deletedAt.value);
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
    return (StringBuffer('HousePinsCompanion(')
          ..write('id: $id, ')
          ..write('version: $version, ')
          ..write('houseNo: $houseNo, ')
          ..write('moo: $moo, ')
          ..write('roadOrSoi: $roadOrSoi, ')
          ..write('subdistrict: $subdistrict, ')
          ..write('district: $district, ')
          ..write('province: $province, ')
          ..write('zoneCode: $zoneCode, ')
          ..write('refCode: $refCode, ')
          ..write('lat: $lat, ')
          ..write('lng: $lng, ')
          ..write('gpsAccuracy: $gpsAccuracy, ')
          ..write('visitStatus: $visitStatus, ')
          ..write('note: $note, ')
          ..write('photoPath: $photoPath, ')
          ..write('photoDriveId: $photoDriveId, ')
          ..write('assignee: $assignee, ')
          ..write('recipientName: $recipientName, ')
          ..write('recipientRole: $recipientRole, ')
          ..write('syncStatus: $syncStatus, ')
          ..write('deletedAt: $deletedAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncMetaTable extends SyncMeta
    with TableInfo<$SyncMetaTable, SyncMetaData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncMetaTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
      'key', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
      'value', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_meta';
  @override
  VerificationContext validateIntegrity(Insertable<SyncMetaData> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
          _keyMeta, key.isAcceptableOrUnknown(data['key']!, _keyMeta));
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
          _valueMeta, value.isAcceptableOrUnknown(data['value']!, _valueMeta));
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  SyncMetaData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncMetaData(
      key: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}key'])!,
      value: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}value'])!,
    );
  }

  @override
  $SyncMetaTable createAlias(String alias) {
    return $SyncMetaTable(attachedDatabase, alias);
  }
}

class SyncMetaData extends DataClass implements Insertable<SyncMetaData> {
  final String key;
  final String value;
  const SyncMetaData({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  SyncMetaCompanion toCompanion(bool nullToAbsent) {
    return SyncMetaCompanion(
      key: Value(key),
      value: Value(value),
    );
  }

  factory SyncMetaData.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncMetaData(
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

  SyncMetaData copyWith({String? key, String? value}) => SyncMetaData(
        key: key ?? this.key,
        value: value ?? this.value,
      );
  SyncMetaData copyWithCompanion(SyncMetaCompanion data) {
    return SyncMetaData(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncMetaData(')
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
      (other is SyncMetaData &&
          other.key == this.key &&
          other.value == this.value);
}

class SyncMetaCompanion extends UpdateCompanion<SyncMetaData> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const SyncMetaCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncMetaCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  })  : key = Value(key),
        value = Value(value);
  static Insertable<SyncMetaData> custom({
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

  SyncMetaCompanion copyWith(
      {Value<String>? key, Value<String>? value, Value<int>? rowid}) {
    return SyncMetaCompanion(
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
    return (StringBuffer('SyncMetaCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PlaceLandmarksTable extends PlaceLandmarks
    with TableInfo<$PlaceLandmarksTable, PlaceLandmark> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PlaceLandmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
      'name', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _nameEnMeta = const VerificationMeta('nameEn');
  @override
  late final GeneratedColumn<String> nameEn = GeneratedColumn<String>(
      'name_en', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _placeTypeMeta =
      const VerificationMeta('placeType');
  @override
  late final GeneratedColumn<String> placeType = GeneratedColumn<String>(
      'place_type', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('village'));
  static const VerificationMeta _soiMeta = const VerificationMeta('soi');
  @override
  late final GeneratedColumn<String> soi = GeneratedColumn<String>(
      'soi', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _roadMeta = const VerificationMeta('road');
  @override
  late final GeneratedColumn<String> road = GeneratedColumn<String>(
      'road', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _latMeta = const VerificationMeta('lat');
  @override
  late final GeneratedColumn<double> lat = GeneratedColumn<double>(
      'lat', aliasedName, false,
      type: DriftSqlType.double, requiredDuringInsert: true);
  static const VerificationMeta _lngMeta = const VerificationMeta('lng');
  @override
  late final GeneratedColumn<double> lng = GeneratedColumn<double>(
      'lng', aliasedName, false,
      type: DriftSqlType.double, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, name, nameEn, placeType, soi, road, lat, lng];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'place_landmarks';
  @override
  VerificationContext validateIntegrity(Insertable<PlaceLandmark> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
          _nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('name_en')) {
      context.handle(_nameEnMeta,
          nameEn.isAcceptableOrUnknown(data['name_en']!, _nameEnMeta));
    }
    if (data.containsKey('place_type')) {
      context.handle(_placeTypeMeta,
          placeType.isAcceptableOrUnknown(data['place_type']!, _placeTypeMeta));
    }
    if (data.containsKey('soi')) {
      context.handle(
          _soiMeta, soi.isAcceptableOrUnknown(data['soi']!, _soiMeta));
    }
    if (data.containsKey('road')) {
      context.handle(
          _roadMeta, road.isAcceptableOrUnknown(data['road']!, _roadMeta));
    }
    if (data.containsKey('lat')) {
      context.handle(
          _latMeta, lat.isAcceptableOrUnknown(data['lat']!, _latMeta));
    } else if (isInserting) {
      context.missing(_latMeta);
    }
    if (data.containsKey('lng')) {
      context.handle(
          _lngMeta, lng.isAcceptableOrUnknown(data['lng']!, _lngMeta));
    } else if (isInserting) {
      context.missing(_lngMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PlaceLandmark map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PlaceLandmark(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      nameEn: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}name_en'])!,
      placeType: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}place_type'])!,
      soi: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}soi'])!,
      road: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}road'])!,
      lat: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}lat'])!,
      lng: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}lng'])!,
    );
  }

  @override
  $PlaceLandmarksTable createAlias(String alias) {
    return $PlaceLandmarksTable(attachedDatabase, alias);
  }
}

class PlaceLandmark extends DataClass implements Insertable<PlaceLandmark> {
  final String id;
  final String name;
  final String nameEn;
  final String placeType;

  /// Full soi name from the map pack (e.g. `ซอย ประชาคมร่วมใจ 1`); empty if none.
  final String soi;

  /// Full road/highway name (e.g. `ถนนมิตรภาพ`, `ทางหลวงแผ่นดินหมายเลข 2440`).
  final String road;
  final double lat;
  final double lng;
  const PlaceLandmark(
      {required this.id,
      required this.name,
      required this.nameEn,
      required this.placeType,
      required this.soi,
      required this.road,
      required this.lat,
      required this.lng});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['name_en'] = Variable<String>(nameEn);
    map['place_type'] = Variable<String>(placeType);
    map['soi'] = Variable<String>(soi);
    map['road'] = Variable<String>(road);
    map['lat'] = Variable<double>(lat);
    map['lng'] = Variable<double>(lng);
    return map;
  }

  PlaceLandmarksCompanion toCompanion(bool nullToAbsent) {
    return PlaceLandmarksCompanion(
      id: Value(id),
      name: Value(name),
      nameEn: Value(nameEn),
      placeType: Value(placeType),
      soi: Value(soi),
      road: Value(road),
      lat: Value(lat),
      lng: Value(lng),
    );
  }

  factory PlaceLandmark.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PlaceLandmark(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      nameEn: serializer.fromJson<String>(json['nameEn']),
      placeType: serializer.fromJson<String>(json['placeType']),
      soi: serializer.fromJson<String>(json['soi']),
      road: serializer.fromJson<String>(json['road']),
      lat: serializer.fromJson<double>(json['lat']),
      lng: serializer.fromJson<double>(json['lng']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'nameEn': serializer.toJson<String>(nameEn),
      'placeType': serializer.toJson<String>(placeType),
      'soi': serializer.toJson<String>(soi),
      'road': serializer.toJson<String>(road),
      'lat': serializer.toJson<double>(lat),
      'lng': serializer.toJson<double>(lng),
    };
  }

  PlaceLandmark copyWith(
          {String? id,
          String? name,
          String? nameEn,
          String? placeType,
          String? soi,
          String? road,
          double? lat,
          double? lng}) =>
      PlaceLandmark(
        id: id ?? this.id,
        name: name ?? this.name,
        nameEn: nameEn ?? this.nameEn,
        placeType: placeType ?? this.placeType,
        soi: soi ?? this.soi,
        road: road ?? this.road,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
      );
  PlaceLandmark copyWithCompanion(PlaceLandmarksCompanion data) {
    return PlaceLandmark(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      nameEn: data.nameEn.present ? data.nameEn.value : this.nameEn,
      placeType: data.placeType.present ? data.placeType.value : this.placeType,
      soi: data.soi.present ? data.soi.value : this.soi,
      road: data.road.present ? data.road.value : this.road,
      lat: data.lat.present ? data.lat.value : this.lat,
      lng: data.lng.present ? data.lng.value : this.lng,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PlaceLandmark(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('nameEn: $nameEn, ')
          ..write('placeType: $placeType, ')
          ..write('soi: $soi, ')
          ..write('road: $road, ')
          ..write('lat: $lat, ')
          ..write('lng: $lng')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, name, nameEn, placeType, soi, road, lat, lng);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PlaceLandmark &&
          other.id == this.id &&
          other.name == this.name &&
          other.nameEn == this.nameEn &&
          other.placeType == this.placeType &&
          other.soi == this.soi &&
          other.road == this.road &&
          other.lat == this.lat &&
          other.lng == this.lng);
}

class PlaceLandmarksCompanion extends UpdateCompanion<PlaceLandmark> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> nameEn;
  final Value<String> placeType;
  final Value<String> soi;
  final Value<String> road;
  final Value<double> lat;
  final Value<double> lng;
  final Value<int> rowid;
  const PlaceLandmarksCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.nameEn = const Value.absent(),
    this.placeType = const Value.absent(),
    this.soi = const Value.absent(),
    this.road = const Value.absent(),
    this.lat = const Value.absent(),
    this.lng = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PlaceLandmarksCompanion.insert({
    required String id,
    required String name,
    this.nameEn = const Value.absent(),
    this.placeType = const Value.absent(),
    this.soi = const Value.absent(),
    this.road = const Value.absent(),
    required double lat,
    required double lng,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        name = Value(name),
        lat = Value(lat),
        lng = Value(lng);
  static Insertable<PlaceLandmark> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? nameEn,
    Expression<String>? placeType,
    Expression<String>? soi,
    Expression<String>? road,
    Expression<double>? lat,
    Expression<double>? lng,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (nameEn != null) 'name_en': nameEn,
      if (placeType != null) 'place_type': placeType,
      if (soi != null) 'soi': soi,
      if (road != null) 'road': road,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PlaceLandmarksCompanion copyWith(
      {Value<String>? id,
      Value<String>? name,
      Value<String>? nameEn,
      Value<String>? placeType,
      Value<String>? soi,
      Value<String>? road,
      Value<double>? lat,
      Value<double>? lng,
      Value<int>? rowid}) {
    return PlaceLandmarksCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      nameEn: nameEn ?? this.nameEn,
      placeType: placeType ?? this.placeType,
      soi: soi ?? this.soi,
      road: road ?? this.road,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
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
    if (nameEn.present) {
      map['name_en'] = Variable<String>(nameEn.value);
    }
    if (placeType.present) {
      map['place_type'] = Variable<String>(placeType.value);
    }
    if (soi.present) {
      map['soi'] = Variable<String>(soi.value);
    }
    if (road.present) {
      map['road'] = Variable<String>(road.value);
    }
    if (lat.present) {
      map['lat'] = Variable<double>(lat.value);
    }
    if (lng.present) {
      map['lng'] = Variable<double>(lng.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PlaceLandmarksCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('nameEn: $nameEn, ')
          ..write('placeType: $placeType, ')
          ..write('soi: $soi, ')
          ..write('road: $road, ')
          ..write('lat: $lat, ')
          ..write('lng: $lng, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $VisitLogsTable extends VisitLogs
    with TableInfo<$VisitLogsTable, VisitLog> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $VisitLogsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _pinIdMeta = const VerificationMeta('pinId');
  @override
  late final GeneratedColumn<String> pinId = GeneratedColumn<String>(
      'pin_id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _visitStatusMeta =
      const VerificationMeta('visitStatus');
  @override
  late final GeneratedColumn<String> visitStatus = GeneratedColumn<String>(
      'visit_status', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('VISITED'));
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
      'note', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _photoPathMeta =
      const VerificationMeta('photoPath');
  @override
  late final GeneratedColumn<String> photoPath = GeneratedColumn<String>(
      'photo_path', aliasedName, true,
      type: DriftSqlType.string, requiredDuringInsert: false);
  static const VerificationMeta _assigneeMeta =
      const VerificationMeta('assignee');
  @override
  late final GeneratedColumn<String> assignee = GeneratedColumn<String>(
      'assignee', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  static const VerificationMeta _visitedAtMeta =
      const VerificationMeta('visitedAt');
  @override
  late final GeneratedColumn<DateTime> visitedAt = GeneratedColumn<DateTime>(
      'visited_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  @override
  List<GeneratedColumn> get $columns =>
      [id, pinId, visitStatus, note, photoPath, assignee, visitedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'visit_logs';
  @override
  VerificationContext validateIntegrity(Insertable<VisitLog> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('pin_id')) {
      context.handle(
          _pinIdMeta, pinId.isAcceptableOrUnknown(data['pin_id']!, _pinIdMeta));
    } else if (isInserting) {
      context.missing(_pinIdMeta);
    }
    if (data.containsKey('visit_status')) {
      context.handle(
          _visitStatusMeta,
          visitStatus.isAcceptableOrUnknown(
              data['visit_status']!, _visitStatusMeta));
    }
    if (data.containsKey('note')) {
      context.handle(
          _noteMeta, note.isAcceptableOrUnknown(data['note']!, _noteMeta));
    }
    if (data.containsKey('photo_path')) {
      context.handle(_photoPathMeta,
          photoPath.isAcceptableOrUnknown(data['photo_path']!, _photoPathMeta));
    }
    if (data.containsKey('assignee')) {
      context.handle(_assigneeMeta,
          assignee.isAcceptableOrUnknown(data['assignee']!, _assigneeMeta));
    }
    if (data.containsKey('visited_at')) {
      context.handle(_visitedAtMeta,
          visitedAt.isAcceptableOrUnknown(data['visited_at']!, _visitedAtMeta));
    } else if (isInserting) {
      context.missing(_visitedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  VisitLog map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return VisitLog(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      pinId: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}pin_id'])!,
      visitStatus: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}visit_status'])!,
      note: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}note'])!,
      photoPath: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}photo_path']),
      assignee: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}assignee'])!,
      visitedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}visited_at'])!,
    );
  }

  @override
  $VisitLogsTable createAlias(String alias) {
    return $VisitLogsTable(attachedDatabase, alias);
  }
}

class VisitLog extends DataClass implements Insertable<VisitLog> {
  final String id;
  final String pinId;
  final String visitStatus;
  final String note;
  final String? photoPath;
  final String assignee;
  final DateTime visitedAt;
  const VisitLog(
      {required this.id,
      required this.pinId,
      required this.visitStatus,
      required this.note,
      this.photoPath,
      required this.assignee,
      required this.visitedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['pin_id'] = Variable<String>(pinId);
    map['visit_status'] = Variable<String>(visitStatus);
    map['note'] = Variable<String>(note);
    if (!nullToAbsent || photoPath != null) {
      map['photo_path'] = Variable<String>(photoPath);
    }
    map['assignee'] = Variable<String>(assignee);
    map['visited_at'] = Variable<DateTime>(visitedAt);
    return map;
  }

  VisitLogsCompanion toCompanion(bool nullToAbsent) {
    return VisitLogsCompanion(
      id: Value(id),
      pinId: Value(pinId),
      visitStatus: Value(visitStatus),
      note: Value(note),
      photoPath: photoPath == null && nullToAbsent
          ? const Value.absent()
          : Value(photoPath),
      assignee: Value(assignee),
      visitedAt: Value(visitedAt),
    );
  }

  factory VisitLog.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return VisitLog(
      id: serializer.fromJson<String>(json['id']),
      pinId: serializer.fromJson<String>(json['pinId']),
      visitStatus: serializer.fromJson<String>(json['visitStatus']),
      note: serializer.fromJson<String>(json['note']),
      photoPath: serializer.fromJson<String?>(json['photoPath']),
      assignee: serializer.fromJson<String>(json['assignee']),
      visitedAt: serializer.fromJson<DateTime>(json['visitedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'pinId': serializer.toJson<String>(pinId),
      'visitStatus': serializer.toJson<String>(visitStatus),
      'note': serializer.toJson<String>(note),
      'photoPath': serializer.toJson<String?>(photoPath),
      'assignee': serializer.toJson<String>(assignee),
      'visitedAt': serializer.toJson<DateTime>(visitedAt),
    };
  }

  VisitLog copyWith(
          {String? id,
          String? pinId,
          String? visitStatus,
          String? note,
          Value<String?> photoPath = const Value.absent(),
          String? assignee,
          DateTime? visitedAt}) =>
      VisitLog(
        id: id ?? this.id,
        pinId: pinId ?? this.pinId,
        visitStatus: visitStatus ?? this.visitStatus,
        note: note ?? this.note,
        photoPath: photoPath.present ? photoPath.value : this.photoPath,
        assignee: assignee ?? this.assignee,
        visitedAt: visitedAt ?? this.visitedAt,
      );
  VisitLog copyWithCompanion(VisitLogsCompanion data) {
    return VisitLog(
      id: data.id.present ? data.id.value : this.id,
      pinId: data.pinId.present ? data.pinId.value : this.pinId,
      visitStatus:
          data.visitStatus.present ? data.visitStatus.value : this.visitStatus,
      note: data.note.present ? data.note.value : this.note,
      photoPath: data.photoPath.present ? data.photoPath.value : this.photoPath,
      assignee: data.assignee.present ? data.assignee.value : this.assignee,
      visitedAt: data.visitedAt.present ? data.visitedAt.value : this.visitedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('VisitLog(')
          ..write('id: $id, ')
          ..write('pinId: $pinId, ')
          ..write('visitStatus: $visitStatus, ')
          ..write('note: $note, ')
          ..write('photoPath: $photoPath, ')
          ..write('assignee: $assignee, ')
          ..write('visitedAt: $visitedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, pinId, visitStatus, note, photoPath, assignee, visitedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is VisitLog &&
          other.id == this.id &&
          other.pinId == this.pinId &&
          other.visitStatus == this.visitStatus &&
          other.note == this.note &&
          other.photoPath == this.photoPath &&
          other.assignee == this.assignee &&
          other.visitedAt == this.visitedAt);
}

class VisitLogsCompanion extends UpdateCompanion<VisitLog> {
  final Value<String> id;
  final Value<String> pinId;
  final Value<String> visitStatus;
  final Value<String> note;
  final Value<String?> photoPath;
  final Value<String> assignee;
  final Value<DateTime> visitedAt;
  final Value<int> rowid;
  const VisitLogsCompanion({
    this.id = const Value.absent(),
    this.pinId = const Value.absent(),
    this.visitStatus = const Value.absent(),
    this.note = const Value.absent(),
    this.photoPath = const Value.absent(),
    this.assignee = const Value.absent(),
    this.visitedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  VisitLogsCompanion.insert({
    required String id,
    required String pinId,
    this.visitStatus = const Value.absent(),
    this.note = const Value.absent(),
    this.photoPath = const Value.absent(),
    this.assignee = const Value.absent(),
    required DateTime visitedAt,
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        pinId = Value(pinId),
        visitedAt = Value(visitedAt);
  static Insertable<VisitLog> custom({
    Expression<String>? id,
    Expression<String>? pinId,
    Expression<String>? visitStatus,
    Expression<String>? note,
    Expression<String>? photoPath,
    Expression<String>? assignee,
    Expression<DateTime>? visitedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (pinId != null) 'pin_id': pinId,
      if (visitStatus != null) 'visit_status': visitStatus,
      if (note != null) 'note': note,
      if (photoPath != null) 'photo_path': photoPath,
      if (assignee != null) 'assignee': assignee,
      if (visitedAt != null) 'visited_at': visitedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  VisitLogsCompanion copyWith(
      {Value<String>? id,
      Value<String>? pinId,
      Value<String>? visitStatus,
      Value<String>? note,
      Value<String?>? photoPath,
      Value<String>? assignee,
      Value<DateTime>? visitedAt,
      Value<int>? rowid}) {
    return VisitLogsCompanion(
      id: id ?? this.id,
      pinId: pinId ?? this.pinId,
      visitStatus: visitStatus ?? this.visitStatus,
      note: note ?? this.note,
      photoPath: photoPath ?? this.photoPath,
      assignee: assignee ?? this.assignee,
      visitedAt: visitedAt ?? this.visitedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (pinId.present) {
      map['pin_id'] = Variable<String>(pinId.value);
    }
    if (visitStatus.present) {
      map['visit_status'] = Variable<String>(visitStatus.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (photoPath.present) {
      map['photo_path'] = Variable<String>(photoPath.value);
    }
    if (assignee.present) {
      map['assignee'] = Variable<String>(assignee.value);
    }
    if (visitedAt.present) {
      map['visited_at'] = Variable<DateTime>(visitedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('VisitLogsCompanion(')
          ..write('id: $id, ')
          ..write('pinId: $pinId, ')
          ..write('visitStatus: $visitStatus, ')
          ..write('note: $note, ')
          ..write('photoPath: $photoPath, ')
          ..write('assignee: $assignee, ')
          ..write('visitedAt: $visitedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TripLogsTable extends TripLogs with TableInfo<$TripLogsTable, TripLog> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TripLogsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
      'id', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
      'title', aliasedName, false,
      type: DriftSqlType.string, requiredDuringInsert: true);
  static const VerificationMeta _startedAtMeta =
      const VerificationMeta('startedAt');
  @override
  late final GeneratedColumn<DateTime> startedAt = GeneratedColumn<DateTime>(
      'started_at', aliasedName, false,
      type: DriftSqlType.dateTime, requiredDuringInsert: true);
  static const VerificationMeta _endedAtMeta =
      const VerificationMeta('endedAt');
  @override
  late final GeneratedColumn<DateTime> endedAt = GeneratedColumn<DateTime>(
      'ended_at', aliasedName, true,
      type: DriftSqlType.dateTime, requiredDuringInsert: false);
  static const VerificationMeta _distanceKmMeta =
      const VerificationMeta('distanceKm');
  @override
  late final GeneratedColumn<double> distanceKm = GeneratedColumn<double>(
      'distance_km', aliasedName, false,
      type: DriftSqlType.double,
      requiredDuringInsert: false,
      defaultValue: const Constant(0.0));
  static const VerificationMeta _durationMinutesMeta =
      const VerificationMeta('durationMinutes');
  @override
  late final GeneratedColumn<int> durationMinutes = GeneratedColumn<int>(
      'duration_minutes', aliasedName, false,
      type: DriftSqlType.int,
      requiredDuringInsert: false,
      defaultValue: const Constant(0));
  static const VerificationMeta _pointsJsonMeta =
      const VerificationMeta('pointsJson');
  @override
  late final GeneratedColumn<String> pointsJson = GeneratedColumn<String>(
      'points_json', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant('[]'));
  static const VerificationMeta _assigneeMeta =
      const VerificationMeta('assignee');
  @override
  late final GeneratedColumn<String> assignee = GeneratedColumn<String>(
      'assignee', aliasedName, false,
      type: DriftSqlType.string,
      requiredDuringInsert: false,
      defaultValue: const Constant(''));
  @override
  List<GeneratedColumn> get $columns => [
        id,
        title,
        startedAt,
        endedAt,
        distanceKm,
        durationMinutes,
        pointsJson,
        assignee
      ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'trip_logs';
  @override
  VerificationContext validateIntegrity(Insertable<TripLog> instance,
      {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
          _titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('started_at')) {
      context.handle(_startedAtMeta,
          startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta));
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('ended_at')) {
      context.handle(_endedAtMeta,
          endedAt.isAcceptableOrUnknown(data['ended_at']!, _endedAtMeta));
    }
    if (data.containsKey('distance_km')) {
      context.handle(
          _distanceKmMeta,
          distanceKm.isAcceptableOrUnknown(
              data['distance_km']!, _distanceKmMeta));
    }
    if (data.containsKey('duration_minutes')) {
      context.handle(
          _durationMinutesMeta,
          durationMinutes.isAcceptableOrUnknown(
              data['duration_minutes']!, _durationMinutesMeta));
    }
    if (data.containsKey('points_json')) {
      context.handle(
          _pointsJsonMeta,
          pointsJson.isAcceptableOrUnknown(
              data['points_json']!, _pointsJsonMeta));
    }
    if (data.containsKey('assignee')) {
      context.handle(_assigneeMeta,
          assignee.isAcceptableOrUnknown(data['assignee']!, _assigneeMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TripLog map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TripLog(
      id: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      title: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      startedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}started_at'])!,
      endedAt: attachedDatabase.typeMapping
          .read(DriftSqlType.dateTime, data['${effectivePrefix}ended_at']),
      distanceKm: attachedDatabase.typeMapping
          .read(DriftSqlType.double, data['${effectivePrefix}distance_km'])!,
      durationMinutes: attachedDatabase.typeMapping
          .read(DriftSqlType.int, data['${effectivePrefix}duration_minutes'])!,
      pointsJson: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}points_json'])!,
      assignee: attachedDatabase.typeMapping
          .read(DriftSqlType.string, data['${effectivePrefix}assignee'])!,
    );
  }

  @override
  $TripLogsTable createAlias(String alias) {
    return $TripLogsTable(attachedDatabase, alias);
  }
}

class TripLog extends DataClass implements Insertable<TripLog> {
  final String id;
  final String title;
  final DateTime startedAt;
  final DateTime? endedAt;
  final double distanceKm;
  final int durationMinutes;
  final String pointsJson;
  final String assignee;
  const TripLog(
      {required this.id,
      required this.title,
      required this.startedAt,
      this.endedAt,
      required this.distanceKm,
      required this.durationMinutes,
      required this.pointsJson,
      required this.assignee});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['started_at'] = Variable<DateTime>(startedAt);
    if (!nullToAbsent || endedAt != null) {
      map['ended_at'] = Variable<DateTime>(endedAt);
    }
    map['distance_km'] = Variable<double>(distanceKm);
    map['duration_minutes'] = Variable<int>(durationMinutes);
    map['points_json'] = Variable<String>(pointsJson);
    map['assignee'] = Variable<String>(assignee);
    return map;
  }

  TripLogsCompanion toCompanion(bool nullToAbsent) {
    return TripLogsCompanion(
      id: Value(id),
      title: Value(title),
      startedAt: Value(startedAt),
      endedAt: endedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(endedAt),
      distanceKm: Value(distanceKm),
      durationMinutes: Value(durationMinutes),
      pointsJson: Value(pointsJson),
      assignee: Value(assignee),
    );
  }

  factory TripLog.fromJson(Map<String, dynamic> json,
      {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TripLog(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      endedAt: serializer.fromJson<DateTime?>(json['endedAt']),
      distanceKm: serializer.fromJson<double>(json['distanceKm']),
      durationMinutes: serializer.fromJson<int>(json['durationMinutes']),
      pointsJson: serializer.fromJson<String>(json['pointsJson']),
      assignee: serializer.fromJson<String>(json['assignee']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'endedAt': serializer.toJson<DateTime?>(endedAt),
      'distanceKm': serializer.toJson<double>(distanceKm),
      'durationMinutes': serializer.toJson<int>(durationMinutes),
      'pointsJson': serializer.toJson<String>(pointsJson),
      'assignee': serializer.toJson<String>(assignee),
    };
  }

  TripLog copyWith(
          {String? id,
          String? title,
          DateTime? startedAt,
          Value<DateTime?> endedAt = const Value.absent(),
          double? distanceKm,
          int? durationMinutes,
          String? pointsJson,
          String? assignee}) =>
      TripLog(
        id: id ?? this.id,
        title: title ?? this.title,
        startedAt: startedAt ?? this.startedAt,
        endedAt: endedAt.present ? endedAt.value : this.endedAt,
        distanceKm: distanceKm ?? this.distanceKm,
        durationMinutes: durationMinutes ?? this.durationMinutes,
        pointsJson: pointsJson ?? this.pointsJson,
        assignee: assignee ?? this.assignee,
      );
  TripLog copyWithCompanion(TripLogsCompanion data) {
    return TripLog(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      endedAt: data.endedAt.present ? data.endedAt.value : this.endedAt,
      distanceKm:
          data.distanceKm.present ? data.distanceKm.value : this.distanceKm,
      durationMinutes: data.durationMinutes.present
          ? data.durationMinutes.value
          : this.durationMinutes,
      pointsJson:
          data.pointsJson.present ? data.pointsJson.value : this.pointsJson,
      assignee: data.assignee.present ? data.assignee.value : this.assignee,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TripLog(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt, ')
          ..write('distanceKm: $distanceKm, ')
          ..write('durationMinutes: $durationMinutes, ')
          ..write('pointsJson: $pointsJson, ')
          ..write('assignee: $assignee')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, title, startedAt, endedAt, distanceKm,
      durationMinutes, pointsJson, assignee);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TripLog &&
          other.id == this.id &&
          other.title == this.title &&
          other.startedAt == this.startedAt &&
          other.endedAt == this.endedAt &&
          other.distanceKm == this.distanceKm &&
          other.durationMinutes == this.durationMinutes &&
          other.pointsJson == this.pointsJson &&
          other.assignee == this.assignee);
}

class TripLogsCompanion extends UpdateCompanion<TripLog> {
  final Value<String> id;
  final Value<String> title;
  final Value<DateTime> startedAt;
  final Value<DateTime?> endedAt;
  final Value<double> distanceKm;
  final Value<int> durationMinutes;
  final Value<String> pointsJson;
  final Value<String> assignee;
  final Value<int> rowid;
  const TripLogsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.endedAt = const Value.absent(),
    this.distanceKm = const Value.absent(),
    this.durationMinutes = const Value.absent(),
    this.pointsJson = const Value.absent(),
    this.assignee = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TripLogsCompanion.insert({
    required String id,
    required String title,
    required DateTime startedAt,
    this.endedAt = const Value.absent(),
    this.distanceKm = const Value.absent(),
    this.durationMinutes = const Value.absent(),
    this.pointsJson = const Value.absent(),
    this.assignee = const Value.absent(),
    this.rowid = const Value.absent(),
  })  : id = Value(id),
        title = Value(title),
        startedAt = Value(startedAt);
  static Insertable<TripLog> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<DateTime>? startedAt,
    Expression<DateTime>? endedAt,
    Expression<double>? distanceKm,
    Expression<int>? durationMinutes,
    Expression<String>? pointsJson,
    Expression<String>? assignee,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (startedAt != null) 'started_at': startedAt,
      if (endedAt != null) 'ended_at': endedAt,
      if (distanceKm != null) 'distance_km': distanceKm,
      if (durationMinutes != null) 'duration_minutes': durationMinutes,
      if (pointsJson != null) 'points_json': pointsJson,
      if (assignee != null) 'assignee': assignee,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TripLogsCompanion copyWith(
      {Value<String>? id,
      Value<String>? title,
      Value<DateTime>? startedAt,
      Value<DateTime?>? endedAt,
      Value<double>? distanceKm,
      Value<int>? durationMinutes,
      Value<String>? pointsJson,
      Value<String>? assignee,
      Value<int>? rowid}) {
    return TripLogsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      distanceKm: distanceKm ?? this.distanceKm,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      pointsJson: pointsJson ?? this.pointsJson,
      assignee: assignee ?? this.assignee,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<DateTime>(startedAt.value);
    }
    if (endedAt.present) {
      map['ended_at'] = Variable<DateTime>(endedAt.value);
    }
    if (distanceKm.present) {
      map['distance_km'] = Variable<double>(distanceKm.value);
    }
    if (durationMinutes.present) {
      map['duration_minutes'] = Variable<int>(durationMinutes.value);
    }
    if (pointsJson.present) {
      map['points_json'] = Variable<String>(pointsJson.value);
    }
    if (assignee.present) {
      map['assignee'] = Variable<String>(assignee.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TripLogsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('startedAt: $startedAt, ')
          ..write('endedAt: $endedAt, ')
          ..write('distanceKm: $distanceKm, ')
          ..write('durationMinutes: $durationMinutes, ')
          ..write('pointsJson: $pointsJson, ')
          ..write('assignee: $assignee, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $HousePinsTable housePins = $HousePinsTable(this);
  late final $SyncMetaTable syncMeta = $SyncMetaTable(this);
  late final $PlaceLandmarksTable placeLandmarks = $PlaceLandmarksTable(this);
  late final $VisitLogsTable visitLogs = $VisitLogsTable(this);
  late final $TripLogsTable tripLogs = $TripLogsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities =>
      [housePins, syncMeta, placeLandmarks, visitLogs, tripLogs];
}

typedef $$HousePinsTableCreateCompanionBuilder = HousePinsCompanion Function({
  required String id,
  Value<int> version,
  required String houseNo,
  Value<String> moo,
  Value<String> roadOrSoi,
  Value<String> subdistrict,
  Value<String> district,
  Value<String> province,
  Value<String?> zoneCode,
  Value<String?> refCode,
  required double lat,
  required double lng,
  Value<double?> gpsAccuracy,
  Value<String> visitStatus,
  Value<String> note,
  Value<String?> photoPath,
  Value<String?> photoDriveId,
  Value<String> assignee,
  Value<String> recipientName,
  Value<String> recipientRole,
  Value<String> syncStatus,
  Value<DateTime?> deletedAt,
  required DateTime updatedAt,
  Value<int> rowid,
});
typedef $$HousePinsTableUpdateCompanionBuilder = HousePinsCompanion Function({
  Value<String> id,
  Value<int> version,
  Value<String> houseNo,
  Value<String> moo,
  Value<String> roadOrSoi,
  Value<String> subdistrict,
  Value<String> district,
  Value<String> province,
  Value<String?> zoneCode,
  Value<String?> refCode,
  Value<double> lat,
  Value<double> lng,
  Value<double?> gpsAccuracy,
  Value<String> visitStatus,
  Value<String> note,
  Value<String?> photoPath,
  Value<String?> photoDriveId,
  Value<String> assignee,
  Value<String> recipientName,
  Value<String> recipientRole,
  Value<String> syncStatus,
  Value<DateTime?> deletedAt,
  Value<DateTime> updatedAt,
  Value<int> rowid,
});

class $$HousePinsTableFilterComposer
    extends Composer<_$AppDatabase, $HousePinsTable> {
  $$HousePinsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get houseNo => $composableBuilder(
      column: $table.houseNo, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get moo => $composableBuilder(
      column: $table.moo, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get roadOrSoi => $composableBuilder(
      column: $table.roadOrSoi, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get subdistrict => $composableBuilder(
      column: $table.subdistrict, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get district => $composableBuilder(
      column: $table.district, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get province => $composableBuilder(
      column: $table.province, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get zoneCode => $composableBuilder(
      column: $table.zoneCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get refCode => $composableBuilder(
      column: $table.refCode, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get lat => $composableBuilder(
      column: $table.lat, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get lng => $composableBuilder(
      column: $table.lng, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get gpsAccuracy => $composableBuilder(
      column: $table.gpsAccuracy, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get note => $composableBuilder(
      column: $table.note, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get photoPath => $composableBuilder(
      column: $table.photoPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get photoDriveId => $composableBuilder(
      column: $table.photoDriveId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get recipientName => $composableBuilder(
      column: $table.recipientName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get recipientRole => $composableBuilder(
      column: $table.recipientRole, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get syncStatus => $composableBuilder(
      column: $table.syncStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$HousePinsTableOrderingComposer
    extends Composer<_$AppDatabase, $HousePinsTable> {
  $$HousePinsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get version => $composableBuilder(
      column: $table.version, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get houseNo => $composableBuilder(
      column: $table.houseNo, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get moo => $composableBuilder(
      column: $table.moo, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get roadOrSoi => $composableBuilder(
      column: $table.roadOrSoi, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get subdistrict => $composableBuilder(
      column: $table.subdistrict, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get district => $composableBuilder(
      column: $table.district, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get province => $composableBuilder(
      column: $table.province, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get zoneCode => $composableBuilder(
      column: $table.zoneCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get refCode => $composableBuilder(
      column: $table.refCode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get lat => $composableBuilder(
      column: $table.lat, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get lng => $composableBuilder(
      column: $table.lng, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get gpsAccuracy => $composableBuilder(
      column: $table.gpsAccuracy, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get note => $composableBuilder(
      column: $table.note, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get photoPath => $composableBuilder(
      column: $table.photoPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get photoDriveId => $composableBuilder(
      column: $table.photoDriveId,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get recipientName => $composableBuilder(
      column: $table.recipientName,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get recipientRole => $composableBuilder(
      column: $table.recipientRole,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get syncStatus => $composableBuilder(
      column: $table.syncStatus, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get deletedAt => $composableBuilder(
      column: $table.deletedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
      column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$HousePinsTableAnnotationComposer
    extends Composer<_$AppDatabase, $HousePinsTable> {
  $$HousePinsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<String> get houseNo =>
      $composableBuilder(column: $table.houseNo, builder: (column) => column);

  GeneratedColumn<String> get moo =>
      $composableBuilder(column: $table.moo, builder: (column) => column);

  GeneratedColumn<String> get roadOrSoi =>
      $composableBuilder(column: $table.roadOrSoi, builder: (column) => column);

  GeneratedColumn<String> get subdistrict => $composableBuilder(
      column: $table.subdistrict, builder: (column) => column);

  GeneratedColumn<String> get district =>
      $composableBuilder(column: $table.district, builder: (column) => column);

  GeneratedColumn<String> get province =>
      $composableBuilder(column: $table.province, builder: (column) => column);

  GeneratedColumn<String> get zoneCode =>
      $composableBuilder(column: $table.zoneCode, builder: (column) => column);

  GeneratedColumn<String> get refCode =>
      $composableBuilder(column: $table.refCode, builder: (column) => column);

  GeneratedColumn<double> get lat =>
      $composableBuilder(column: $table.lat, builder: (column) => column);

  GeneratedColumn<double> get lng =>
      $composableBuilder(column: $table.lng, builder: (column) => column);

  GeneratedColumn<double> get gpsAccuracy => $composableBuilder(
      column: $table.gpsAccuracy, builder: (column) => column);

  GeneratedColumn<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<String> get photoPath =>
      $composableBuilder(column: $table.photoPath, builder: (column) => column);

  GeneratedColumn<String> get photoDriveId => $composableBuilder(
      column: $table.photoDriveId, builder: (column) => column);

  GeneratedColumn<String> get assignee =>
      $composableBuilder(column: $table.assignee, builder: (column) => column);

  GeneratedColumn<String> get recipientName => $composableBuilder(
      column: $table.recipientName, builder: (column) => column);

  GeneratedColumn<String> get recipientRole => $composableBuilder(
      column: $table.recipientRole, builder: (column) => column);

  GeneratedColumn<String> get syncStatus => $composableBuilder(
      column: $table.syncStatus, builder: (column) => column);

  GeneratedColumn<DateTime> get deletedAt =>
      $composableBuilder(column: $table.deletedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$HousePinsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $HousePinsTable,
    HousePin,
    $$HousePinsTableFilterComposer,
    $$HousePinsTableOrderingComposer,
    $$HousePinsTableAnnotationComposer,
    $$HousePinsTableCreateCompanionBuilder,
    $$HousePinsTableUpdateCompanionBuilder,
    (HousePin, BaseReferences<_$AppDatabase, $HousePinsTable, HousePin>),
    HousePin,
    PrefetchHooks Function()> {
  $$HousePinsTableTableManager(_$AppDatabase db, $HousePinsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HousePinsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HousePinsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HousePinsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<int> version = const Value.absent(),
            Value<String> houseNo = const Value.absent(),
            Value<String> moo = const Value.absent(),
            Value<String> roadOrSoi = const Value.absent(),
            Value<String> subdistrict = const Value.absent(),
            Value<String> district = const Value.absent(),
            Value<String> province = const Value.absent(),
            Value<String?> zoneCode = const Value.absent(),
            Value<String?> refCode = const Value.absent(),
            Value<double> lat = const Value.absent(),
            Value<double> lng = const Value.absent(),
            Value<double?> gpsAccuracy = const Value.absent(),
            Value<String> visitStatus = const Value.absent(),
            Value<String> note = const Value.absent(),
            Value<String?> photoPath = const Value.absent(),
            Value<String?> photoDriveId = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            Value<String> recipientName = const Value.absent(),
            Value<String> recipientRole = const Value.absent(),
            Value<String> syncStatus = const Value.absent(),
            Value<DateTime?> deletedAt = const Value.absent(),
            Value<DateTime> updatedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              HousePinsCompanion(
            id: id,
            version: version,
            houseNo: houseNo,
            moo: moo,
            roadOrSoi: roadOrSoi,
            subdistrict: subdistrict,
            district: district,
            province: province,
            zoneCode: zoneCode,
            refCode: refCode,
            lat: lat,
            lng: lng,
            gpsAccuracy: gpsAccuracy,
            visitStatus: visitStatus,
            note: note,
            photoPath: photoPath,
            photoDriveId: photoDriveId,
            assignee: assignee,
            recipientName: recipientName,
            recipientRole: recipientRole,
            syncStatus: syncStatus,
            deletedAt: deletedAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            Value<int> version = const Value.absent(),
            required String houseNo,
            Value<String> moo = const Value.absent(),
            Value<String> roadOrSoi = const Value.absent(),
            Value<String> subdistrict = const Value.absent(),
            Value<String> district = const Value.absent(),
            Value<String> province = const Value.absent(),
            Value<String?> zoneCode = const Value.absent(),
            Value<String?> refCode = const Value.absent(),
            required double lat,
            required double lng,
            Value<double?> gpsAccuracy = const Value.absent(),
            Value<String> visitStatus = const Value.absent(),
            Value<String> note = const Value.absent(),
            Value<String?> photoPath = const Value.absent(),
            Value<String?> photoDriveId = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            Value<String> recipientName = const Value.absent(),
            Value<String> recipientRole = const Value.absent(),
            Value<String> syncStatus = const Value.absent(),
            Value<DateTime?> deletedAt = const Value.absent(),
            required DateTime updatedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              HousePinsCompanion.insert(
            id: id,
            version: version,
            houseNo: houseNo,
            moo: moo,
            roadOrSoi: roadOrSoi,
            subdistrict: subdistrict,
            district: district,
            province: province,
            zoneCode: zoneCode,
            refCode: refCode,
            lat: lat,
            lng: lng,
            gpsAccuracy: gpsAccuracy,
            visitStatus: visitStatus,
            note: note,
            photoPath: photoPath,
            photoDriveId: photoDriveId,
            assignee: assignee,
            recipientName: recipientName,
            recipientRole: recipientRole,
            syncStatus: syncStatus,
            deletedAt: deletedAt,
            updatedAt: updatedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$HousePinsTable, HousePin>(table),
                    BaseReferences<_$AppDatabase, $HousePinsTable, HousePin>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$HousePinsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $HousePinsTable,
    HousePin,
    $$HousePinsTableFilterComposer,
    $$HousePinsTableOrderingComposer,
    $$HousePinsTableAnnotationComposer,
    $$HousePinsTableCreateCompanionBuilder,
    $$HousePinsTableUpdateCompanionBuilder,
    (HousePin, BaseReferences<_$AppDatabase, $HousePinsTable, HousePin>),
    HousePin,
    PrefetchHooks Function()>;
typedef $$SyncMetaTableCreateCompanionBuilder = SyncMetaCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$SyncMetaTableUpdateCompanionBuilder = SyncMetaCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$SyncMetaTableFilterComposer
    extends Composer<_$AppDatabase, $SyncMetaTable> {
  $$SyncMetaTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
      column: $table.key, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get value => $composableBuilder(
      column: $table.value, builder: (column) => ColumnFilters(column));
}

class $$SyncMetaTableOrderingComposer
    extends Composer<_$AppDatabase, $SyncMetaTable> {
  $$SyncMetaTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
      column: $table.key, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get value => $composableBuilder(
      column: $table.value, builder: (column) => ColumnOrderings(column));
}

class $$SyncMetaTableAnnotationComposer
    extends Composer<_$AppDatabase, $SyncMetaTable> {
  $$SyncMetaTableAnnotationComposer({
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

class $$SyncMetaTableTableManager extends RootTableManager<
    _$AppDatabase,
    $SyncMetaTable,
    SyncMetaData,
    $$SyncMetaTableFilterComposer,
    $$SyncMetaTableOrderingComposer,
    $$SyncMetaTableAnnotationComposer,
    $$SyncMetaTableCreateCompanionBuilder,
    $$SyncMetaTableUpdateCompanionBuilder,
    (SyncMetaData, BaseReferences<_$AppDatabase, $SyncMetaTable, SyncMetaData>),
    SyncMetaData,
    PrefetchHooks Function()> {
  $$SyncMetaTableTableManager(_$AppDatabase db, $SyncMetaTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$SyncMetaTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$SyncMetaTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$SyncMetaTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              SyncMetaCompanion(
            key: key,
            value: value,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) =>
              SyncMetaCompanion.insert(
            key: key,
            value: value,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$SyncMetaTable, SyncMetaData>(table),
                    BaseReferences<_$AppDatabase, $SyncMetaTable, SyncMetaData>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$SyncMetaTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $SyncMetaTable,
    SyncMetaData,
    $$SyncMetaTableFilterComposer,
    $$SyncMetaTableOrderingComposer,
    $$SyncMetaTableAnnotationComposer,
    $$SyncMetaTableCreateCompanionBuilder,
    $$SyncMetaTableUpdateCompanionBuilder,
    (SyncMetaData, BaseReferences<_$AppDatabase, $SyncMetaTable, SyncMetaData>),
    SyncMetaData,
    PrefetchHooks Function()>;
typedef $$PlaceLandmarksTableCreateCompanionBuilder = PlaceLandmarksCompanion
    Function({
  required String id,
  required String name,
  Value<String> nameEn,
  Value<String> placeType,
  Value<String> soi,
  Value<String> road,
  required double lat,
  required double lng,
  Value<int> rowid,
});
typedef $$PlaceLandmarksTableUpdateCompanionBuilder = PlaceLandmarksCompanion
    Function({
  Value<String> id,
  Value<String> name,
  Value<String> nameEn,
  Value<String> placeType,
  Value<String> soi,
  Value<String> road,
  Value<double> lat,
  Value<double> lng,
  Value<int> rowid,
});

class $$PlaceLandmarksTableFilterComposer
    extends Composer<_$AppDatabase, $PlaceLandmarksTable> {
  $$PlaceLandmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get nameEn => $composableBuilder(
      column: $table.nameEn, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get placeType => $composableBuilder(
      column: $table.placeType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get soi => $composableBuilder(
      column: $table.soi, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get road => $composableBuilder(
      column: $table.road, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get lat => $composableBuilder(
      column: $table.lat, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get lng => $composableBuilder(
      column: $table.lng, builder: (column) => ColumnFilters(column));
}

class $$PlaceLandmarksTableOrderingComposer
    extends Composer<_$AppDatabase, $PlaceLandmarksTable> {
  $$PlaceLandmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(
      column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get nameEn => $composableBuilder(
      column: $table.nameEn, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get placeType => $composableBuilder(
      column: $table.placeType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get soi => $composableBuilder(
      column: $table.soi, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get road => $composableBuilder(
      column: $table.road, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get lat => $composableBuilder(
      column: $table.lat, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get lng => $composableBuilder(
      column: $table.lng, builder: (column) => ColumnOrderings(column));
}

class $$PlaceLandmarksTableAnnotationComposer
    extends Composer<_$AppDatabase, $PlaceLandmarksTable> {
  $$PlaceLandmarksTableAnnotationComposer({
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

  GeneratedColumn<String> get nameEn =>
      $composableBuilder(column: $table.nameEn, builder: (column) => column);

  GeneratedColumn<String> get placeType =>
      $composableBuilder(column: $table.placeType, builder: (column) => column);

  GeneratedColumn<String> get soi =>
      $composableBuilder(column: $table.soi, builder: (column) => column);

  GeneratedColumn<String> get road =>
      $composableBuilder(column: $table.road, builder: (column) => column);

  GeneratedColumn<double> get lat =>
      $composableBuilder(column: $table.lat, builder: (column) => column);

  GeneratedColumn<double> get lng =>
      $composableBuilder(column: $table.lng, builder: (column) => column);
}

class $$PlaceLandmarksTableTableManager extends RootTableManager<
    _$AppDatabase,
    $PlaceLandmarksTable,
    PlaceLandmark,
    $$PlaceLandmarksTableFilterComposer,
    $$PlaceLandmarksTableOrderingComposer,
    $$PlaceLandmarksTableAnnotationComposer,
    $$PlaceLandmarksTableCreateCompanionBuilder,
    $$PlaceLandmarksTableUpdateCompanionBuilder,
    (
      PlaceLandmark,
      BaseReferences<_$AppDatabase, $PlaceLandmarksTable, PlaceLandmark>
    ),
    PlaceLandmark,
    PrefetchHooks Function()> {
  $$PlaceLandmarksTableTableManager(
      _$AppDatabase db, $PlaceLandmarksTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PlaceLandmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PlaceLandmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PlaceLandmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> name = const Value.absent(),
            Value<String> nameEn = const Value.absent(),
            Value<String> placeType = const Value.absent(),
            Value<String> soi = const Value.absent(),
            Value<String> road = const Value.absent(),
            Value<double> lat = const Value.absent(),
            Value<double> lng = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              PlaceLandmarksCompanion(
            id: id,
            name: name,
            nameEn: nameEn,
            placeType: placeType,
            soi: soi,
            road: road,
            lat: lat,
            lng: lng,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String name,
            Value<String> nameEn = const Value.absent(),
            Value<String> placeType = const Value.absent(),
            Value<String> soi = const Value.absent(),
            Value<String> road = const Value.absent(),
            required double lat,
            required double lng,
            Value<int> rowid = const Value.absent(),
          }) =>
              PlaceLandmarksCompanion.insert(
            id: id,
            name: name,
            nameEn: nameEn,
            placeType: placeType,
            soi: soi,
            road: road,
            lat: lat,
            lng: lng,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$PlaceLandmarksTable, PlaceLandmark>(table),
                    BaseReferences<_$AppDatabase, $PlaceLandmarksTable,
                        PlaceLandmark>(db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$PlaceLandmarksTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $PlaceLandmarksTable,
    PlaceLandmark,
    $$PlaceLandmarksTableFilterComposer,
    $$PlaceLandmarksTableOrderingComposer,
    $$PlaceLandmarksTableAnnotationComposer,
    $$PlaceLandmarksTableCreateCompanionBuilder,
    $$PlaceLandmarksTableUpdateCompanionBuilder,
    (
      PlaceLandmark,
      BaseReferences<_$AppDatabase, $PlaceLandmarksTable, PlaceLandmark>
    ),
    PlaceLandmark,
    PrefetchHooks Function()>;
typedef $$VisitLogsTableCreateCompanionBuilder = VisitLogsCompanion Function({
  required String id,
  required String pinId,
  Value<String> visitStatus,
  Value<String> note,
  Value<String?> photoPath,
  Value<String> assignee,
  required DateTime visitedAt,
  Value<int> rowid,
});
typedef $$VisitLogsTableUpdateCompanionBuilder = VisitLogsCompanion Function({
  Value<String> id,
  Value<String> pinId,
  Value<String> visitStatus,
  Value<String> note,
  Value<String?> photoPath,
  Value<String> assignee,
  Value<DateTime> visitedAt,
  Value<int> rowid,
});

class $$VisitLogsTableFilterComposer
    extends Composer<_$AppDatabase, $VisitLogsTable> {
  $$VisitLogsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get pinId => $composableBuilder(
      column: $table.pinId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get note => $composableBuilder(
      column: $table.note, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get photoPath => $composableBuilder(
      column: $table.photoPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get visitedAt => $composableBuilder(
      column: $table.visitedAt, builder: (column) => ColumnFilters(column));
}

class $$VisitLogsTableOrderingComposer
    extends Composer<_$AppDatabase, $VisitLogsTable> {
  $$VisitLogsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get pinId => $composableBuilder(
      column: $table.pinId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get note => $composableBuilder(
      column: $table.note, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get photoPath => $composableBuilder(
      column: $table.photoPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get visitedAt => $composableBuilder(
      column: $table.visitedAt, builder: (column) => ColumnOrderings(column));
}

class $$VisitLogsTableAnnotationComposer
    extends Composer<_$AppDatabase, $VisitLogsTable> {
  $$VisitLogsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get pinId =>
      $composableBuilder(column: $table.pinId, builder: (column) => column);

  GeneratedColumn<String> get visitStatus => $composableBuilder(
      column: $table.visitStatus, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<String> get photoPath =>
      $composableBuilder(column: $table.photoPath, builder: (column) => column);

  GeneratedColumn<String> get assignee =>
      $composableBuilder(column: $table.assignee, builder: (column) => column);

  GeneratedColumn<DateTime> get visitedAt =>
      $composableBuilder(column: $table.visitedAt, builder: (column) => column);
}

class $$VisitLogsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $VisitLogsTable,
    VisitLog,
    $$VisitLogsTableFilterComposer,
    $$VisitLogsTableOrderingComposer,
    $$VisitLogsTableAnnotationComposer,
    $$VisitLogsTableCreateCompanionBuilder,
    $$VisitLogsTableUpdateCompanionBuilder,
    (VisitLog, BaseReferences<_$AppDatabase, $VisitLogsTable, VisitLog>),
    VisitLog,
    PrefetchHooks Function()> {
  $$VisitLogsTableTableManager(_$AppDatabase db, $VisitLogsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$VisitLogsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$VisitLogsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$VisitLogsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> pinId = const Value.absent(),
            Value<String> visitStatus = const Value.absent(),
            Value<String> note = const Value.absent(),
            Value<String?> photoPath = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            Value<DateTime> visitedAt = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              VisitLogsCompanion(
            id: id,
            pinId: pinId,
            visitStatus: visitStatus,
            note: note,
            photoPath: photoPath,
            assignee: assignee,
            visitedAt: visitedAt,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String pinId,
            Value<String> visitStatus = const Value.absent(),
            Value<String> note = const Value.absent(),
            Value<String?> photoPath = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            required DateTime visitedAt,
            Value<int> rowid = const Value.absent(),
          }) =>
              VisitLogsCompanion.insert(
            id: id,
            pinId: pinId,
            visitStatus: visitStatus,
            note: note,
            photoPath: photoPath,
            assignee: assignee,
            visitedAt: visitedAt,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$VisitLogsTable, VisitLog>(table),
                    BaseReferences<_$AppDatabase, $VisitLogsTable, VisitLog>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$VisitLogsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $VisitLogsTable,
    VisitLog,
    $$VisitLogsTableFilterComposer,
    $$VisitLogsTableOrderingComposer,
    $$VisitLogsTableAnnotationComposer,
    $$VisitLogsTableCreateCompanionBuilder,
    $$VisitLogsTableUpdateCompanionBuilder,
    (VisitLog, BaseReferences<_$AppDatabase, $VisitLogsTable, VisitLog>),
    VisitLog,
    PrefetchHooks Function()>;
typedef $$TripLogsTableCreateCompanionBuilder = TripLogsCompanion Function({
  required String id,
  required String title,
  required DateTime startedAt,
  Value<DateTime?> endedAt,
  Value<double> distanceKm,
  Value<int> durationMinutes,
  Value<String> pointsJson,
  Value<String> assignee,
  Value<int> rowid,
});
typedef $$TripLogsTableUpdateCompanionBuilder = TripLogsCompanion Function({
  Value<String> id,
  Value<String> title,
  Value<DateTime> startedAt,
  Value<DateTime?> endedAt,
  Value<double> distanceKm,
  Value<int> durationMinutes,
  Value<String> pointsJson,
  Value<String> assignee,
  Value<int> rowid,
});

class $$TripLogsTableFilterComposer
    extends Composer<_$AppDatabase, $TripLogsTable> {
  $$TripLogsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get startedAt => $composableBuilder(
      column: $table.startedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get endedAt => $composableBuilder(
      column: $table.endedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get distanceKm => $composableBuilder(
      column: $table.distanceKm, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get durationMinutes => $composableBuilder(
      column: $table.durationMinutes,
      builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get pointsJson => $composableBuilder(
      column: $table.pointsJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnFilters(column));
}

class $$TripLogsTableOrderingComposer
    extends Composer<_$AppDatabase, $TripLogsTable> {
  $$TripLogsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
      column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(
      column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get startedAt => $composableBuilder(
      column: $table.startedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get endedAt => $composableBuilder(
      column: $table.endedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get distanceKm => $composableBuilder(
      column: $table.distanceKm, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get durationMinutes => $composableBuilder(
      column: $table.durationMinutes,
      builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get pointsJson => $composableBuilder(
      column: $table.pointsJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get assignee => $composableBuilder(
      column: $table.assignee, builder: (column) => ColumnOrderings(column));
}

class $$TripLogsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TripLogsTable> {
  $$TripLogsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<DateTime> get startedAt =>
      $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get endedAt =>
      $composableBuilder(column: $table.endedAt, builder: (column) => column);

  GeneratedColumn<double> get distanceKm => $composableBuilder(
      column: $table.distanceKm, builder: (column) => column);

  GeneratedColumn<int> get durationMinutes => $composableBuilder(
      column: $table.durationMinutes, builder: (column) => column);

  GeneratedColumn<String> get pointsJson => $composableBuilder(
      column: $table.pointsJson, builder: (column) => column);

  GeneratedColumn<String> get assignee =>
      $composableBuilder(column: $table.assignee, builder: (column) => column);
}

class $$TripLogsTableTableManager extends RootTableManager<
    _$AppDatabase,
    $TripLogsTable,
    TripLog,
    $$TripLogsTableFilterComposer,
    $$TripLogsTableOrderingComposer,
    $$TripLogsTableAnnotationComposer,
    $$TripLogsTableCreateCompanionBuilder,
    $$TripLogsTableUpdateCompanionBuilder,
    (TripLog, BaseReferences<_$AppDatabase, $TripLogsTable, TripLog>),
    TripLog,
    PrefetchHooks Function()> {
  $$TripLogsTableTableManager(_$AppDatabase db, $TripLogsTable table)
      : super(TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TripLogsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TripLogsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TripLogsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> id = const Value.absent(),
            Value<String> title = const Value.absent(),
            Value<DateTime> startedAt = const Value.absent(),
            Value<DateTime?> endedAt = const Value.absent(),
            Value<double> distanceKm = const Value.absent(),
            Value<int> durationMinutes = const Value.absent(),
            Value<String> pointsJson = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              TripLogsCompanion(
            id: id,
            title: title,
            startedAt: startedAt,
            endedAt: endedAt,
            distanceKm: distanceKm,
            durationMinutes: durationMinutes,
            pointsJson: pointsJson,
            assignee: assignee,
            rowid: rowid,
          ),
          createCompanionCallback: ({
            required String id,
            required String title,
            required DateTime startedAt,
            Value<DateTime?> endedAt = const Value.absent(),
            Value<double> distanceKm = const Value.absent(),
            Value<int> durationMinutes = const Value.absent(),
            Value<String> pointsJson = const Value.absent(),
            Value<String> assignee = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) =>
              TripLogsCompanion.insert(
            id: id,
            title: title,
            startedAt: startedAt,
            endedAt: endedAt,
            distanceKm: distanceKm,
            durationMinutes: durationMinutes,
            pointsJson: pointsJson,
            assignee: assignee,
            rowid: rowid,
          ),
          withReferenceMapper: (p0) => p0
              .map((e) => (
                    e.readTable<$TripLogsTable, TripLog>(table),
                    BaseReferences<_$AppDatabase, $TripLogsTable, TripLog>(
                        db, table, e)
                  ))
              .toList(),
          prefetchHooksCallback: null,
        ));
}

typedef $$TripLogsTableProcessedTableManager = ProcessedTableManager<
    _$AppDatabase,
    $TripLogsTable,
    TripLog,
    $$TripLogsTableFilterComposer,
    $$TripLogsTableOrderingComposer,
    $$TripLogsTableAnnotationComposer,
    $$TripLogsTableCreateCompanionBuilder,
    $$TripLogsTableUpdateCompanionBuilder,
    (TripLog, BaseReferences<_$AppDatabase, $TripLogsTable, TripLog>),
    TripLog,
    PrefetchHooks Function()>;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$HousePinsTableTableManager get housePins =>
      $$HousePinsTableTableManager(_db, _db.housePins);
  $$SyncMetaTableTableManager get syncMeta =>
      $$SyncMetaTableTableManager(_db, _db.syncMeta);
  $$PlaceLandmarksTableTableManager get placeLandmarks =>
      $$PlaceLandmarksTableTableManager(_db, _db.placeLandmarks);
  $$VisitLogsTableTableManager get visitLogs =>
      $$VisitLogsTableTableManager(_db, _db.visitLogs);
  $$TripLogsTableTableManager get tripLogs =>
      $$TripLogsTableTableManager(_db, _db.tripLogs);
}
