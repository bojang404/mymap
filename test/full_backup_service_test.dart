import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/full_backup_service.dart';
import 'package:path/path.dart' as p;

void main() {
  test('FullBackupService exports and restores pins and local photos in a single zip', () async {
    final tempDir = await Directory.systemTemp.createTemp('mymap_backup_test_');
    final db1 = AppDatabase(NativeDatabase.memory());
    final db2 = AppDatabase(NativeDatabase.memory());

    try {
      final photoFile = File(p.join(tempDir.path, 'house_99.jpg'));
      await photoFile.writeAsBytes(const [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

      final now = DateTime.now().toUtc();
      await db1.upsertPin(
        HousePinsCompanion.insert(
          id: 'pin_backup_1',
          houseNo: '99/1',
          moo: const Value('4'),
          subdistrict: const Value('เมืองพล'),
          district: const Value('พล'),
          lat: 15.8150,
          lng: 102.6000,
          photoPath: Value(photoFile.path),
          updatedAt: now,
        ),
      );

      final exported = await FullBackupService(db1).exportBackupZip(outputDirOverride: tempDir);
      expect(exported.file, isNotNull);
      expect(await exported.file!.exists(), isTrue);
      expect(exported.pinCount, 1);
      expect(exported.photoCount, 1);

      final restorePhotosDir = Directory(p.join(tempDir.path, 'restored_photos'));
      final restored = await FullBackupService(db2).restoreBackupZip(
        exported.file!,
        photoDirOverride: restorePhotosDir,
      );
      expect(restored.pinCount, 1);
      expect(restored.photoCount, 1);

      final restoredPin = await db2.getPinById('pin_backup_1');
      expect(restoredPin, isNotNull);
      expect(restoredPin!.houseNo, '99/1');
      expect(restoredPin.photoPath, isNotNull);
      expect(await File(restoredPin.photoPath!).exists(), isTrue);
    } finally {
      await db1.close();
      await db2.close();
      await tempDir.delete(recursive: true);
    }
  });
}
