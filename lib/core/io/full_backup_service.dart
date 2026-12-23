import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../db/app_database.dart';

class FullBackupSummary {
  const FullBackupSummary({
    this.file,
    required this.pinCount,
    required this.visitCount,
    required this.tripCount,
    required this.photoCount,
  });

  final File? file;
  final int pinCount;
  final int visitCount;
  final int tripCount;
  final int photoCount;
}

/// Exports and restores all user pins, visit logs, trip logs, and local photos
/// as a single portable `.zip` archive so officers can easily migrate to a new phone.
class FullBackupService {
  const FullBackupService(this._db);

  final AppDatabase _db;

  Future<FullBackupSummary> exportBackupZip({Directory? outputDirOverride}) async {
    final pins = await _db.select(_db.housePins).get();
    final visits = await _db.select(_db.visitLogs).get();
    final trips = await _db.select(_db.tripLogs).get();

    final archive = Archive();
    final addedPhotos = <String>{};
    final pinRows = <Map<String, dynamic>>[];

    for (final pin in pins) {
      String? photoArchiveName;
      final localPath = pin.photoPath?.trim() ?? '';
      if (localPath.isNotEmpty) {
        final f = File(localPath);
        if (await f.exists() && await f.length() > 0) {
          final baseName = p.basename(f.path);
          photoArchiveName = baseName;
          if (addedPhotos.add(baseName)) {
            final bytes = await f.readAsBytes();
            archive.addFile(ArchiveFile('photos/$baseName', bytes.length, bytes));
          }
        }
      }
      final map = pin.toJson();
      map['photoArchiveName'] = photoArchiveName;
      pinRows.add(map);
    }

    final payload = {
      'format': 'mymap_full_backup_v1',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'pins': pinRows,
      'visit_logs': visits.map((v) => v.toJson()).toList(growable: false),
      'trip_logs': trips.map((t) => t.toJson()).toList(growable: false),
    };
    final jsonBytes = utf8.encode(jsonEncode(payload));
    archive.addFile(ArchiveFile('backup_data.json', jsonBytes.length, jsonBytes));

    final zipBytes = ZipEncoder().encode(archive);
    final dir = outputDirOverride ?? await getTemporaryDirectory();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final outFile = File(p.join(dir.path, 'mymap_backup_$stamp.zip'));
    await outFile.writeAsBytes(zipBytes, flush: true);

    return FullBackupSummary(
      file: outFile,
      pinCount: pins.length,
      visitCount: visits.length,
      tripCount: trips.length,
      photoCount: addedPhotos.length,
    );
  }

  Future<FullBackupSummary> restoreBackupZip(
    File zipFile, {
    Directory? photoDirOverride,
  }) async {
    final bytes = await zipFile.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? dataFile;
    for (final entry in archive.files) {
      if (entry.isFile && entry.name == 'backup_data.json') {
        dataFile = entry;
        break;
      }
    }
    if (dataFile == null) {
      throw const FormatException('ไฟล์ .zip นี้ไม่ใช่ไฟล์สำรองข้อมูลของ MyMap');
    }

    final decoded = jsonDecode(utf8.decode(dataFile.content as List<int>)) as Map<String, dynamic>;
    final photoDir = photoDirOverride ??
        Directory(p.join((await getApplicationDocumentsDirectory()).path, 'pin_photos'));
    if (!await photoDir.exists()) {
      await photoDir.create(recursive: true);
    }

    // 1. Restore bundled photos
    final restoredPhotoPaths = <String, String>{};
    for (final entry in archive.files) {
      if (!entry.isFile || !entry.name.startsWith('photos/')) continue;
      final baseName = p.basename(entry.name);
      if (baseName.isEmpty) continue;
      final target = File(p.join(photoDir.path, baseName));
      await target.writeAsBytes(entry.content as List<int>, flush: true);
      restoredPhotoPaths[baseName] = target.path;
    }

    // 2. Restore house pins (additive merge via upsert)
    var pinCount = 0;
    final rawPins = (decoded['pins'] as List?) ?? const [];
    for (final item in rawPins) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final photoName = map.remove('photoArchiveName')?.toString();
      if (photoName != null && restoredPhotoPaths.containsKey(photoName)) {
        map['photoPath'] = restoredPhotoPaths[photoName];
      }
      final pin = HousePin.fromJson(map);
      await _db.upsertPin(pin.toCompanion(false));
      pinCount++;
    }

    // 3. Restore visit logs
    var visitCount = 0;
    final rawVisits = (decoded['visit_logs'] as List?) ?? const [];
    for (final item in rawVisits) {
      if (item is! Map) continue;
      final v = VisitLog.fromJson(Map<String, dynamic>.from(item));
      await _db.into(_db.visitLogs).insertOnConflictUpdate(v.toCompanion(false));
      visitCount++;
    }

    // 4. Restore trip logs
    var tripCount = 0;
    final rawTrips = (decoded['trip_logs'] as List?) ?? const [];
    for (final item in rawTrips) {
      if (item is! Map) continue;
      final t = TripLog.fromJson(Map<String, dynamic>.from(item));
      await _db.into(_db.tripLogs).insertOnConflictUpdate(t.toCompanion(false));
      tripCount++;
    }

    return FullBackupSummary(
      pinCount: pinCount,
      visitCount: visitCount,
      tripCount: tripCount,
      photoCount: restoredPhotoPaths.length,
    );
  }
}
