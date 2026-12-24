import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/features/editor/pdf/pdf_document_service.dart';
import 'package:pdf/pdf.dart' as pdf;

Future<Uint8List> _buildSamplePdf({
  List<({double widthPt, double heightPt})> pageSizes = const [
    (widthPt: 595.28, heightPt: 841.89),
    (widthPt: 841.89, heightPt: 595.28),
  ],
}) async {
  final doc = pdf.PdfDocument();
  for (final size in pageSizes) {
    final page = pdf.PdfPage(
      doc,
      pageFormat: pdf.PdfPageFormat(size.widthPt, size.heightPt, marginAll: 0),
    );
    final g = page.getGraphics();
    g.setFillColor(const pdf.PdfColor(0.05, 0.58, 0.53));
    g.drawRect(0, 0, size.widthPt, size.heightPt * 0.5);
    g.fillPath();
  }
  return doc.save();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('noteeiei_pdfrx_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getTemporaryDirectory' ||
          call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getApplicationSupportDirectory') {
        return tempDir.path;
      }
      return null;
    });
  });

  tearDownAll(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('PdfRenderedBitmap', () {
    test('bgraToRgba swaps red and blue channels while preserving green and alpha', () {
      final bgra = Uint8List.fromList(<int>[
        10, 20, 30, 255, // B=10, G=20, R=30, A=255
        200, 100, 50, 128, // B=200, G=100, R=50, A=128
      ]);
      final rgba = PdfRenderedBitmap.bgraToRgba(bgra);
      expect(rgba, equals(Uint8List.fromList(<int>[
        30, 20, 10, 255,
        50, 100, 200, 128,
      ])));
    });

    test('toRgbBytesOpaqueWhite composites alpha over white background', () {
      final rgba = Uint8List.fromList(<int>[
        0, 0, 0, 255, // opaque black -> 0,0,0
        0, 0, 0, 0, // transparent -> 255,255,255
        200, 100, 0, 128, // ~50% over white -> ~228,178,127
      ]);
      final bitmap = PdfRenderedBitmap(
        widthPx: 3,
        heightPx: 1,
        rgbaBytes: rgba,
      );
      final rgb = bitmap.toRgbBytesOpaqueWhite();
      expect(rgb.length, 9);
      expect(rgb.sublist(0, 3), equals(<int>[0, 0, 0]));
      expect(rgb.sublist(3, 6), equals(<int>[255, 255, 255]));
      expect(rgb[6], closeTo(227, 2));
      expect(rgb[7], closeTo(177, 2));
      expect(rgb[8], closeTo(127, 2));
    });

    test('toUiImage decodes RGBA pixels into a disposable ui.Image', () async {
      final bitmap = PdfRenderedBitmap(
        widthPx: 2,
        heightPx: 2,
        rgbaBytes: Uint8List.fromList(<int>[
          255, 0, 0, 255,
          0, 255, 0, 255,
          0, 0, 255, 255,
          255, 255, 255, 255,
        ]),
      );
      final image = await bitmap.toUiImage();
      try {
        expect(image.width, 2);
        expect(image.height, 2);
        final byteData =
            await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        expect(byteData, isNotNull);
        expect(byteData!.getUint8(0), 255);
        expect(byteData.getUint8(1), 0);
        expect(byteData.getUint8(2), 0);
      } finally {
        image.dispose();
      }
    });
  });

  group('PdfrxDocumentService', () {
    test('opens valid PDF bytes, reports exact page metrics, renders bitmap and image, and disposes cleanly', () async {
      final bytes = await _buildSamplePdf();
      final service = PdfrxDocumentService();
      final handle = await service.openBytes(bytes, sourceName: 'sample.pdf');
      try {
        expect(handle.pageCount, 2);
        expect(handle.pages.length, 2);
        expect(handle.pages[0].pageNumber, 1);
        expect(handle.pages[0].widthPt, closeTo(595.28, 0.1));
        expect(handle.pages[0].heightPt, closeTo(841.89, 0.1));
        expect(handle.pages[1].pageNumber, 2);
        expect(handle.pages[1].widthPt, closeTo(841.89, 0.1));
        expect(handle.pages[1].heightPt, closeTo(595.28, 0.1));

        final bitmap = await handle.renderPageBitmap(
          pageNumber: 1,
          widthPx: 120,
          heightPx: 170,
        );
        expect(bitmap, isNotNull);
        expect(bitmap!.widthPx, 120);
        expect(bitmap.heightPx, 170);
        expect(bitmap.rgbaBytes.length, 120 * 170 * 4);

        final image = await handle.renderPageImage(
          pageNumber: 2,
          widthPx: 170,
          heightPx: 120,
          lowPriority: true,
        );
        expect(image, isNotNull);
        try {
          expect(image!.width, 170);
          expect(image.height, 120);
        } finally {
          image?.dispose();
        }
      } finally {
        await handle.dispose();
        await handle.dispose(); // idempotent
      }
    });

    test('rejects corrupt non-PDF bytes with InvalidPdfException', () async {
      final service = PdfrxDocumentService();
      await expectLater(
        () => service.openBytes(
          Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
          sourceName: 'corrupt.pdf',
        ),
        throwsA(isA<InvalidPdfException>()),
      );
    });
  });
}
