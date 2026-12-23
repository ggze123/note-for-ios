import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/geometry/page_coordinate_transform.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/app_database.dart' as db_schema;
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/backup_archive_service.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:noteeiei/features/library/data/library_repository.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

class _HookedAssetStore extends AssetStore {
  _HookedAssetStore(super.rootDir, {this.onAfterImageStored});

  final Future<void> Function(String assetId)? onAfterImageStored;

  @override
  Future<String> storeImageBytes(
    Uint8List bytes, {
    required String extension,
  }) async {
    final assetId = await super.storeImageBytes(bytes, extension: extension);
    final hook = onAfterImageStored;
    if (hook != null) {
      await hook(assetId);
    }
    return assetId;
  }
}

class _TestEnv {
  _TestEnv({
    required this.tempDir,
    required this.db,
    required this.pageStore,
    required this.assetStore,
    required this.repository,
    required this.backupService,
  });

  final Directory tempDir;
  final db_schema.AppDatabase db;
  final PageContentStore pageStore;
  final AssetStore assetStore;
  final LibraryRepository repository;
  final BackupArchiveService backupService;
  bool _disposed = false;

  static Future<_TestEnv> create({
    required String prefix,
    DateTime Function()? nowUtc,
    int Function()? nowMs,
    AssetStore Function(Directory tempDir)? assetStoreBuilder,
    int maxArchiveEntries = BackupArchiveService.maxArchiveEntries,
    int maxJsonEntryBytes = BackupArchiveService.maxJsonEntryBytes,
    int maxAssetEntryBytes = BackupArchiveService.maxAssetEntryBytes,
    int maxTotalUncompressedBytes =
        BackupArchiveService.maxTotalUncompressedBytes,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp(prefix);
    final db = db_schema.AppDatabase.inMemory();
    final pageStore = PageContentStore(tempDir);
    final assetStore =
        assetStoreBuilder != null ? assetStoreBuilder(tempDir) : AssetStore(tempDir);
    final repository = LibraryRepository(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      nowMs: nowMs,
    );
    final backupService = BackupArchiveService(
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repository,
      nowUtc: nowUtc,
      maxArchiveEntries: maxArchiveEntries,
      maxJsonEntryBytes: maxJsonEntryBytes,
      maxAssetEntryBytes: maxAssetEntryBytes,
      maxTotalUncompressedBytes: maxTotalUncompressedBytes,
    );
    return _TestEnv(
      tempDir: tempDir,
      db: db,
      pageStore: pageStore,
      assetStore: assetStore,
      repository: repository,
      backupService: backupService,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
}

Stroke _sampleStroke(String id, {double xOffset = 0}) {
  return Stroke(
    id: id,
    toolType: ToolType.pen,
    penKind: PenKind.fountain,
    colorArgb: 0xFF0F766E,
    baseWidthPt: 2.2,
    points: [
      StrokePoint(
        x: 12.0 + xOffset,
        y: 24.0,
        pressure: 0.6,
        tilt: 0.1,
        orientation: 0.2,
        timestampMs: 1000,
      ),
      StrokePoint(
        x: 42.0 + xOffset,
        y: 68.0,
        pressure: 0.9,
        tilt: 0.15,
        orientation: 0.25,
        timestampMs: 1016,
      ),
    ],
  );
}

TextElement _thaiText(String id, String text) {
  return TextElement(
    id: id,
    text: text,
    x: 80.0,
    y: 120.0,
    widthPt: 220.0,
    fontSizePt: 18.0,
    colorArgb: 0xFF111827,
    isBold: false,
    isItalic: false,
    textAlign: 'left',
  );
}

Uint8List _encodeEntries(Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((name, bytes) {
    archive.addFile(ArchiveFile.bytes(name, bytes));
  });
  return ZipEncoder().encodeBytes(archive);
}

Uint8List _minimalValidManifest({
  int schemaVersion = 1,
  String scope = 'notebook',
  String exportedAt = '2026-12-23T12:00:00.000Z',
}) {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, dynamic>{
        'schemaVersion': schemaVersion,
        'scope': scope,
        'exportedAt': exportedAt,
      }),
    ),
  );
}

Uint8List _minimalMetadata({
  List<Map<String, dynamic>> folders = const [],
  List<Map<String, dynamic>> notebooks = const [],
  List<Map<String, dynamic>> pages = const [],
}) {
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode(<String, dynamic>{
        'folders': folders,
        'notebooks': notebooks,
        'pages': pages,
      }),
    ),
  );
}

Future<List<String>> _listRelativeFiles(Directory root) async {
  if (!await root.exists()) return const <String>[];
  final files = <String>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is File) {
      files.add(p.relative(entity.path, from: root.path));
    }
  }
  files.sort();
  return files;
}

void main() {
  final fixedExportTime = DateTime.utc(2026, 12, 23, 14, 30, 0);

  group('BackupArchiveService export and round-trip restore', () {
    test(
        'exportNotebook and restoreArchive round-trip title, cover, folder chain, pages, Thai text, strokes, and deduplicated PDF/image assets',
        () async {
      var tick = 1000;
      final source = await _TestEnv.create(
        prefix: 'noteeiei_backup_src_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(source.dispose);

      final rootFolder = await source.repository.createFolder(
        name: 'University',
        colorHex: '#2563EB',
      );
      final childFolder = await source.repository.createFolder(
        name: 'Calculus',
        parentFolderId: rootFolder.id,
        colorHex: '#0D9488',
      );

      final notebook = await source.repository.createNotebook(
        title: 'สมุดเลกเชอร์ 101',
        folderId: childFolder.id,
        coverStyle: 'ocean',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );

      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4 sample data'));
      final imgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      final pdfAssetId = await source.assetStore.storePdfBytes(pdfBytes);
      final imgAssetId = await source.assetStore.storeImageBytes(
        imgBytes,
        extension: 'png',
      );

      final doc = await source.repository.loadNotebookDocument(notebook.id);
      final page1Id = doc.pages.first.pageId;
      final page2 = await source.repository.insertPage(
        notebookId: notebook.id,
        insertIndex: 1,
        template: PaperTemplate.grid,
      );

      // Attach PDF reference to both pages to confirm archive deduplication.
      await (source.db.update(source.db.pages)
            ..where((t) => t.notebookId.equals(notebook.id)))
          .write(
        db_schema.PagesCompanion(
          backgroundType: const Value('pdf'),
          pdfAssetId: Value(pdfAssetId),
          pdfPageIndex: const Value(0),
        ),
      );

      final page1Content = PageContent(
        strokes: [_sampleStroke('s-1')],
        textBoxes: [_thaiText('t-1', 'สวัสดีครับ บทที่ 1')],
        images: [
          ImageElement(
            id: 'img-el-1',
            assetId: imgAssetId,
            x: 20,
            y: 40,
            widthPt: 150,
            heightPt: 100,
            rotationRad: 0.25,
          ),
        ],
      );
      final page2Content = PageContent(
        strokes: [_sampleStroke('s-2', xOffset: 30)],
        textBoxes: [_thaiText('t-2', 'หน้าที่สอง ทดสอบภาษาไทย')],
        images: [
          ImageElement(
            id: 'img-el-2',
            assetId: imgAssetId,
            x: 10,
            y: 10,
            widthPt: 80,
            heightPt: 80,
            rotationRad: 0,
          ),
        ],
      );

      await source.repository.savePageContent(notebook.id, page1Id, page1Content);
      await source.repository.savePageContent(notebook.id, page2.pageId, page2Content);

      final zipBytes = await source.backupService.exportNotebook(notebook.id);
      await source.dispose();

      final target = await _TestEnv.create(
        prefix: 'noteeiei_backup_dst_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(target.dispose);

      // Verify manifest, folder order (root -> leaf), and deduplicated assets.
      final decoded = ZipDecoder().decodeBytes(zipBytes, verify: true);
      final entryNames = decoded.files.map((f) => f.name).toList();
      expect(
        entryNames.where((n) => n == 'assets/pdfs/$pdfAssetId.pdf').length,
        1,
      );
      expect(
        entryNames.where((n) => n == 'assets/images/$imgAssetId.png').length,
        1,
      );
      final manifestJson = jsonDecode(
        utf8.decode(decoded.findFile('manifest.json')!.readBytes()!),
      ) as Map<String, dynamic>;
      expect(manifestJson['schemaVersion'], 1);
      expect(manifestJson['scope'], 'notebook');
      expect(manifestJson['exportedAt'], fixedExportTime.toIso8601String());

      final metadataJson = jsonDecode(
        utf8.decode(decoded.findFile('metadata.json')!.readBytes()!),
      ) as Map<String, dynamic>;
      final exportedFolders = metadataJson['folders'] as List<dynamic>;
      expect(
        exportedFolders.map((f) => (f as Map<String, dynamic>)['id']).toList(),
        [rootFolder.id, childFolder.id],
      );

      // Inspect on clean target DB -> zero conflicts.
      final inspection = await target.backupService.inspectArchive(zipBytes);
      expect(inspection.schemaVersion, 1);
      expect(inspection.scope, BackupScope.notebook);
      expect(inspection.exportedAt, fixedExportTime);
      expect(inspection.folderCount, 2);
      expect(inspection.notebookCount, 1);
      expect(inspection.pageCount, 2);
      expect(inspection.hasConflicts, isFalse);
      expect(inspection.conflictingFolderIds, isEmpty);
      expect(inspection.conflictingNotebookIds, isEmpty);

      // Restore into clean target DB (default cloneWithNewIds creates fresh IDs).
      final result = await target.backupService.restoreArchive(zipBytes);
      expect(result.foldersRestored, 2);
      expect(result.notebooksRestored, 1);
      expect(result.pagesRestored, 2);
      expect(result.restoredNotebookIds, hasLength(1));
      expect(result.strategyUsed, BackupConflictStrategy.cloneWithNewIds);

      final restoredFolders = await target.repository.listFolders();
      expect(restoredFolders, hasLength(2));
      final restoredRoot =
          restoredFolders.firstWhere((f) => f.parentFolderId == null);
      final restoredChild =
          restoredFolders.firstWhere((f) => f.parentFolderId != null);
      expect(restoredRoot.name, 'University');
      expect(restoredRoot.colorHex, '#2563EB');
      expect(restoredChild.name, 'Calculus');
      expect(restoredChild.parentFolderId, restoredRoot.id);

      final restoredNbId = result.restoredNotebookIds.single;
      final restoredDoc =
          await target.repository.loadNotebookDocument(restoredNbId);
      expect(restoredDoc.notebook.title, 'สมุดเลกเชอร์ 101');
      expect(restoredDoc.notebook.coverStyle, 'ocean');
      expect(restoredDoc.notebook.folderId, restoredChild.id);
      expect(restoredDoc.notebook.defaultPaperTemplate, PaperTemplate.ruled);
      expect(restoredDoc.notebook.hasPdfPages, isTrue);
      expect(restoredDoc.pages, hasLength(2));
      expect(restoredDoc.pages[0].content, equals(page1Content));
      expect(restoredDoc.pages[1].content, equals(page2Content));
      expect(restoredDoc.pageMetadata[0].pdfAssetId, pdfAssetId);
      expect(restoredDoc.pageMetadata[1].pdfAssetId, pdfAssetId);

      // Verify binary assets restored identically with same SHA-256 IDs.
      expect(
        await target.assetStore.resolvePdfFile(pdfAssetId).readAsBytes(),
        equals(pdfBytes),
      );
      expect(
        await target.assetStore.resolveImageFile(imgAssetId)!.readAsBytes(),
        equals(imgBytes),
      );
    });

    test('exportNotebook throws StateError when notebook does not exist',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_backup_missing_');
      addTearDown(env.dispose);

      expect(
        () => env.backupService.exportNotebook('does-not-exist'),
        throwsStateError,
      );
    });

    test(
        'exportLibrary and restoreArchive round-trip nested folders and multiple notebooks identically',
        () async {
      var tick = 2000;
      final source = await _TestEnv.create(
        prefix: 'noteeiei_lib_src_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(source.dispose);

      final f1 = await source.repository.createFolder(name: 'Work');
      final f2 = await source.repository.createFolder(
        name: '2026',
        parentFolderId: f1.id,
      );
      final f3 = await source.repository.createFolder(
        name: 'Q4',
        parentFolderId: f2.id,
      );

      final rootNb = await source.repository.createNotebook(
        title: 'Quick Scratch',
        coverStyle: 'slate',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final nestedNb = await source.repository.createNotebook(
        title: 'Roadmap',
        folderId: f3.id,
        coverStyle: 'teal',
        defaultTemplate: PaperTemplate.dotted,
        defaultPageSize: const PageSizePt(612.0, 792.0),
      );

      final rootDoc = await source.repository.loadNotebookDocument(rootNb.id);
      await source.repository.savePageContent(
        rootNb.id,
        rootDoc.pages.single.pageId,
        PageContent(strokes: [_sampleStroke('r-1')]),
      );

      final nestedDoc =
          await source.repository.loadNotebookDocument(nestedNb.id);
      await source.repository.savePageContent(
        nestedNb.id,
        nestedDoc.pages.single.pageId,
        PageContent(textBoxes: [_thaiText('n-1', 'แผนงานไตรมาส 4')]),
      );

      final zipBytes = await source.backupService.exportLibrary();
      await source.dispose();

      final target = await _TestEnv.create(
        prefix: 'noteeiei_lib_dst_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(target.dispose);

      final inspection = await target.backupService.inspectArchive(zipBytes);
      expect(inspection.scope, BackupScope.library);
      expect(inspection.folderCount, 3);
      expect(inspection.notebookCount, 2);
      expect(inspection.pageCount, 2);
      expect(inspection.hasConflicts, isFalse);

      final result = await target.backupService.restoreArchive(zipBytes);
      expect(result.foldersRestored, 3);
      expect(result.notebooksRestored, 2);
      expect(result.pagesRestored, 2);

      final folders = await target.repository.listFolders();
      final restoredWork = folders.firstWhere((f) => f.name == 'Work');
      final restored2026 = folders.firstWhere((f) => f.name == '2026');
      final restoredQ4 = folders.firstWhere((f) => f.name == 'Q4');
      expect(restoredWork.parentFolderId, isNull);
      expect(restored2026.parentFolderId, restoredWork.id);
      expect(restoredQ4.parentFolderId, restored2026.id);

      final notebooks = await target.repository.listNotebooks();
      expect(notebooks, hasLength(2));
      final restoredRoot =
          notebooks.firstWhere((n) => n.title == 'Quick Scratch');
      final restoredNested = notebooks.firstWhere((n) => n.title == 'Roadmap');
      expect(restoredRoot.folderId, isNull);
      expect(restoredNested.folderId, restoredQ4.id);

      final restoredNestedDoc =
          await target.repository.loadNotebookDocument(restoredNested.id);
      expect(
        restoredNestedDoc.pages.single.content.textBoxes.single.text,
        'แผนงานไตรมาส 4',
      );
      final fkIssues =
          await target.db.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkIssues, isEmpty);
    });
  });

  group('BackupArchiveService security and validation', () {
    final maliciousPaths = <String, String>{
      'parent traversal': '../evil.txt',
      'leading slash': '/abs.txt',
      'leading backslash': r'\abs.txt',
      'windows drive path': r'C:\bad.txt',
      'nested pages traversal': 'pages/../../evil.json',
      'null byte in pdf path': 'assets/pdfs/foo\x00.pdf',
      'dot segment': 'pages/./nb-1/p-1.json',
      'disallowed image extension':
          'assets/images/01234567-89ab-cdef-0123-456789abcdef.exe',
      'unexpected top-level file': 'extra.txt',
    };

    for (final entry in maliciousPaths.entries) {
      test('rejects ${entry.key} ("${entry.value}") and writes zero files',
          () async {
        final env = await _TestEnv.create(prefix: 'noteeiei_zipslip_');
        addTearDown(env.dispose);

        final badZip = _encodeEntries(<String, List<int>>{
          'manifest.json': _minimalValidManifest(),
          'metadata.json': _minimalMetadata(),
          entry.value: utf8.encode('pwned'),
        });

        await expectLater(
          () => env.backupService.inspectArchive(badZip),
          throwsA(isA<InvalidBackupArchiveException>()),
        );
        await expectLater(
          () => env.backupService.restoreArchive(badZip),
          throwsA(isA<InvalidBackupArchiveException>()),
        );

        expect(await _listRelativeFiles(env.tempDir), isEmpty);
        expect(await env.repository.listNotebooks(), isEmpty);
      });
    }

    test('rejects symbolic link entry in archive and writes zero files',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_symlink_');
      addTearDown(env.dispose);

      final archive = Archive()
        ..addFile(ArchiveFile.bytes('manifest.json', _minimalValidManifest()))
        ..addFile(ArchiveFile.bytes('metadata.json', _minimalMetadata()))
        ..addFile(ArchiveFile.symlink('assets/pdfs/link.pdf', '/etc/passwd'));
      final badZip = ZipEncoder().encodeBytes(archive);

      await expectLater(
        () => env.backupService.inspectArchive(badZip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      await expectLater(
        () => env.backupService.restoreArchive(badZip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test('rejects invalid zip bytes, empty bytes, missing manifest, and schemaVersion 99',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_invalid_');
      addTearDown(env.dispose);

      final garbageBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      final emptyBytes = Uint8List(0);
      final missingManifest = _encodeEntries(<String, List<int>>{
        'metadata.json': _minimalMetadata(),
      });
      final missingMetadata = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
      });
      final unsupportedSchema = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(schemaVersion: 99),
        'metadata.json': _minimalMetadata(),
      });
      final invalidScope = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(scope: 'workspace'),
        'metadata.json': _minimalMetadata(),
      });

      for (final bytes in [
        garbageBytes,
        emptyBytes,
        missingManifest,
        missingMetadata,
        unsupportedSchema,
        invalidScope,
      ]) {
        await expectLater(
          () => env.backupService.inspectArchive(bytes),
          throwsA(isA<InvalidBackupArchiveException>()),
        );
        await expectLater(
          () => env.backupService.restoreArchive(bytes),
          throwsA(isA<InvalidBackupArchiveException>()),
        );
      }
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test(
        'rejects missing page JSON, corrupt page JSON, page schemaVersion 99, and missing referenced asset without writing any file',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_badpage_');
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final missingPdfId = sha256.convert(utf8.encode('missing')).toString();

      Map<String, dynamic> notebookEntry() => <String, dynamic>{
            'id': nbId,
            'folderId': null,
            'title': 'Test',
            'coverStyle': 'teal',
            'defaultPaperTemplate': 'blank',
            'defaultPageWidthPt': 595.0,
            'defaultPageHeightPt': 842.0,
            'createdAt': 1000,
            'updatedAt': 1000,
            'deletedAt': null,
            'syncVersion': 0,
          };

      Map<String, dynamic> pageEntry({String? pdfAssetId}) => <String, dynamic>{
            'id': pageId,
            'notebookId': nbId,
            'sortOrder': 0,
            'pageWidthPt': 595.0,
            'pageHeightPt': 842.0,
            'backgroundType': pdfAssetId == null ? 'template' : 'pdf',
            'templateType': 'blank',
            'pdfAssetId': pdfAssetId,
            'pdfPageIndex': pdfAssetId == null ? null : 0,
            'createdAt': 1000,
            'updatedAt': 1000,
            'deletedAt': null,
            'syncVersion': 0,
          };

      final missingPageZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookEntry()],
          pages: [pageEntry()],
        ),
      });
      final corruptPageZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookEntry()],
          pages: [pageEntry()],
        ),
        'pages/$nbId/$pageId.json': utf8.encode('{not valid json'),
      });
      final badPageSchemaZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookEntry()],
          pages: [pageEntry()],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(PageContent(schemaVersion: 99).toJson()),
        ),
      });
      final missingAssetZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookEntry()],
          pages: [pageEntry(pdfAssetId: missingPdfId)],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(PageContent.empty().toJson()),
        ),
      });

      for (final zip in [
        missingPageZip,
        corruptPageZip,
        badPageSchemaZip,
        missingAssetZip,
      ]) {
        await expectLater(
          () => env.backupService.restoreArchive(zip),
          throwsA(isA<InvalidBackupArchiveException>()),
        );
      }
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
      expect(await env.repository.listNotebooks(), isEmpty);
    });

    test('remaps UUID-keyed archive image asset to SHA-256 content address',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_uuid_asset_');
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final legacyUuidAssetId = const Uuid().v4();
      final imgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 9, 8, 7]);
      final expectedHash = sha256.convert(imgBytes).toString();

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [
            <String, dynamic>{
              'id': nbId,
              'folderId': null,
              'title': 'Legacy Asset Note',
              'coverStyle': 'teal',
              'defaultPaperTemplate': 'blank',
              'defaultPageWidthPt': 595.0,
              'defaultPageHeightPt': 842.0,
              'createdAt': 1000,
              'updatedAt': 1000,
              'deletedAt': null,
              'syncVersion': 0,
            },
          ],
          pages: [
            <String, dynamic>{
              'id': pageId,
              'notebookId': nbId,
              'sortOrder': 0,
              'pageWidthPt': 595.0,
              'pageHeightPt': 842.0,
              'backgroundType': 'template',
              'templateType': 'blank',
              'pdfAssetId': null,
              'pdfPageIndex': null,
              'createdAt': 1000,
              'updatedAt': 1000,
              'deletedAt': null,
              'syncVersion': 0,
            },
          ],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(
            PageContent(
              images: [
                ImageElement(
                  id: 'img-1',
                  assetId: legacyUuidAssetId,
                  x: 0,
                  y: 0,
                  widthPt: 100,
                  heightPt: 100,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
        'assets/images/$legacyUuidAssetId.png': imgBytes,
      });

      final result = await env.backupService.restoreArchive(zip);
      final doc = await env.repository
          .loadNotebookDocument(result.restoredNotebookIds.single);
      expect(doc.pages.single.content.images.single.assetId, expectedHash);
      expect(
        await env.assetStore.resolveImageFile(expectedHash)!.readAsBytes(),
        equals(imgBytes),
      );
    });
  });

  group('BackupArchiveService conflict handling', () {
    test(
        'inspectArchive detects conflicts and default cloneWithNewIds remaps all folder/parent/notebook/page UUIDs without mutating existing data',
        () async {
      var tick = 3000;
      final env = await _TestEnv.create(
        prefix: 'noteeiei_clone_conflict_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(env.dispose);

      final rootFolder = await env.repository.createFolder(name: 'Root');
      final childFolder = await env.repository.createFolder(
        name: 'Child',
        parentFolderId: rootFolder.id,
      );
      final notebook = await env.repository.createNotebook(
        title: 'Original Exported Title',
        folderId: childFolder.id,
        coverStyle: 'emerald',
        defaultTemplate: PaperTemplate.ruled,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final imgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 5, 6, 7]);
      final imgAssetId = await env.assetStore.storeImageBytes(
        imgBytes,
        extension: 'png',
      );
      final origDoc = await env.repository.loadNotebookDocument(notebook.id);
      final origPageId = origDoc.pages.single.pageId;
      final exportedContent = PageContent(
        strokes: [_sampleStroke('exported-stroke')],
        images: [
          ImageElement(
            id: 'img-shared',
            assetId: imgAssetId,
            x: 10,
            y: 20,
            widthPt: 60,
            heightPt: 60,
            rotationRad: 0,
          ),
        ],
      );
      await env.repository
          .savePageContent(notebook.id, origPageId, exportedContent);

      final backupZip = await env.backupService.exportNotebook(notebook.id);

      // Modify original notebook title and stroke locally after export.
      final modifiedContent = PageContent(
        strokes: [_sampleStroke('local-modified-stroke', xOffset: 99)],
        images: exportedContent.images,
      );
      await env.repository.renameNotebook(notebook.id, 'Locally Modified Title');
      await env.repository
          .savePageContent(notebook.id, origPageId, modifiedContent);

      final inspection = await env.backupService.inspectArchive(backupZip);
      expect(inspection.hasConflicts, isTrue);
      expect(inspection.conflictingNotebookIds, equals([notebook.id]));
      expect(
        inspection.conflictingFolderIds,
        containsAll([rootFolder.id, childFolder.id]),
      );

      // Default strategy must be cloneWithNewIds.
      final result = await env.backupService.restoreArchive(backupZip);
      expect(result.strategyUsed, BackupConflictStrategy.cloneWithNewIds);
      expect(result.foldersRestored, 2);
      expect(result.notebooksRestored, 1);
      expect(result.pagesRestored, 1);

      final clonedNbId = result.restoredNotebookIds.single;
      expect(clonedNbId, isNot(notebook.id));

      // Original notebook and page remain untouched.
      final liveOrigDoc =
          await env.repository.loadNotebookDocument(notebook.id);
      expect(liveOrigDoc.notebook.title, 'Locally Modified Title');
      expect(liveOrigDoc.notebook.folderId, childFolder.id);
      expect(liveOrigDoc.pages.single.pageId, origPageId);
      expect(liveOrigDoc.pages.single.content, equals(modifiedContent));

      // Cloned notebook, folder chain, and page have distinct UUIDs and remapped FKs.
      final clonedDoc = await env.repository.loadNotebookDocument(clonedNbId);
      expect(clonedDoc.notebook.title, 'Original Exported Title');
      expect(clonedDoc.notebook.folderId, isNotNull);
      expect(clonedDoc.notebook.folderId, isNot(childFolder.id));
      expect(clonedDoc.pages.single.pageId, isNot(origPageId));
      expect(clonedDoc.pages.single.content, equals(exportedContent));
      // Content-addressed SHA-256 assetId preserved & deduplicated.
      expect(
        clonedDoc.pages.single.content.images.single.assetId,
        imgAssetId,
      );

      final allFolders = await env.repository.listFolders();
      expect(allFolders, hasLength(4));
      final clonedChild =
          allFolders.firstWhere((f) => f.id == clonedDoc.notebook.folderId);
      expect(clonedChild.parentFolderId, isNotNull);
      expect(clonedChild.parentFolderId, isNot(rootFolder.id));
      expect(clonedChild.parentFolderId, isNot(childFolder.id));
      final clonedRoot =
          allFolders.firstWhere((f) => f.id == clonedChild.parentFolderId);
      expect(clonedRoot.parentFolderId, isNull);
      expect(clonedRoot.id, isNot(rootFolder.id));

      // Page JSON lives under remapped path on disk.
      expect(
        await env.pageStore
            .pageFile(clonedNbId, clonedDoc.pages.single.pageId)
            .exists(),
        isTrue,
      );
      expect(
        await env.pageStore.pageFile(notebook.id, origPageId).exists(),
        isTrue,
      );

      // Zero foreign key violations.
      final fkIssues =
          await env.db.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkIssues, isEmpty);
    });

    test(
        'explicit overwrite restores backed-up state over existing UUID, deletes stale pages on DB and disk, and runs asset GC',
        () async {
      var tick = 4000;
      final env = await _TestEnv.create(
        prefix: 'noteeiei_overwrite_',
        nowUtc: () => fixedExportTime,
        nowMs: () => tick++,
      );
      addTearDown(env.dispose);

      final notebook = await env.repository.createNotebook(
        title: 'Backed Up Title',
        coverStyle: 'indigo',
        defaultTemplate: PaperTemplate.grid,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final keptImgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 1, 1]);
      final orphanImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 2, 2]);
      final keptPdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4 kept'));

      final keptImgId = await env.assetStore.storeImageBytes(
        keptImgBytes,
        extension: 'png',
      );
      final keptPdfId = await env.assetStore.storePdfBytes(keptPdfBytes);

      final initialDoc = await env.repository.loadNotebookDocument(notebook.id);
      final page1Id = initialDoc.pages.single.pageId;
      await (env.db.update(env.db.pages)..where((t) => t.id.equals(page1Id)))
          .write(
        db_schema.PagesCompanion(
          backgroundType: const Value('pdf'),
          pdfAssetId: Value(keptPdfId),
          pdfPageIndex: const Value(0),
        ),
      );
      final backupContent = PageContent(
        strokes: [_sampleStroke('backup-stroke')],
        images: [
          ImageElement(
            id: 'img-kept',
            assetId: keptImgId,
            x: 5,
            y: 5,
            widthPt: 40,
            heightPt: 40,
            rotationRad: 0,
          ),
        ],
      );
      await env.repository.savePageContent(notebook.id, page1Id, backupContent);

      final backupZip = await env.backupService.exportNotebook(notebook.id);

      // Mutate locally: rename notebook, modify page 1, add page 2 with orphan asset.
      await env.repository.renameNotebook(notebook.id, 'Diverged Local Title');
      await env.repository.savePageContent(
        notebook.id,
        page1Id,
        PageContent(strokes: [_sampleStroke('diverged-stroke')]),
      );
      final orphanImgId = await env.assetStore.storeImageBytes(
        orphanImgBytes,
        extension: 'png',
      );
      final extraPage = await env.repository.insertPage(
        notebookId: notebook.id,
        insertIndex: 1,
        template: PaperTemplate.blank,
      );
      await env.repository.savePageContent(
        notebook.id,
        extraPage.pageId,
        PageContent(
          images: [
            ImageElement(
              id: 'img-orphan',
              assetId: orphanImgId,
              x: 0,
              y: 0,
              widthPt: 50,
              heightPt: 50,
              rotationRad: 0,
            ),
          ],
        ),
      );
      expect(env.assetStore.resolveImageFile(orphanImgId), isNotNull);
      expect(await env.pageStore.pageFile(notebook.id, extraPage.pageId).exists(),
          isTrue);

      final result = await env.backupService.restoreArchive(
        backupZip,
        conflictStrategy: BackupConflictStrategy.overwrite,
      );
      expect(result.strategyUsed, BackupConflictStrategy.overwrite);
      expect(result.notebooksRestored, 1);
      expect(result.pagesRestored, 1);
      expect(result.restoredNotebookIds, equals([notebook.id]));

      final restoredDoc =
          await env.repository.loadNotebookDocument(notebook.id);
      expect(restoredDoc.notebook.title, 'Backed Up Title');
      expect(restoredDoc.pages, hasLength(1));
      expect(restoredDoc.pages.single.pageId, page1Id);
      expect(restoredDoc.pages.single.content, equals(backupContent));
      expect(restoredDoc.pageMetadata.single.pdfAssetId, keptPdfId);

      // Stale page JSON file deleted from disk and orphaned asset GC'd.
      expect(
        await env.pageStore.pageFile(notebook.id, extraPage.pageId).exists(),
        isFalse,
      );
      expect(env.assetStore.resolveImageFile(orphanImgId), isNull);
      expect(env.assetStore.resolveImageFile(keptImgId), isNotNull);
      expect(await env.assetStore.resolvePdfFile(keptPdfId).exists(), isTrue);

      final fkIssues =
          await env.db.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkIssues, isEmpty);
    });

    test(
        'explicit overwrite rejects cross-graph folder cycle without writing files or mutating DB',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_overwrite_cycle_');
      addTearDown(env.dispose);

      // Local hierarchy: folderB (root) -> folderA (child of folderB).
      final folderB = await env.repository.createFolder(name: 'B');
      final folderA = await env.repository.createFolder(
        name: 'A',
        parentFolderId: folderB.id,
      );
      final imgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 3, 3]);
      final imgAssetId = sha256.convert(imgBytes).toString();
      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();

      // Crafted library-scoped subset sets folderB.parentFolderId = folderA.id
      // without including folderA, which would form B -> A -> B if applied.
      final cyclicOverwriteZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(scope: 'library'),
        'metadata.json': _minimalMetadata(
          folders: [
            <String, dynamic>{
              'id': folderB.id,
              'name': 'B',
              'parentFolderId': folderA.id,
              'colorHex': '#0D9488',
              'createdAt': 1000,
              'updatedAt': 2000,
              'deletedAt': null,
              'syncVersion': 1,
            },
          ],
          notebooks: [
            <String, dynamic>{
              'id': nbId,
              'folderId': folderB.id,
              'title': 'Should Not Persist',
              'coverStyle': 'teal',
              'defaultPaperTemplate': 'blank',
              'defaultPageWidthPt': 595.0,
              'defaultPageHeightPt': 842.0,
              'createdAt': 1000,
              'updatedAt': 2000,
              'deletedAt': null,
              'syncVersion': 0,
            },
          ],
          pages: [
            <String, dynamic>{
              'id': pageId,
              'notebookId': nbId,
              'sortOrder': 0,
              'pageWidthPt': 595.0,
              'pageHeightPt': 842.0,
              'backgroundType': 'template',
              'templateType': 'blank',
              'pdfAssetId': null,
              'pdfPageIndex': null,
              'createdAt': 1000,
              'updatedAt': 2000,
              'deletedAt': null,
              'syncVersion': 0,
            },
          ],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(
            PageContent(
              images: [
                ImageElement(
                  id: 'img-cycle',
                  assetId: imgAssetId,
                  x: 0,
                  y: 0,
                  widthPt: 20,
                  heightPt: 20,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
        'assets/images/$imgAssetId.png': imgBytes,
      });

      await expectLater(
        () => env.backupService.restoreArchive(
          cyclicOverwriteZip,
          conflictStrategy: BackupConflictStrategy.overwrite,
        ),
        throwsA(isA<InvalidBackupArchiveException>()),
      );

      // Nothing was written to disk or changed in DB.
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
      expect(await env.repository.listNotebooks(), isEmpty);
      final liveFolders = await env.repository.listFolders();
      final liveB = liveFolders.firstWhere((f) => f.id == folderB.id);
      final liveA = liveFolders.firstWhere((f) => f.id == folderA.id);
      expect(liveB.parentFolderId, isNull);
      expect(liveA.parentFolderId, folderB.id);
    });
  });

  group('BackupArchiveService completeness, atomicity, and size limits', () {
    Map<String, dynamic> notebookMeta(String id, {String title = 'Test'}) =>
        <String, dynamic>{
          'id': id,
          'folderId': null,
          'title': title,
          'coverStyle': 'teal',
          'defaultPaperTemplate': 'blank',
          'defaultPageWidthPt': 595.0,
          'defaultPageHeightPt': 842.0,
          'createdAt': 1000,
          'updatedAt': 1000,
          'deletedAt': null,
          'syncVersion': 0,
        };

    Map<String, dynamic> pageMeta(
      String pageId,
      String notebookId, {
      String? pdfAssetId,
    }) =>
        <String, dynamic>{
          'id': pageId,
          'notebookId': notebookId,
          'sortOrder': 0,
          'pageWidthPt': 595.0,
          'pageHeightPt': 842.0,
          'backgroundType': pdfAssetId == null ? 'template' : 'pdf',
          'templateType': 'blank',
          'pdfAssetId': pdfAssetId,
          'pdfPageIndex': pdfAssetId == null ? null : 0,
          'createdAt': 1000,
          'updatedAt': 1000,
          'deletedAt': null,
          'syncVersion': 0,
        };

    test(
        'rejects archive missing referenced PDF or image asset even when present in local AssetStore',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_no_local_fallback_');
      addTearDown(env.dispose);

      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4 local only'));
      final imgBytes = Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 7, 7]);
      final localPdfId = await env.assetStore.storePdfBytes(pdfBytes);
      final localImgId = await env.assetStore.storeImageBytes(
        imgBytes,
        extension: 'png',
      );

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();

      final missingPdfZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId)],
          pages: [pageMeta(pageId, nbId, pdfAssetId: localPdfId)],
        ),
        'pages/$nbId/$pageId.json':
            utf8.encode(jsonEncode(PageContent.empty().toJson())),
      });

      final missingImgZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId)],
          pages: [pageMeta(pageId, nbId)],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(
            PageContent(
              images: [
                ImageElement(
                  id: 'img-local-only',
                  assetId: localImgId,
                  x: 0,
                  y: 0,
                  widthPt: 40,
                  heightPt: 40,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
      });

      await expectLater(
        () => env.backupService.restoreArchive(missingPdfZip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      await expectLater(
        () => env.backupService.restoreArchive(missingImgZip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await env.repository.listNotebooks(), isEmpty);
      expect(await env.pageStore.pageFile(nbId, pageId).exists(), isFalse);
    });

    test(
        'cloneWithNewIds deletes newly written assets and page files when DB transaction fails',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_clone_rollback_');
      addTearDown(env.dispose);

      final existingBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 10, 10]);
      final existingImgId = await env.assetStore.storeImageBytes(
        existingBytes,
        extension: 'png',
      );

      final newPdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4 new asset'));
      final newImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 20, 20]);
      final newPdfId = sha256.convert(newPdfBytes).toString();
      final newImgId = sha256.convert(newImgBytes).toString();
      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId, title: 'Rollback Clone')],
          pages: [pageMeta(pageId, nbId, pdfAssetId: newPdfId)],
        ),
        'pages/$nbId/$pageId.json': utf8.encode(
          jsonEncode(
            PageContent(
              images: [
                ImageElement(
                  id: 'img-new',
                  assetId: newImgId,
                  x: 0,
                  y: 0,
                  widthPt: 20,
                  heightPt: 20,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
        'assets/pdfs/$newPdfId.pdf': newPdfBytes,
        'assets/images/$newImgId.png': newImgBytes,
      });

      await env.db.customStatement(
        "CREATE TRIGGER fail_page_insert BEFORE INSERT ON pages "
        "BEGIN SELECT RAISE(ABORT, 'simulated db failure'); END;",
      );

      await expectLater(
        () => env.backupService.restoreArchive(zip),
        throwsA(
          predicate((e) => e.toString().contains('simulated db failure')),
        ),
      );

      expect(await env.assetStore.resolvePdfFile(newPdfId).exists(), isFalse);
      expect(env.assetStore.resolveImageFile(newImgId), isNull);
      expect(env.assetStore.resolveImageFile(existingImgId), isNotNull);
      expect(await env.repository.listNotebooks(), isEmpty);
      expect(
        await _listRelativeFiles(env.tempDir),
        equals([p.join('assets', 'images', '$existingImgId.png')]),
      );
    });

    test(
        'overwrite deletes newly written assets and restores page snapshots when DB transaction fails',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_overwrite_rollback_');
      addTearDown(env.dispose);

      final notebook = await env.repository.createNotebook(
        title: 'Local Before Failed Overwrite',
        coverStyle: 'teal',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final origImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 30, 30]);
      final origImgId = await env.assetStore.storeImageBytes(
        origImgBytes,
        extension: 'png',
      );
      final origDoc = await env.repository.loadNotebookDocument(notebook.id);
      final page1Id = origDoc.pages.single.pageId;
      final origContent = PageContent(
        strokes: [_sampleStroke('keep-me')],
        images: [
          ImageElement(
            id: 'img-keep',
            assetId: origImgId,
            x: 1,
            y: 2,
            widthPt: 30,
            heightPt: 40,
            rotationRad: 0,
          ),
        ],
      );
      await env.repository.savePageContent(notebook.id, page1Id, origContent);
      final origPageBytes =
          await env.pageStore.pageFile(notebook.id, page1Id).readAsBytes();

      final newPdfBytes =
          Uint8List.fromList(utf8.encode('%PDF-1.4 failed overwrite'));
      final newImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 40, 40]);
      final newPdfId = sha256.convert(newPdfBytes).toString();
      final newImgId = sha256.convert(newImgBytes).toString();

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(notebook.id, title: 'Overwrite Attempt')],
          pages: [pageMeta(page1Id, notebook.id, pdfAssetId: newPdfId)],
        ),
        'pages/${notebook.id}/$page1Id.json': utf8.encode(
          jsonEncode(
            PageContent(
              strokes: [_sampleStroke('should-revert')],
              images: [
                ImageElement(
                  id: 'img-fail',
                  assetId: newImgId,
                  x: 0,
                  y: 0,
                  widthPt: 10,
                  heightPt: 10,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
        'assets/pdfs/$newPdfId.pdf': newPdfBytes,
        'assets/images/$newImgId.png': newImgBytes,
      });

      await env.db.customStatement(
        "CREATE TRIGGER fail_page_insert BEFORE INSERT ON pages "
        "BEGIN SELECT RAISE(ABORT, 'simulated overwrite failure'); END;",
      );

      await expectLater(
        () => env.backupService.restoreArchive(
          zip,
          conflictStrategy: BackupConflictStrategy.overwrite,
        ),
        throwsA(
          predicate(
            (e) => e.toString().contains('simulated overwrite failure'),
          ),
        ),
      );

      expect(await env.assetStore.resolvePdfFile(newPdfId).exists(), isFalse);
      expect(env.assetStore.resolveImageFile(newImgId), isNull);
      expect(env.assetStore.resolveImageFile(origImgId), isNotNull);
      expect(
        await env.pageStore.pageFile(notebook.id, page1Id).readAsBytes(),
        equals(origPageBytes),
      );
      final liveDoc = await env.repository.loadNotebookDocument(notebook.id);
      expect(liveDoc.notebook.title, 'Local Before Failed Overwrite');
      expect(liveDoc.pages.single.content, equals(origContent));
    });

    test(
        'restoreArchive serializes against concurrent deleteNotebook and asset GC',
        () async {
      final eventOrder = <String>[];
      var deleteCompleted = false;
      bool? deleteCompletedDuringRestore;
      Future<void>? deleteFuture;
      late _TestEnv env;
      late String nb1Id;
      String? incomingImgId;

      env = await _TestEnv.create(
        prefix: 'noteeiei_restore_gc_race_',
        assetStoreBuilder: (dir) => _HookedAssetStore(
          dir,
          onAfterImageStored: (assetId) async {
            if (assetId != incomingImgId) return;
            deleteFuture = env.repository.deleteNotebook(nb1Id).then((_) {
              deleteCompleted = true;
              eventOrder.add('delete-done');
            });
            await Future<void>.delayed(const Duration(milliseconds: 50));
            deleteCompletedDuringRestore = deleteCompleted;
            eventOrder.add('restore-store-resume');
          },
        ),
      );
      addTearDown(env.dispose);

      // Local notebook referencing asset1 (to be deleted concurrently).
      final nb1 = await env.repository.createNotebook(
        title: 'To Delete',
        coverStyle: 'slate',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      nb1Id = nb1.id;
      final nb1Doc = await env.repository.loadNotebookDocument(nb1.id);
      final asset1Bytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 51, 51]);
      final asset1Id = await env.assetStore.storeImageBytes(
        asset1Bytes,
        extension: 'png',
      );
      await env.repository.savePageContent(
        nb1.id,
        nb1Doc.pages.single.pageId,
        PageContent(
          images: [
            ImageElement(
              id: 'img-old',
              assetId: asset1Id,
              x: 0,
              y: 0,
              widthPt: 20,
              heightPt: 20,
              rotationRad: 0,
            ),
          ],
        ),
      );

      // Incoming archive referencing brand-new asset2.
      final incomingImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 52, 52]);
      incomingImgId = sha256.convert(incomingImgBytes).toString();
      final nb2Id = const Uuid().v4();
      final page2Id = const Uuid().v4();
      final incomingZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nb2Id, title: 'Restored Note')],
          pages: [pageMeta(page2Id, nb2Id)],
        ),
        'pages/$nb2Id/$page2Id.json': utf8.encode(
          jsonEncode(
            PageContent(
              images: [
                ImageElement(
                  id: 'img-incoming',
                  assetId: incomingImgId,
                  x: 0,
                  y: 0,
                  widthPt: 20,
                  heightPt: 20,
                  rotationRad: 0,
                ),
              ],
            ).toJson(),
          ),
        ),
        'assets/images/$incomingImgId.png': incomingImgBytes,
      });

      final result = await env.backupService.restoreArchive(incomingZip);
      eventOrder.add('restore-done');
      await deleteFuture;

      expect(deleteCompletedDuringRestore, isFalse);
      expect(
        eventOrder,
        equals(['restore-store-resume', 'restore-done', 'delete-done']),
      );
      expect(env.assetStore.resolveImageFile(incomingImgId), isNotNull);
      expect(env.assetStore.resolveImageFile(asset1Id), isNull);
      final notebooks = await env.repository.listNotebooks();
      expect(
        notebooks.map((n) => n.id).toList(),
        equals([result.restoredNotebookIds.single]),
      );
    });

    test('exposes expected default archive limit constants', () {
      expect(BackupArchiveService.maxArchiveEntries, 10000);
      expect(BackupArchiveService.maxJsonEntryBytes, 32 * 1024 * 1024);
      expect(BackupArchiveService.maxAssetEntryBytes, 256 * 1024 * 1024);
      expect(
        BackupArchiveService.maxTotalUncompressedBytes,
        512 * 1024 * 1024,
      );
    });

    test('rejects archive exceeding maxArchiveEntries without writing files',
        () async {
      final env = await _TestEnv.create(
        prefix: 'noteeiei_limit_entries_',
        maxArchiveEntries: 2,
      );
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId)],
          pages: [pageMeta(pageId, nbId)],
        ),
        'pages/$nbId/$pageId.json':
            utf8.encode(jsonEncode(PageContent.empty().toJson())),
      });

      await expectLater(
        () => env.backupService.inspectArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      await expectLater(
        () => env.backupService.restoreArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test('rejects JSON entry exceeding maxJsonEntryBytes without writing files',
        () async {
      final env = await _TestEnv.create(
        prefix: 'noteeiei_limit_json_',
        maxJsonEntryBytes: 256,
      );
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final bigPageJson = utf8.encode(
        jsonEncode(
          PageContent(
            textBoxes: [_thaiText('t-big', 'A' * 600)],
          ).toJson(),
        ),
      );
      expect(bigPageJson.length, greaterThan(256));

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId)],
          pages: [pageMeta(pageId, nbId)],
        ),
        'pages/$nbId/$pageId.json': bigPageJson,
      });

      await expectLater(
        () => env.backupService.restoreArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test(
        'rejects asset entry exceeding maxAssetEntryBytes without writing files',
        () async {
      final env = await _TestEnv.create(
        prefix: 'noteeiei_limit_asset_',
        maxAssetEntryBytes: 64,
      );
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final bigPdf = Uint8List.fromList(List<int>.filled(128, 0x41));
      final bigPdfId = sha256.convert(bigPdf).toString();

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(nbId)],
          pages: [pageMeta(pageId, nbId, pdfAssetId: bigPdfId)],
        ),
        'pages/$nbId/$pageId.json':
            utf8.encode(jsonEncode(PageContent.empty().toJson())),
        'assets/pdfs/$bigPdfId.pdf': bigPdf,
      });

      await expectLater(
        () => env.backupService.restoreArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test(
        'rejects archive exceeding maxTotalUncompressedBytes even when individual entries are under per-entry caps',
        () async {
      final env = await _TestEnv.create(
        prefix: 'noteeiei_limit_total_',
        maxJsonEntryBytes: 1024,
        maxAssetEntryBytes: 1024,
        maxTotalUncompressedBytes: 650,
      );
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final metadata = _minimalMetadata(
        notebooks: [notebookMeta(nbId)],
        pages: [pageMeta(pageId, nbId)],
      );
      final pageJson = utf8.encode(jsonEncode(PageContent.empty().toJson()));
      final manifest = _minimalValidManifest();
      expect(manifest.length, lessThan(650));
      expect(metadata.length, lessThan(650));
      expect(pageJson.length, lessThan(650));
      expect(manifest.length + metadata.length + pageJson.length, greaterThan(650));

      final zip = _encodeEntries(<String, List<int>>{
        'manifest.json': manifest,
        'metadata.json': metadata,
        'pages/$nbId/$pageId.json': pageJson,
      });

      await expectLater(
        () => env.backupService.inspectArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      await expectLater(
        () => env.backupService.restoreArchive(zip),
        throwsA(isA<InvalidBackupArchiveException>()),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test(
        'rejects entry with spoofed zero central-directory uncompressedSize when actual decoded bytes exceed maxJsonEntryBytes',
        () async {
      final env = await _TestEnv.create(
        prefix: 'noteeiei_limit_spoofed_',
        maxJsonEntryBytes: 256,
        maxTotalUncompressedBytes: 2048,
      );
      addTearDown(env.dispose);

      final nbId = const Uuid().v4();
      final pageId = const Uuid().v4();
      final bigPageJson = utf8.encode(
        jsonEncode(
          PageContent(
            textBoxes: [_thaiText('t-spoof', 'B' * 600)],
          ).toJson(),
        ),
      );
      final rawZip = Uint8List.fromList(
        _encodeEntries(<String, List<int>>{
          'manifest.json': _minimalValidManifest(),
          'metadata.json': _minimalMetadata(
            notebooks: [notebookMeta(nbId)],
            pages: [pageMeta(pageId, nbId)],
          ),
          'pages/$nbId/$pageId.json': bigPageJson,
        }),
      );

      // Rewrite the last entry (pages/<nb>/<p>.json) to use a data descriptor
      // (flag bit 3) with central-directory uncompressedSize = 0 so pre-scan
      // sees 0 and ZipFile learns the real size (>256 B) from the descriptor,
      // forcing _BoundedOutputMemoryStream to enforce maxJsonEntryBytes.
      final entryNameBytes = utf8.encode('pages/$nbId/$pageId.json');
      final origData = ByteData.sublistView(rawZip);
      var eocdOffset = -1;
      for (var i = rawZip.length - 22; i >= 0; i--) {
        if (origData.getUint32(i, Endian.little) == 0x06054b50) {
          eocdOffset = i;
          break;
        }
      }
      expect(eocdOffset, greaterThanOrEqualTo(0));
      final cdOffset = origData.getUint32(eocdOffset + 16, Endian.little);
      final cdSize = origData.getUint32(eocdOffset + 12, Endian.little);

      var targetCdOffset = -1;
      var cursor = cdOffset;
      while (cursor < cdOffset + cdSize) {
        expect(origData.getUint32(cursor, Endian.little), 0x02014b50);
        final fnLen = origData.getUint16(cursor + 28, Endian.little);
        final exLen = origData.getUint16(cursor + 30, Endian.little);
        final cmLen = origData.getUint16(cursor + 32, Endian.little);
        if (fnLen == entryNameBytes.length) {
          var matches = true;
          for (var j = 0; j < fnLen; j++) {
            if (rawZip[cursor + 46 + j] != entryNameBytes[j]) {
              matches = false;
              break;
            }
          }
          if (matches) {
            targetCdOffset = cursor;
            break;
          }
        }
        cursor += 46 + fnLen + exLen + cmLen;
      }
      expect(targetCdOffset, greaterThanOrEqualTo(0));

      final localOffset = origData.getUint32(targetCdOffset + 42, Endian.little);
      final crc32 = origData.getUint32(targetCdOffset + 16, Endian.little);
      final compSize = origData.getUint32(targetCdOffset + 20, Endian.little);
      final uncompSize = origData.getUint32(targetCdOffset + 24, Endian.little);
      expect(uncompSize, greaterThan(256));

      final localFlags = origData.getUint16(localOffset + 6, Endian.little);
      final localFnLen = origData.getUint16(localOffset + 26, Endian.little);
      final localExLen = origData.getUint16(localOffset + 28, Endian.little);
      final dataEnd = localOffset + 30 + localFnLen + localExLen + compSize;
      // Confirm this entry is immediately followed by the central directory.
      expect(dataEnd, cdOffset);

      final descriptor = ByteData(16)
        ..setUint32(0, 0x08074b50, Endian.little)
        ..setUint32(4, crc32, Endian.little)
        ..setUint32(8, compSize, Endian.little)
        ..setUint32(12, uncompSize, Endian.little);

      final builder = BytesBuilder(copy: false)
        ..add(rawZip.sublist(0, dataEnd))
        ..add(descriptor.buffer.asUint8List())
        ..add(rawZip.sublist(cdOffset));
      final patchedZip = builder.toBytes();
      final patchedData = ByteData.sublistView(patchedZip);
      // Set bit 3 (data descriptor) on local header and zero CD uncompressedSize.
      patchedData.setUint16(localOffset + 6, localFlags | 0x08, Endian.little);
      patchedData.setUint16(
        targetCdOffset + 16 + 8,
        origData.getUint16(targetCdOffset + 8, Endian.little) | 0x08,
        Endian.little,
      );
      patchedData.setUint32(targetCdOffset + 16 + 24, 0, Endian.little);
      // Shift EOCD centralDirectoryOffset forward by the 16-byte descriptor.
      patchedData.setUint32(
        eocdOffset + 16 + 16,
        cdOffset + 16,
        Endian.little,
      );

      await expectLater(
        () => env.backupService.restoreArchive(patchedZip),
        throwsA(
          isA<InvalidBackupArchiveException>().having(
            (e) => e.message,
            'message',
            contains('exceeds maximum allowed size'),
          ),
        ),
      );
      expect(await _listRelativeFiles(env.tempDir), isEmpty);
    });

    test(
        'overwrite keeps newly committed assets intact when post-commit runGc throws CorruptPageContentException from unrelated notebook',
        () async {
      final env = await _TestEnv.create(prefix: 'noteeiei_postcommit_gc_');
      addTearDown(env.dispose);

      // Unrelated notebook whose page JSON is corrupt on disk so runGc() fails
      // after the overwrite SQLite transaction has already committed.
      final unrelatedNb = await env.repository.createNotebook(
        title: 'Corrupt Neighbor',
        coverStyle: 'slate',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final unrelatedDoc =
          await env.repository.loadNotebookDocument(unrelatedNb.id);
      await env.pageStore
          .pageFile(unrelatedNb.id, unrelatedDoc.pages.single.pageId)
          .writeAsString('{corrupt json');

      final targetNb = await env.repository.createNotebook(
        title: 'Original Target',
        coverStyle: 'teal',
        defaultTemplate: PaperTemplate.blank,
        defaultPageSize: const PageSizePt(595.0, 842.0),
      );
      final targetDoc = await env.repository.loadNotebookDocument(targetNb.id);
      final targetPageId = targetDoc.pages.single.pageId;

      final newPdfBytes =
          Uint8List.fromList(utf8.encode('%PDF-1.4 committed pdf'));
      final newImgBytes =
          Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47, 77, 88, 99]);
      final newPdfId = sha256.convert(newPdfBytes).toString();
      final newImgId = sha256.convert(newImgBytes).toString();
      final expectedContent = PageContent(
        strokes: [_sampleStroke('committed-stroke')],
        images: [
          ImageElement(
            id: 'img-committed',
            assetId: newImgId,
            x: 10,
            y: 20,
            widthPt: 50,
            heightPt: 50,
            rotationRad: 0,
          ),
        ],
      );

      final overwriteZip = _encodeEntries(<String, List<int>>{
        'manifest.json': _minimalValidManifest(),
        'metadata.json': _minimalMetadata(
          notebooks: [notebookMeta(targetNb.id, title: 'Committed Overwrite')],
          pages: [pageMeta(targetPageId, targetNb.id, pdfAssetId: newPdfId)],
        ),
        'pages/${targetNb.id}/$targetPageId.json':
            utf8.encode(jsonEncode(expectedContent.toJson())),
        'assets/pdfs/$newPdfId.pdf': newPdfBytes,
        'assets/images/$newImgId.png': newImgBytes,
      });

      await expectLater(
        () => env.backupService.restoreArchive(
          overwriteZip,
          conflictStrategy: BackupConflictStrategy.overwrite,
        ),
        throwsA(isA<CorruptPageContentException>()),
      );

      // Post-commit GC failure must NOT delete assets referenced by the
      // already-committed overwrite transaction.
      expect(await env.assetStore.resolvePdfFile(newPdfId).exists(), isTrue);
      expect(
        await env.assetStore.resolvePdfFile(newPdfId).readAsBytes(),
        equals(newPdfBytes),
      );
      expect(env.assetStore.resolveImageFile(newImgId), isNotNull);
      expect(
        await env.assetStore.resolveImageFile(newImgId)!.readAsBytes(),
        equals(newImgBytes),
      );
      final reloadedTarget =
          await env.repository.loadNotebookDocument(targetNb.id);
      expect(reloadedTarget.notebook.title, 'Committed Overwrite');
      expect(reloadedTarget.pageMetadata.single.pdfAssetId, newPdfId);
      expect(reloadedTarget.pages.single.content, equals(expectedContent));
    });
  });
}
