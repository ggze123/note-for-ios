import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/storage/app_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('PageSizePt extended constants', () {
    test('defines letterLandscape, a5Portrait, and a5Landscape dimensions', () {
      expect(PageSizePt.letterLandscape.width, 792.0);
      expect(PageSizePt.letterLandscape.height, 612.0);
      expect(PageSizePt.a5Portrait.width, 419.53);
      expect(PageSizePt.a5Portrait.height, 595.28);
      expect(PageSizePt.a5Landscape.width, 595.28);
      expect(PageSizePt.a5Landscape.height, 419.53);
    });
  });

  group('AppDatabase', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.inMemory();
    });

    tearDown(() => db.close());

    Future<void> seedHierarchy() async {
      const now = 1700000000000;

      await db.into(db.folders).insert(
            FoldersCompanion.insert(
              id: 'folder-parent',
              createdAt: now,
              updatedAt: now,
              name: 'University',
              colorHex: '#0D9488',
            ),
          );

      await db.into(db.folders).insert(
            FoldersCompanion.insert(
              id: 'folder-child',
              createdAt: now,
              updatedAt: now,
              name: 'Math 101',
              parentFolderId: const Value('folder-parent'),
              colorHex: '#2563EB',
            ),
          );

      await db.into(db.notebooks).insert(
            NotebooksCompanion.insert(
              id: 'nb-1',
              createdAt: now,
              updatedAt: now,
              folderId: const Value('folder-child'),
              title: 'Lecture Notes',
              coverStyle: '#0D9488',
              defaultPaperTemplate: 'ruled',
              defaultPageWidthPt: PageSizePt.a4Portrait.width,
              defaultPageHeightPt: PageSizePt.a4Portrait.height,
            ),
          );

      await db.into(db.pages).insert(
            PagesCompanion.insert(
              id: 'page-1',
              createdAt: now,
              updatedAt: now,
              notebookId: 'nb-1',
              sortOrder: 0,
              pageWidthPt: PageSizePt.a4Portrait.width,
              pageHeightPt: PageSizePt.a4Portrait.height,
              backgroundType: 'template',
              templateType: const Value('ruled'),
            ),
          );

      await db.into(db.pages).insert(
            PagesCompanion.insert(
              id: 'page-2',
              createdAt: now,
              updatedAt: now,
              notebookId: 'nb-1',
              sortOrder: 1,
              pageWidthPt: PageSizePt.a4Portrait.width,
              pageHeightPt: PageSizePt.a4Portrait.height,
              backgroundType: 'template',
              templateType: const Value('grid'),
            ),
          );
    }

    test(
      'inserts folder -> subfolder -> notebook -> 2 pages with sync defaults',
      () async {
        await seedHierarchy();

        final folders = await db.select(db.folders).get();
        final notebooks = await db.select(db.notebooks).get();
        final pages = await db.select(db.pages).get();

        expect(folders, hasLength(2));
        for (final folder in folders) {
          expect(folder.syncVersion, 0);
          expect(folder.deletedAt, isNull);
        }

        expect(notebooks, hasLength(1));
        expect(notebooks.single.folderId, 'folder-child');
        expect(notebooks.single.syncVersion, 0);
        expect(notebooks.single.deletedAt, isNull);

        expect(pages, hasLength(2));
        for (final page in pages) {
          expect(page.notebookId, 'nb-1');
          expect(page.syncVersion, 0);
          expect(page.deletedAt, isNull);
        }
      },
    );

    test('deleting a notebook cascades deletion to all its pages', () async {
      await seedHierarchy();

      await (db.delete(db.notebooks)..where((t) => t.id.equals('nb-1'))).go();

      final notebooks = await db.select(db.notebooks).get();
      final pages = await db.select(db.pages).get();
      expect(notebooks, isEmpty);
      expect(pages, isEmpty);
    });

    test(
      'deleting parent folder cascades to subfolder, notebook, and pages',
      () async {
        await seedHierarchy();

        await (db.delete(db.folders)
              ..where((t) => t.id.equals('folder-parent')))
            .go();

        expect(await db.select(db.folders).get(), isEmpty);
        expect(await db.select(db.notebooks).get(), isEmpty);
        expect(await db.select(db.pages).get(), isEmpty);
      },
    );

    test(
      'inserting a page with non-existent notebookId throws SqliteException',
      () async {
        const now = 1700000000000;

        await expectLater(
          db.into(db.pages).insert(
                PagesCompanion.insert(
                  id: 'orphan-page',
                  createdAt: now,
                  updatedAt: now,
                  notebookId: 'does-not-exist',
                  sortOrder: 0,
                  pageWidthPt: PageSizePt.a4Portrait.width,
                  pageHeightPt: PageSizePt.a4Portrait.height,
                  backgroundType: 'template',
                  templateType: const Value('blank'),
                ),
              ),
          throwsA(isA<SqliteException>()),
        );
      },
    );
  });

  group('AppDatabase.openAt', () {
    test('persists data on disk across reopen with foreign keys enabled', () async {
      final tempDir = await Directory.systemTemp.createTemp('noteeiei_db_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dbFile = File(p.join(tempDir.path, 'library.sqlite'));
      final db1 = AppDatabase.openAt(dbFile);
      const now = 1700000000000;

      await db1.into(db1.notebooks).insert(
            NotebooksCompanion.insert(
              id: 'disk-nb-1',
              createdAt: now,
              updatedAt: now,
              title: 'Disk Notebook',
              coverStyle: '#0D9488',
              defaultPaperTemplate: 'blank',
              defaultPageWidthPt: PageSizePt.a5Portrait.width,
              defaultPageHeightPt: PageSizePt.a5Portrait.height,
            ),
          );
      await db1.close();

      final db2 = AppDatabase.openAt(dbFile);
      addTearDown(db2.close);

      final notebooks = await db2.select(db2.notebooks).get();
      expect(notebooks, hasLength(1));
      expect(notebooks.single.title, 'Disk Notebook');
      expect(notebooks.single.defaultPageWidthPt, PageSizePt.a5Portrait.width);
      expect(notebooks.single.syncVersion, 0);
    });
  });
}
