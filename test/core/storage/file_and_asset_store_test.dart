import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/core/models/page_elements.dart';
import 'package:noteeiei/core/storage/asset_store.dart';
import 'package:noteeiei/core/storage/page_content_store.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late PageContentStore pageStore;
  late AssetStore assetStore;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_store_test_');
    pageStore = PageContentStore(tempDir);
    assetStore = AssetStore(tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('PageContentStore', () {
    test('readPageContent returns PageContent.empty() when file does not exist',
        () async {
      final content = await pageStore.readPageContent('nb-1', 'page-1');
      expect(content, equals(PageContent.empty()));
    });

    test(
        'writePageContent overwrites existing page atomically with zero .tmp files and round-trips strokes and Thai TextElement',
        () async {
      final initialContent = PageContent(
        strokes: [
          Stroke(
            id: 'stroke-1',
            toolType: ToolType.pen,
            penKind: PenKind.fountain,
            colorArgb: 0xFF111827,
            baseWidthPt: 2.5,
            points: const [
              StrokePoint(
                x: 10.0,
                y: 20.0,
                pressure: 0.5,
                tilt: 0.1,
                orientation: 0.2,
                timestampMs: 1000,
              ),
              StrokePoint(
                x: 30.0,
                y: 45.0,
                pressure: 0.8,
                tilt: 0.15,
                orientation: 0.25,
                timestampMs: 1016,
              ),
            ],
          ),
        ],
        textBoxes: const [
          TextElement(
            id: 'text-1',
            text: 'สวัสดีครับ',
            x: 100.0,
            y: 200.0,
            widthPt: 240.0,
            fontSizePt: 16.0,
            colorArgb: 0xFF000000,
            isBold: false,
            isItalic: false,
            textAlign: 'left',
          ),
        ],
      );

      await pageStore.writePageContent('nb-1', 'page-1', initialContent);

      final updatedContent = PageContent(
        strokes: [
          Stroke(
            id: 'stroke-2',
            toolType: ToolType.highlighter,
            penKind: null,
            colorArgb: 0x80FDE047,
            baseWidthPt: 12.0,
            points: const [
              StrokePoint(
                x: 50.0,
                y: 60.0,
                pressure: 0.7,
                tilt: 0.0,
                orientation: 0.0,
                timestampMs: 2000,
              ),
            ],
          ),
        ],
        textBoxes: const [
          TextElement(
            id: 'text-2',
            text: 'บันทึกช่วยจำภาษาไทย',
            x: 120.0,
            y: 220.0,
            widthPt: 300.0,
            fontSizePt: 18.0,
            colorArgb: 0xFF0F172A,
            isBold: true,
            isItalic: true,
            textAlign: 'center',
          ),
        ],
      );

      await pageStore.writePageContent('nb-1', 'page-1', updatedContent);

      final loaded = await pageStore.readPageContent('nb-1', 'page-1');
      expect(loaded, equals(updatedContent));

      final pageFile = pageStore.pageFile('nb-1', 'page-1');
      expect(
        pageFile.path,
        equals(p.join(tempDir.path, 'notebooks', 'nb-1', 'pages', 'page-1.json')),
      );
      final pagesDir = pageFile.parent;
      final remainingEntries = await pagesDir.list().toList();
      final tmpFiles = remainingEntries
          .where((e) => p.basename(e.path).contains('.tmp'))
          .toList();
      expect(tmpFiles, isEmpty);
      expect(remainingEntries.length, equals(1));
    });

    test('readPageContent throws CorruptPageContentException on malformed JSON',
        () async {
      final file = pageStore.pageFile('nb-1', 'bad-json');
      await file.parent.create(recursive: true);
      await file.writeAsString('{bad');

      await expectLater(
        pageStore.readPageContent('nb-1', 'bad-json'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test('readPageContent throws CorruptPageContentException on non-map JSON',
        () async {
      final file = pageStore.pageFile('nb-1', 'non-map');
      await file.parent.create(recursive: true);
      await file.writeAsString('[]');

      await expectLater(
        pageStore.readPageContent('nb-1', 'non-map'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test(
        'readPageContent throws CorruptPageContentException when schemaVersion is missing',
        () async {
      final file = pageStore.pageFile('nb-1', 'missing-version');
      await file.parent.create(recursive: true);
      await file.writeAsString('{}');

      await expectLater(
        pageStore.readPageContent('nb-1', 'missing-version'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test(
        'readPageContent throws CorruptPageContentException when schemaVersion > current',
        () async {
      final file = pageStore.pageFile('nb-1', 'future-version');
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({'schemaVersion': 99}));

      await expectLater(
        pageStore.readPageContent('nb-1', 'future-version'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test(
        'readPageContent throws CorruptPageContentException on schemaVersion < 1 or invalid UTF-8',
        () async {
      final zeroFile = pageStore.pageFile('nb-1', 'zero-version');
      await zeroFile.parent.create(recursive: true);
      await zeroFile.writeAsString(jsonEncode({'schemaVersion': 0}));

      await expectLater(
        pageStore.readPageContent('nb-1', 'zero-version'),
        throwsA(isA<CorruptPageContentException>()),
      );

      final badUtf8File = pageStore.pageFile('nb-1', 'bad-utf8');
      await badUtf8File.parent.create(recursive: true);
      await badUtf8File.writeAsBytes([0xFF, 0xFE, 0xFD]);

      await expectLater(
        pageStore.readPageContent('nb-1', 'bad-utf8'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test(
        'readPageContent throws CorruptPageContentException on invalid payload shape',
        () async {
      final file = pageStore.pageFile('nb-1', 'bad-shape');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({'schemaVersion': 1, 'strokes': 'not-a-list'}),
      );

      await expectLater(
        pageStore.readPageContent('nb-1', 'bad-shape'),
        throwsA(isA<CorruptPageContentException>()),
      );
    });

    test('rejects invalid notebookId or pageId with ArgumentError', () {
      const invalidIds = <String>[
        '',
        '   ',
        '.',
        '..',
        '../secret',
        'a/b',
        r'a\b',
        'id\x00null',
      ];

      for (final bad in invalidIds) {
        expect(() => pageStore.pageFile(bad, 'page-1'), throwsArgumentError);
        expect(() => pageStore.pageFile('nb-1', bad), throwsArgumentError);
        expect(
          () => pageStore.deleteNotebookDir(bad),
          throwsArgumentError,
        );
      }
    });

    test('deletePageFile and deleteNotebookDir remove targets and are idempotent',
        () async {
      // Idempotent when missing
      await pageStore.deletePageFile('nb-missing', 'page-missing');
      await pageStore.deleteNotebookDir('nb-missing');

      await pageStore.writePageContent('nb-del', 'p-1', PageContent.empty());
      await pageStore.writePageContent('nb-del', 'p-2', PageContent.empty());

      final p1File = pageStore.pageFile('nb-del', 'p-1');
      final p2File = pageStore.pageFile('nb-del', 'p-2');
      expect(await p1File.exists(), isTrue);
      expect(await p2File.exists(), isTrue);

      await pageStore.deletePageFile('nb-del', 'p-1');
      expect(await p1File.exists(), isFalse);
      // Idempotent second delete
      await pageStore.deletePageFile('nb-del', 'p-1');
      expect(await p2File.exists(), isTrue);

      await pageStore.deleteNotebookDir('nb-del');
      expect(
        await Directory(p.join(tempDir.path, 'notebooks', 'nb-del')).exists(),
        isFalse,
      );
      // Idempotent second delete
      await pageStore.deleteNotebookDir('nb-del');
    });
  });

  group('AssetStore', () {
    test('storePdfBytes deduplicates identical bytes by lowercase SHA-256',
        () async {
      final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.4\nhello'));
      final expectedId = sha256.convert(pdfBytes).toString();

      final id1 = await assetStore.storePdfBytes(pdfBytes);
      final id2 = await assetStore.storePdfBytes(pdfBytes);

      expect(id1, equals(expectedId));
      expect(id2, equals(expectedId));
      expect(id1, matches(RegExp(r'^[a-f0-9]{64}$')));

      final resolved = assetStore.resolvePdfFile(id1);
      expect(await resolved.exists(), isTrue);
      expect(await resolved.readAsBytes(), equals(pdfBytes));
      expect(
        resolved.path,
        equals(p.join(tempDir.path, 'assets', 'pdfs', '$expectedId.pdf')),
      );
    });

    test(
        'storeImageBytes normalizes .PNG to png, deduplicates, and rejects disallowed extensions',
        () async {
      final imgBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final expectedId = sha256.convert(imgBytes).toString();

      final id1 = await assetStore.storeImageBytes(imgBytes, extension: '.PNG');
      final id2 = await assetStore.storeImageBytes(imgBytes, extension: 'png');

      expect(id1, equals(expectedId));
      expect(id2, equals(expectedId));

      final resolved = assetStore.resolveImageFile(id1);
      expect(resolved, isNotNull);
      expect(
        resolved!.path,
        equals(p.join(tempDir.path, 'assets', 'images', '$expectedId.png')),
      );
      expect(await resolved.readAsBytes(), equals(imgBytes));

      await expectLater(
        assetStore.storeImageBytes(imgBytes, extension: 'exe'),
        throwsArgumentError,
      );
      await expectLater(
        assetStore.storeImageBytes(imgBytes, extension: '../png'),
        throwsArgumentError,
      );
      await expectLater(
        assetStore.storeImageBytes(imgBytes, extension: ''),
        throwsArgumentError,
      );
    });

    test(
        'resolvePdfFile and resolveImageFile reject invalid IDs and resolveImageFile returns null when missing',
        () {
      expect(
        () => assetStore.resolvePdfFile('../secret'),
        throwsA(isA<InvalidAssetIdException>()),
      );
      expect(
        () => assetStore.resolveImageFile('../../x'),
        throwsA(isA<InvalidAssetIdException>()),
      );
      expect(
        () => assetStore.resolvePdfFile('not-a-valid-sha-or-uuid'),
        throwsA(isA<InvalidAssetIdException>()),
      );

      final missingSha = 'a' * 64;
      expect(assetStore.resolveImageFile(missingSha), isNull);

      const validUuid = '123e4567-e89b-12d3-a456-426614174000';
      expect(assetStore.resolveImageFile(validUuid), isNull);
      expect(
        assetStore.resolvePdfFile(validUuid).path,
        equals(p.join(tempDir.path, 'assets', 'pdfs', '$validUuid.pdf')),
      );
    });

    test('collectGarbage handles missing asset directories cleanly', () async {
      final deleted = await assetStore.collectGarbage(
        referencedPdfAssetIds: const {},
        referencedImageAssetIds: const {},
      );
      expect(deleted, equals(0));
    });

    test(
        'collectGarbage deletes orphaned PDF and image files and preserves referenced files',
        () async {
      final keepPdfBytes = Uint8List.fromList([1, 2, 3, 4]);
      final orphanPdfBytes = Uint8List.fromList([5, 6, 7, 8]);
      final keepImgBytes = Uint8List.fromList([9, 10, 11]);
      final orphanImgBytes = Uint8List.fromList([12, 13, 14]);

      final keepPdfId = await assetStore.storePdfBytes(keepPdfBytes);
      final orphanPdfId = await assetStore.storePdfBytes(orphanPdfBytes);
      final keepImgId =
          await assetStore.storeImageBytes(keepImgBytes, extension: 'jpg');
      final orphanImgId =
          await assetStore.storeImageBytes(orphanImgBytes, extension: 'webp');

      final deletedCount = await assetStore.collectGarbage(
        referencedPdfAssetIds: {keepPdfId},
        referencedImageAssetIds: {keepImgId},
      );

      expect(deletedCount, equals(2));
      expect(await assetStore.resolvePdfFile(keepPdfId).exists(), isTrue);
      expect(await assetStore.resolvePdfFile(orphanPdfId).exists(), isFalse);
      expect(assetStore.resolveImageFile(keepImgId), isNotNull);
      expect(assetStore.resolveImageFile(orphanImgId), isNull);

      final pdfDirEntries =
          await Directory(p.join(tempDir.path, 'assets', 'pdfs')).list().toList();
      expect(
        pdfDirEntries.where((e) => p.basename(e.path).contains('.tmp')),
        isEmpty,
      );
    });
  });
}
