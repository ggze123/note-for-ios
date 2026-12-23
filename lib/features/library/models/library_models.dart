import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';

const Object _unset = Object();

bool _listsEqual<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Thrown when moving a folder would create a cycle in the folder hierarchy.
class FolderCycleException implements Exception {
  const FolderCycleException(this.message);

  final String message;

  @override
  String toString() => 'FolderCycleException: $message';
}

/// Thrown when attempting to delete the sole remaining page of a notebook.
class CannotDeleteLastPageException implements Exception {
  const CannotDeleteLastPageException(this.message);

  final String message;

  @override
  String toString() => 'CannotDeleteLastPageException: $message';
}

/// Immutable domain model representing a library folder.
class FolderModel {
  const FolderModel({
    required this.id,
    required this.name,
    this.parentFolderId,
    required this.colorHex,
    required this.createdAt,
    required this.updatedAt,
    required this.syncVersion,
  });

  final String id;
  final String name;
  final String? parentFolderId;
  final String colorHex;
  final int createdAt;
  final int updatedAt;
  final int syncVersion;

  FolderModel copyWith({
    String? id,
    String? name,
    Object? parentFolderId = _unset,
    String? colorHex,
    int? createdAt,
    int? updatedAt,
    int? syncVersion,
  }) {
    return FolderModel(
      id: id ?? this.id,
      name: name ?? this.name,
      parentFolderId: identical(parentFolderId, _unset)
          ? this.parentFolderId
          : parentFolderId as String?,
      colorHex: colorHex ?? this.colorHex,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncVersion: syncVersion ?? this.syncVersion,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FolderModel &&
          id == other.id &&
          name == other.name &&
          parentFolderId == other.parentFolderId &&
          colorHex == other.colorHex &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt &&
          syncVersion == other.syncVersion;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        parentFolderId,
        colorHex,
        createdAt,
        updatedAt,
        syncVersion,
      );
}

/// Lightweight notebook summary shown in the library shelf and document header.
class NotebookSummary {
  const NotebookSummary({
    required this.id,
    this.folderId,
    required this.title,
    required this.coverStyle,
    required this.defaultPaperTemplate,
    required this.defaultPageWidthPt,
    required this.defaultPageHeightPt,
    required this.pageCount,
    required this.hasPdfPages,
    required this.createdAt,
    required this.updatedAt,
    required this.syncVersion,
  });

  final String id;
  final String? folderId;
  final String title;
  final String coverStyle;
  final PaperTemplate defaultPaperTemplate;
  final double defaultPageWidthPt;
  final double defaultPageHeightPt;
  final int pageCount;
  final bool hasPdfPages;
  final int createdAt;
  final int updatedAt;
  final int syncVersion;

  NotebookSummary copyWith({
    String? id,
    Object? folderId = _unset,
    String? title,
    String? coverStyle,
    PaperTemplate? defaultPaperTemplate,
    double? defaultPageWidthPt,
    double? defaultPageHeightPt,
    int? pageCount,
    bool? hasPdfPages,
    int? createdAt,
    int? updatedAt,
    int? syncVersion,
  }) {
    return NotebookSummary(
      id: id ?? this.id,
      folderId:
          identical(folderId, _unset) ? this.folderId : folderId as String?,
      title: title ?? this.title,
      coverStyle: coverStyle ?? this.coverStyle,
      defaultPaperTemplate: defaultPaperTemplate ?? this.defaultPaperTemplate,
      defaultPageWidthPt: defaultPageWidthPt ?? this.defaultPageWidthPt,
      defaultPageHeightPt: defaultPageHeightPt ?? this.defaultPageHeightPt,
      pageCount: pageCount ?? this.pageCount,
      hasPdfPages: hasPdfPages ?? this.hasPdfPages,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncVersion: syncVersion ?? this.syncVersion,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotebookSummary &&
          id == other.id &&
          folderId == other.folderId &&
          title == other.title &&
          coverStyle == other.coverStyle &&
          defaultPaperTemplate == other.defaultPaperTemplate &&
          defaultPageWidthPt == other.defaultPageWidthPt &&
          defaultPageHeightPt == other.defaultPageHeightPt &&
          pageCount == other.pageCount &&
          hasPdfPages == other.hasPdfPages &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt &&
          syncVersion == other.syncVersion;

  @override
  int get hashCode => Object.hash(
        id,
        folderId,
        title,
        coverStyle,
        defaultPaperTemplate,
        defaultPageWidthPt,
        defaultPageHeightPt,
        pageCount,
        hasPdfPages,
        createdAt,
        updatedAt,
        syncVersion,
      );
}

/// Persistent SQLite metadata for a single notebook page.
class PageMetadata {
  const PageMetadata({
    required this.id,
    required this.notebookId,
    required this.sortOrder,
    required this.sizePt,
    required this.backgroundType,
    this.templateType,
    this.pdfAssetId,
    this.pdfPageIndex,
    required this.createdAt,
    required this.updatedAt,
    required this.syncVersion,
  });

  final String id;
  final String notebookId;
  final int sortOrder;
  final PageSizePt sizePt;
  final String backgroundType;
  final PaperTemplate? templateType;
  final String? pdfAssetId;
  final int? pdfPageIndex;
  final int createdAt;
  final int updatedAt;
  final int syncVersion;

  PageMetadata copyWith({
    String? id,
    String? notebookId,
    int? sortOrder,
    PageSizePt? sizePt,
    String? backgroundType,
    Object? templateType = _unset,
    Object? pdfAssetId = _unset,
    Object? pdfPageIndex = _unset,
    int? createdAt,
    int? updatedAt,
    int? syncVersion,
  }) {
    return PageMetadata(
      id: id ?? this.id,
      notebookId: notebookId ?? this.notebookId,
      sortOrder: sortOrder ?? this.sortOrder,
      sizePt: sizePt ?? this.sizePt,
      backgroundType: backgroundType ?? this.backgroundType,
      templateType: identical(templateType, _unset)
          ? this.templateType
          : templateType as PaperTemplate?,
      pdfAssetId: identical(pdfAssetId, _unset)
          ? this.pdfAssetId
          : pdfAssetId as String?,
      pdfPageIndex: identical(pdfPageIndex, _unset)
          ? this.pdfPageIndex
          : pdfPageIndex as int?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      syncVersion: syncVersion ?? this.syncVersion,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageMetadata &&
          id == other.id &&
          notebookId == other.notebookId &&
          sortOrder == other.sortOrder &&
          sizePt == other.sizePt &&
          backgroundType == other.backgroundType &&
          templateType == other.templateType &&
          pdfAssetId == other.pdfAssetId &&
          pdfPageIndex == other.pdfPageIndex &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt &&
          syncVersion == other.syncVersion;

  @override
  int get hashCode => Object.hash(
        id,
        notebookId,
        sortOrder,
        sizePt,
        backgroundType,
        templateType,
        pdfAssetId,
        pdfPageIndex,
        createdAt,
        updatedAt,
        syncVersion,
      );
}

/// Complete loaded notebook including summary, editor page states, and metadata.
class NotebookDocument {
  NotebookDocument({
    required this.notebook,
    required List<EditorPageState> pages,
    required List<PageMetadata> pageMetadata,
  })  : pages = List<EditorPageState>.unmodifiable(pages),
        pageMetadata = List<PageMetadata>.unmodifiable(pageMetadata);

  final NotebookSummary notebook;
  final List<EditorPageState> pages;
  final List<PageMetadata> pageMetadata;

  NotebookDocument copyWith({
    NotebookSummary? notebook,
    List<EditorPageState>? pages,
    List<PageMetadata>? pageMetadata,
  }) {
    return NotebookDocument(
      notebook: notebook ?? this.notebook,
      pages: pages ?? this.pages,
      pageMetadata: pageMetadata ?? this.pageMetadata,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotebookDocument &&
          notebook == other.notebook &&
          _listsEqual(pages, other.pages) &&
          _listsEqual(pageMetadata, other.pageMetadata);

  @override
  int get hashCode => Object.hash(
        notebook,
        Object.hashAll(pages),
        Object.hashAll(pageMetadata),
      );
}
