// Security regression test: a STRUCTURALLY VALID backup whose records violate
// the domain field rules (empty title, out-of-range progress, over-length
// title) is rejected on import before any write.
//
// The JSON/CSV codecs validate shape, enum tokens, and timestamps, but do NOT
// range-check progress or require a non-empty title — those are create-time
// domain rules. DriftBackupService._validateImported enforces them (plus
// length caps) at the import boundary so a crafted backup cannot slip an
// empty/huge title or an out-of-range progress past the rules the UI applies.
// Both inspect() and restore() must reject such a file with a
// BackupImportException and leave the database byte-identical (R12.1, R12.2).
//
// Exercises real Drift I/O over an in-memory database and real on-disk file
// reads, so it runs under flutter_test.
library wishable.test.data.backup_import_validation_test;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wishable/data/app_database.dart';
import 'package:wishable/data/repositories/drift_backup_service.dart';
import 'package:wishable/data/repositories/drift_category_repository.dart';
import 'package:wishable/data/repositories/drift_wish_repository.dart';
import 'package:wishable/domain/backup.dart';
import 'package:wishable/domain/category.dart';
import 'package:wishable/domain/priority.dart';
import 'package:wishable/domain/wish.dart';
import 'package:wishable/domain/wish_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  var fileCounter = 0;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wishable_import_valid_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Builds a service over a fresh in-memory DB seeded with one wish, runs
  /// [mutate] over a valid exported JSON string to inject a defect, and asserts
  /// both inspect() and restore() reject the result without touching the DB.
  Future<void> expectRejected(String Function(String validJson) mutate) async {
    final AppDatabase db = AppDatabase.forExecutor(NativeDatabase.memory());
    try {
      final wishes = DriftWishRepository(db);
      final categories = DriftCategoryRepository(db);
      final service = DriftBackupService(
        db,
        wishRepository: wishes,
        categoryRepository: categories,
      );

      final Category learn = await categories.getOrCreateByName('Learn');
      await wishes.create(WishDraft(
        title: 'Keep me safe',
        description: 'untouched',
        categoryId: learn.id,
        priority: Priority.medium,
      ));
      final List<Wish> before = await wishes.getAll();
      expect(before, hasLength(1));

      // Export a genuinely valid JSON backup, then inject the defect.
      final BackupBytes exported =
          await service.exportToBytes(BackupFormat.json);
      final String validJson = String.fromCharCodes(exported.bytes);
      final String tampered = mutate(validJson);
      // Sanity: the mutation actually changed the payload.
      expect(tampered, isNot(validJson));

      final String path = p.join(tempDir.path, 'tampered_${fileCounter++}.json');
      await File(path).writeAsString(tampered, flush: true);
      final ImportFile file = ImportFile(path: path, format: BackupFormat.json);

      await expectLater(
        service.inspect(file),
        throwsA(isA<BackupImportException>()),
      );
      expect(await wishes.getAll(), hasLength(1),
          reason: 'inspect must not write');

      await expectLater(
        service.restore(file),
        throwsA(isA<BackupImportException>()),
      );
      final List<Wish> after = await wishes.getAll();
      expect(after, hasLength(1), reason: 'restore must roll back');
      expect(after.single.title, before.single.title);
    } finally {
      await db.close();
    }
  }

  test('a blank title is rejected on import', () async {
    await expectRejected((String json) =>
        json.replaceFirst('"Keep me safe"', '"   "'));
  });

  test('an out-of-range progress is rejected on import', () async {
    // The seeded wish is created with progress 0; push it out of range.
    await expectRejected((String json) =>
        json.replaceFirst('"progress": 0', '"progress": 9999'));
  });

  test('an over-length title is rejected on import', () async {
    final String huge = 'x' * 5000;
    await expectRejected((String json) =>
        json.replaceFirst('"Keep me safe"', '"$huge"'));
  });

  test('a valid backup still imports cleanly (guard does not over-reject)',
      () async {
    final AppDatabase db = AppDatabase.forExecutor(NativeDatabase.memory());
    try {
      final wishes = DriftWishRepository(db);
      final categories = DriftCategoryRepository(db);
      final service = DriftBackupService(
        db,
        wishRepository: wishes,
        categoryRepository: categories,
      );
      final Category learn = await categories.getOrCreateByName('Learn');
      await wishes.create(WishDraft(
        title: 'Ordinary wish',
        description: 'fine',
        categoryId: learn.id,
        priority: Priority.high,
      ));

      final BackupBytes exported =
          await service.exportToBytes(BackupFormat.json);
      final String path = p.join(tempDir.path, 'valid_${fileCounter++}.json');
      await File(path).writeAsString(
        String.fromCharCodes(exported.bytes),
        flush: true,
      );
      final ImportFile file = ImportFile(path: path, format: BackupFormat.json);

      final ImportPreview preview = await service.inspect(file);
      expect(preview.wishCount, 1);
      // Restore over the same DB succeeds and keeps the wish.
      await service.restore(file);
      final List<Wish> after = await wishes.getAll();
      expect(after, hasLength(1));
      expect(after.single.title, 'Ordinary wish');
    } finally {
      await db.close();
    }
  });
}
