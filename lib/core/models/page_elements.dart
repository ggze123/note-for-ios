import 'dart:math' as math;
import 'dart:ui';

import '../geometry/page_coordinate_transform.dart';

/// Light-tone page background templates supported in v1.
enum PaperTemplate { blank, ruled, grid, dotted }

/// Background source type for an editor page.
enum PageBackgroundType { template, pdf }

/// Active canvas interaction tool.
enum ToolType { pen, highlighter, eraser, lasso, textBox, image }

/// Nib behavior for freehand pen strokes.
enum PenKind { fountain, ballpoint }

/// Granularity used by the eraser tool.
enum EraserMode { stroke, partial }

/// Geometric primitives created by shape recognition or shape tools.
enum ShapeKind { line, rectangle, ellipse, triangle }

const Object _unset = Object();

Rect _paddedBounds({
  required double minX,
  required double minY,
  required double maxX,
  required double maxY,
  required double strokeWidthPt,
}) {
  final halfStroke = strokeWidthPt / 2;
  return Rect.fromLTRB(
    minX - halfStroke,
    minY - halfStroke,
    maxX + halfStroke,
    maxY + halfStroke,
  );
}

bool _listsEqual<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A single sampled stylus or pointer input point in logical PDF points.
class StrokePoint {
  const StrokePoint({
    required this.x,
    required this.y,
    required this.pressure,
    required this.tilt,
    required this.orientation,
    required this.timestampMs,
  });

  factory StrokePoint.fromJson(Map<String, dynamic> json) {
    return StrokePoint(
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      pressure: (json['pressure'] as num).toDouble(),
      tilt: (json['tilt'] as num).toDouble(),
      orientation: (json['orientation'] as num).toDouble(),
      timestampMs: (json['timestampMs'] as num).toInt(),
    );
  }

  final double x;
  final double y;
  final double pressure;
  final double tilt;
  final double orientation;
  final int timestampMs;

  Offset get offset => Offset(x, y);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'x': x,
        'y': y,
        'pressure': pressure,
        'tilt': tilt,
        'orientation': orientation,
        'timestampMs': timestampMs,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StrokePoint &&
          x == other.x &&
          y == other.y &&
          pressure == other.pressure &&
          tilt == other.tilt &&
          orientation == other.orientation &&
          timestampMs == other.timestampMs;

  @override
  int get hashCode => Object.hash(x, y, pressure, tilt, orientation, timestampMs);
}

/// A freehand ink or highlighter stroke stored in logical PDF-point coordinates.
class Stroke {
  Stroke({
    required this.id,
    required this.toolType,
    this.penKind,
    required this.colorArgb,
    required this.baseWidthPt,
    required List<StrokePoint> points,
  }) : points = List.unmodifiable(points);

  factory Stroke.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['points'] as List<dynamic>? ?? const <dynamic>[];
    return Stroke(
      id: json['id'] as String,
      toolType: ToolType.values.byName(json['toolType'] as String),
      penKind: json['penKind'] == null
          ? null
          : PenKind.values.byName(json['penKind'] as String),
      colorArgb: (json['colorArgb'] as num).toInt(),
      baseWidthPt: (json['baseWidthPt'] as num).toDouble(),
      points: rawPoints
          .map((item) => StrokePoint.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final String id;
  final ToolType toolType;
  final PenKind? penKind;
  final int colorArgb;
  final double baseWidthPt;
  final List<StrokePoint> points;

  /// Tight bounding box of [points] padded on each edge by `baseWidthPt / 2`.
  Rect get boundingBox {
    if (points.isEmpty) return Rect.zero;
    var minX = points.first.x;
    var minY = points.first.y;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < points.length; i++) {
      final point = points[i];
      if (point.x < minX) minX = point.x;
      if (point.y < minY) minY = point.y;
      if (point.x > maxX) maxX = point.x;
      if (point.y > maxY) maxY = point.y;
    }
    return _paddedBounds(
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
      strokeWidthPt: baseWidthPt,
    );
  }

  Stroke copyWith({
    String? id,
    ToolType? toolType,
    Object? penKind = _unset,
    int? colorArgb,
    double? baseWidthPt,
    List<StrokePoint>? points,
  }) {
    return Stroke(
      id: id ?? this.id,
      toolType: toolType ?? this.toolType,
      penKind: identical(penKind, _unset) ? this.penKind : penKind as PenKind?,
      colorArgb: colorArgb ?? this.colorArgb,
      baseWidthPt: baseWidthPt ?? this.baseWidthPt,
      points: points ?? this.points,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'toolType': toolType.name,
        'penKind': penKind?.name,
        'colorArgb': colorArgb,
        'baseWidthPt': baseWidthPt,
        'points': points.map((p) => p.toJson()).toList(growable: false),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Stroke &&
          id == other.id &&
          toolType == other.toolType &&
          penKind == other.penKind &&
          colorArgb == other.colorArgb &&
          baseWidthPt == other.baseWidthPt &&
          _listsEqual(points, other.points);

  @override
  int get hashCode => Object.hash(
        id,
        toolType,
        penKind,
        colorArgb,
        baseWidthPt,
        Object.hashAll(points),
      );
}

/// A vector shape element defined by start and end points in PDF points.
class ShapeElement {
  const ShapeElement({
    required this.id,
    required this.kind,
    required this.colorArgb,
    required this.strokeWidthPt,
    required this.isHighlighter,
    required this.start,
    required this.end,
  });

  factory ShapeElement.fromJson(Map<String, dynamic> json) {
    final startMap = json['start'] as Map<String, dynamic>;
    final endMap = json['end'] as Map<String, dynamic>;
    return ShapeElement(
      id: json['id'] as String,
      kind: ShapeKind.values.byName(json['kind'] as String),
      colorArgb: (json['colorArgb'] as num).toInt(),
      strokeWidthPt: (json['strokeWidthPt'] as num).toDouble(),
      isHighlighter: json['isHighlighter'] as bool,
      start: Offset(
        (startMap['x'] as num).toDouble(),
        (startMap['y'] as num).toDouble(),
      ),
      end: Offset(
        (endMap['x'] as num).toDouble(),
        (endMap['y'] as num).toDouble(),
      ),
    );
  }

  final String id;
  final ShapeKind kind;
  final int colorArgb;
  final double strokeWidthPt;
  final bool isHighlighter;
  final Offset start;
  final Offset end;

  /// Bounding box covering [start] and [end] regardless of drag direction,
  /// padded by `strokeWidthPt / 2`.
  Rect get boundingBox => _paddedBounds(
        minX: math.min(start.dx, end.dx),
        minY: math.min(start.dy, end.dy),
        maxX: math.max(start.dx, end.dx),
        maxY: math.max(start.dy, end.dy),
        strokeWidthPt: strokeWidthPt,
      );

  ShapeElement copyWith({
    String? id,
    ShapeKind? kind,
    int? colorArgb,
    double? strokeWidthPt,
    bool? isHighlighter,
    Offset? start,
    Offset? end,
  }) {
    return ShapeElement(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      colorArgb: colorArgb ?? this.colorArgb,
      strokeWidthPt: strokeWidthPt ?? this.strokeWidthPt,
      isHighlighter: isHighlighter ?? this.isHighlighter,
      start: start ?? this.start,
      end: end ?? this.end,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'kind': kind.name,
        'colorArgb': colorArgb,
        'strokeWidthPt': strokeWidthPt,
        'isHighlighter': isHighlighter,
        'start': <String, dynamic>{'x': start.dx, 'y': start.dy},
        'end': <String, dynamic>{'x': end.dx, 'y': end.dy},
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShapeElement &&
          id == other.id &&
          kind == other.kind &&
          colorArgb == other.colorArgb &&
          strokeWidthPt == other.strokeWidthPt &&
          isHighlighter == other.isHighlighter &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(
        id,
        kind,
        colorArgb,
        strokeWidthPt,
        isHighlighter,
        start,
        end,
      );
}

/// A positioned rich-text box element stored in logical PDF points.
class TextElement {
  const TextElement({
    required this.id,
    required this.text,
    required this.x,
    required this.y,
    required this.widthPt,
    required this.fontSizePt,
    required this.colorArgb,
    required this.isBold,
    required this.isItalic,
    required this.textAlign,
  });

  factory TextElement.fromJson(Map<String, dynamic> json) {
    return TextElement(
      id: json['id'] as String,
      text: json['text'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      widthPt: (json['widthPt'] as num).toDouble(),
      fontSizePt: (json['fontSizePt'] as num).toDouble(),
      colorArgb: (json['colorArgb'] as num).toInt(),
      isBold: json['isBold'] as bool,
      isItalic: json['isItalic'] as bool,
      textAlign: json['textAlign'] as String,
    );
  }

  final String id;
  final String text;
  final double x;
  final double y;
  final double widthPt;
  final double fontSizePt;
  final int colorArgb;
  final bool isBold;
  final bool isItalic;
  final String textAlign;

  TextElement copyWith({
    String? id,
    String? text,
    double? x,
    double? y,
    double? widthPt,
    double? fontSizePt,
    int? colorArgb,
    bool? isBold,
    bool? isItalic,
    String? textAlign,
  }) {
    return TextElement(
      id: id ?? this.id,
      text: text ?? this.text,
      x: x ?? this.x,
      y: y ?? this.y,
      widthPt: widthPt ?? this.widthPt,
      fontSizePt: fontSizePt ?? this.fontSizePt,
      colorArgb: colorArgb ?? this.colorArgb,
      isBold: isBold ?? this.isBold,
      isItalic: isItalic ?? this.isItalic,
      textAlign: textAlign ?? this.textAlign,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'text': text,
        'x': x,
        'y': y,
        'widthPt': widthPt,
        'fontSizePt': fontSizePt,
        'colorArgb': colorArgb,
        'isBold': isBold,
        'isItalic': isItalic,
        'textAlign': textAlign,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TextElement &&
          id == other.id &&
          text == other.text &&
          x == other.x &&
          y == other.y &&
          widthPt == other.widthPt &&
          fontSizePt == other.fontSizePt &&
          colorArgb == other.colorArgb &&
          isBold == other.isBold &&
          isItalic == other.isItalic &&
          textAlign == other.textAlign;

  @override
  int get hashCode => Object.hash(
        id,
        text,
        x,
        y,
        widthPt,
        fontSizePt,
        colorArgb,
        isBold,
        isItalic,
        textAlign,
      );
}

/// An embedded image element referencing an asset stored in the note bundle.
class ImageElement {
  const ImageElement({
    required this.id,
    required this.assetId,
    required this.x,
    required this.y,
    required this.widthPt,
    required this.heightPt,
    required this.rotationRad,
  });

  factory ImageElement.fromJson(Map<String, dynamic> json) {
    return ImageElement(
      id: json['id'] as String,
      assetId: json['assetId'] as String,
      x: (json['x'] as num).toDouble(),
      y: (json['y'] as num).toDouble(),
      widthPt: (json['widthPt'] as num).toDouble(),
      heightPt: (json['heightPt'] as num).toDouble(),
      rotationRad: (json['rotationRad'] as num).toDouble(),
    );
  }

  final String id;
  final String assetId;
  final double x;
  final double y;
  final double widthPt;
  final double heightPt;
  final double rotationRad;

  Rect get rect => Rect.fromLTWH(x, y, widthPt, heightPt);

  Offset get center => Offset(x + widthPt * 0.5, y + heightPt * 0.5);

  /// The four corner points rotated around [center] by [rotationRad].
  List<Offset> get rotatedCorners {
    final c = center;
    final hw = widthPt * 0.5;
    final hh = heightPt * 0.5;
    final cosA = math.cos(rotationRad);
    final sinA = math.sin(rotationRad);
    Offset rot(double dx, double dy) => Offset(
          c.dx + dx * cosA - dy * sinA,
          c.dy + dx * sinA + dy * cosA,
        );
    return <Offset>[
      rot(-hw, -hh),
      rot(hw, -hh),
      rot(hw, hh),
      rot(-hw, hh),
    ];
  }

  /// Tight axis-aligned bounding box around [rotatedCorners].
  Rect get boundingBox {
    final corners = rotatedCorners;
    var minX = corners.first.dx;
    var minY = corners.first.dy;
    var maxX = minX;
    var maxY = minY;
    for (var i = 1; i < corners.length; i++) {
      final pt = corners[i];
      if (pt.dx < minX) minX = pt.dx;
      if (pt.dy < minY) minY = pt.dy;
      if (pt.dx > maxX) maxX = pt.dx;
      if (pt.dy > maxY) maxY = pt.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  ImageElement copyWith({
    String? id,
    String? assetId,
    double? x,
    double? y,
    double? widthPt,
    double? heightPt,
    double? rotationRad,
  }) {
    return ImageElement(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      x: x ?? this.x,
      y: y ?? this.y,
      widthPt: widthPt ?? this.widthPt,
      heightPt: heightPt ?? this.heightPt,
      rotationRad: rotationRad ?? this.rotationRad,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'assetId': assetId,
        'x': x,
        'y': y,
        'widthPt': widthPt,
        'heightPt': heightPt,
        'rotationRad': rotationRad,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImageElement &&
          id == other.id &&
          assetId == other.assetId &&
          x == other.x &&
          y == other.y &&
          widthPt == other.widthPt &&
          heightPt == other.heightPt &&
          rotationRad == other.rotationRad;

  @override
  int get hashCode =>
      Object.hash(id, assetId, x, y, widthPt, heightPt, rotationRad);
}

/// Immutable, versioned container for all vector and media elements on a page.
class PageContent {
  PageContent({
    this.schemaVersion = currentSchemaVersion,
    List<Stroke> strokes = const <Stroke>[],
    List<ShapeElement> shapes = const <ShapeElement>[],
    List<TextElement> textBoxes = const <TextElement>[],
    List<ImageElement> images = const <ImageElement>[],
  })  : strokes = List.unmodifiable(strokes),
        shapes = List.unmodifiable(shapes),
        textBoxes = List.unmodifiable(textBoxes),
        images = List.unmodifiable(images);

  factory PageContent.empty() => PageContent();

  factory PageContent.fromJson(Map<String, dynamic> json) {
    final rawStrokes = json['strokes'] as List<dynamic>? ?? const <dynamic>[];
    final rawShapes = json['shapes'] as List<dynamic>? ?? const <dynamic>[];
    final rawTextBoxes =
        json['textBoxes'] as List<dynamic>? ?? const <dynamic>[];
    final rawImages = json['images'] as List<dynamic>? ?? const <dynamic>[];
    return PageContent(
      schemaVersion:
          (json['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
      strokes: rawStrokes
          .map((item) => Stroke.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
      shapes: rawShapes
          .map((item) => ShapeElement.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
      textBoxes: rawTextBoxes
          .map((item) => TextElement.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
      images: rawImages
          .map((item) => ImageElement.fromJson(item as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final List<Stroke> strokes;
  final List<ShapeElement> shapes;
  final List<TextElement> textBoxes;
  final List<ImageElement> images;

  PageContent copyWith({
    int? schemaVersion,
    List<Stroke>? strokes,
    List<ShapeElement>? shapes,
    List<TextElement>? textBoxes,
    List<ImageElement>? images,
  }) {
    return PageContent(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      strokes: strokes ?? this.strokes,
      shapes: shapes ?? this.shapes,
      textBoxes: textBoxes ?? this.textBoxes,
      images: images ?? this.images,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'strokes': strokes.map((s) => s.toJson()).toList(growable: false),
        'shapes': shapes.map((s) => s.toJson()).toList(growable: false),
        'textBoxes': textBoxes.map((t) => t.toJson()).toList(growable: false),
        'images': images.map((i) => i.toJson()).toList(growable: false),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageContent &&
          schemaVersion == other.schemaVersion &&
          _listsEqual(strokes, other.strokes) &&
          _listsEqual(shapes, other.shapes) &&
          _listsEqual(textBoxes, other.textBoxes) &&
          _listsEqual(images, other.images);

  @override
  int get hashCode => Object.hash(
        schemaVersion,
        Object.hashAll(strokes),
        Object.hashAll(shapes),
        Object.hashAll(textBoxes),
        Object.hashAll(images),
      );
}

/// Complete editor state for a single logical page.
class EditorPageState {
  const EditorPageState({
    required this.pageId,
    required this.sizePt,
    required this.template,
    required this.content,
    required this.contentRevision,
    this.backgroundType = PageBackgroundType.template,
    this.pdfAssetId,
    this.pdfPageIndex,
  });

  final String pageId;
  final PageSizePt sizePt;
  final PaperTemplate template;
  final PageContent content;
  final int contentRevision;
  final PageBackgroundType backgroundType;
  final String? pdfAssetId;
  final int? pdfPageIndex;

  /// Whether this page renders a PDF page background with valid 1-based index.
  bool get isPdfPage =>
      backgroundType == PageBackgroundType.pdf &&
      pdfAssetId != null &&
      pdfPageIndex != null &&
      pdfPageIndex! >= 1;

  EditorPageState copyWith({
    String? pageId,
    PageSizePt? sizePt,
    PaperTemplate? template,
    PageContent? content,
    int? contentRevision,
    PageBackgroundType? backgroundType,
    Object? pdfAssetId = _unset,
    Object? pdfPageIndex = _unset,
  }) {
    return EditorPageState(
      pageId: pageId ?? this.pageId,
      sizePt: sizePt ?? this.sizePt,
      template: template ?? this.template,
      content: content ?? this.content,
      contentRevision: contentRevision ?? this.contentRevision,
      backgroundType: backgroundType ?? this.backgroundType,
      pdfAssetId: identical(pdfAssetId, _unset)
          ? this.pdfAssetId
          : pdfAssetId as String?,
      pdfPageIndex: identical(pdfPageIndex, _unset)
          ? this.pdfPageIndex
          : pdfPageIndex as int?,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EditorPageState &&
          pageId == other.pageId &&
          sizePt == other.sizePt &&
          template == other.template &&
          content == other.content &&
          contentRevision == other.contentRevision &&
          backgroundType == other.backgroundType &&
          pdfAssetId == other.pdfAssetId &&
          pdfPageIndex == other.pdfPageIndex;

  @override
  int get hashCode => Object.hash(
        pageId,
        sizePt,
        template,
        content,
        contentRevision,
        backgroundType,
        pdfAssetId,
        pdfPageIndex,
      );
}
