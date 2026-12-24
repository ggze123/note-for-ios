# NoteEiei Milestone 3 (PDF Import, Virtualized PDF Rendering & Flattened PDF Export) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement Milestone 3 ONLY for NoteEiei: Import PDF as a new notebook (with password/corrupt rejection and SHA-256 deduplication), virtualized `[visiblePages ± 1]` PDFium rendering in `EditorScreen` and `PageOverviewModal` with strict `ui.Image.dispose()`, inserting note pages between PDF pages, and Flattened PDF Export via `package:pdf` (vector templates, 216–300 DPI PDF backgrounds, vector ink/shapes with `PdfBlendMode.multiply` highlighter, forward-compatible image and 300 DPI Flutter-rasterized text layers).

**Architecture:** Clean abstraction boundary (`PdfDocumentService` + `PdfDocumentHandle` backed by `pdfrx` PDFium) consumed by `PdfPageTileCache` (virtualized `[visible ± 1]` rendering with post-frame disposal), `LibraryRepository.importPdfNotebook`, and `FlattenedPdfExporter` (`package:pdf` low-level `PdfGraphics` with shared `StrokeGeometry` outlines and curves), wired via Riverpod providers to `EditorScreen`, `PageOverviewModal`, and `LibraryScreen`.

**Tech Stack:** Flutter 3.47.8 target (VM runs 3.50.0), Dart `^3.13.7`, `pdfrx: ^3.0.0` (core 3.0.0 APIs only), `pdf: ^3.13.1`, `flutter_riverpod: ^2.6.1`, `drift`, `path`, `crypto`, `file_picker`, `uuid: ^4.5.1`.

**Spec:** `docs/superpowers/specs/2026-12-21-ipad-goodnotes-flutter-design.md`  
**Design System:** `design-system/noteeiei/MASTER.md`  
**Prerequisites Completed:** Milestone 0–2 merged on `main` (`231/231` tests passing).

## Global Constraints

- Keep `environment.sdk: ^3.13.7` in `pubspec.yaml`; use `pdfrx: ^3.0.0` and `pdf: ^3.13.1`.
- Only call core `pdfrx` APIs present since `3.0.0` (`pdfrxFlutterInitialize`, `PdfDocument.openFile`, `PdfDocument.openData`, `PdfPasswordException`, `PdfException`, `document.pages`, `document.dispose`, `page.width`, `page.height`, `page.render`, `pdfImage.width`, `pdfImage.height`, `pdfImage.pixels`, `pdfImage.format`, `pdfImage.createImage`, `pdfImage.dispose`).
- Do NOT migrate `package:flutter/material.dart` to `package:material_ui/material_ui.dart` (keep 0 errors, 0 warnings, and 0 new non-material-deprecation info lints).
- Do NOT implement Milestone 4 tools (Lasso, Hold-to-Shape, Text Box UI, Insert Image UI) or Milestone 5 tasks.
- UI rules (`MASTER.md`): zero emojis as structural icons, touch targets `>= 44×44pt`, token-driven `NoteEieiColors` (zero raw hex literals in widget `build()`), descriptive `tooltip` & `Semantics`, respect `MediaQuery.disableAnimationsOf(context)`, and `SafeArea`.
- TDD Red-Green-Refactor for each task and commit cleanly after each verified task.

## Review Focus

1. **Password-protected, corrupt, empty, or 0-page PDFs** → rejected before writing any DB row or asset file; `PasswordProtectedPdfException` surfaces a polite user-facing message.
2. **Stale async PDF renders & OOM discipline on 100+ page PDFs** → `[visiblePages ± 1]` window keeps `tileCount <= 3`; stale renders finishing after eviction or `disposeAll()` dispose their `ui.Image` immediately without leaking or entering cache; `PdfDocumentHandle.dispose()` runs unconditionally even on errors.
3. **PDF-point coordinate alignment & Y-axis inversion on export** → PDF pages preserve exact source `widthPt × heightPt`, ink overlays stay locked at 100%–500% zoom, and `FlattenedPdfExporter` flips `yPdf = H - y` with `PdfBlendMode.multiply` highlighter beneath opaque ink.
4. **Shared-asset deduplication & GC safety** → re-importing identical PDF bytes shares one SHA-256 `pdfAssetId`; deleting one notebook preserves the PDF file for another; deleting all PDF pages from a mixed notebook updates `hasPdfPages = false` and runs Asset GC.
5. **Save flush before PDF export & modal teardown** → triggering Export PDF from `EditorTopNavBar` flushes pending writes first and blocks on flush failure; popping `EditorScreen` or `PageOverviewModal` cancels timers and disposes all tiles and document handles.

## File Structure

- `docs/superpowers/plans/2026-12-24-m3-pdf-import-and-flattened-export.md` — This plan.
- `pubspec.yaml` — Add `pdfrx: ^3.0.0` and `pdf: ^3.13.1`.
- `lib/core/models/page_elements.dart` — Add `PageBackgroundType` and optional PDF fields on `EditorPageState`.
- `lib/features/editor/ink/stroke_geometry.dart` — Extract `FountainOutlineGeometry` and `QuadraticCurveSegment` shared by canvas and PDF export.
- `lib/features/editor/pdf/pdf_document_service.dart` — `PdfDocumentService`, `PdfDocumentHandle`, `PdfPageMetrics`, `PdfRenderedBitmap`, domain exceptions, and `PdfrxDocumentService`.
- `lib/features/editor/pdf/pdf_page_tile_cache.dart` — Virtualized `[visiblePages ± 1]` `PdfPageTileCache` with `maxTileDimensionPx` clamping and strict disposal.
- `lib/features/editor/pdf/flattened_pdf_exporter.dart` — `FlattenedPdfExporter`, `FlattenedPdfExportOptions`, and `defaultFlutterTextLayerRasterizer`.
- `lib/main.dart` — Add `WidgetsFlutterBinding.ensureInitialized()`.
- `lib/features/library/data/library_repository.dart` — Propagate PDF fields in `loadNotebookDocument`/`duplicatePage` and add `importPdfNotebook`.
- `lib/features/editor/state/editor_controller.dart` — Copy PDF fields in non-persisted `duplicatePage` and keep `hasPdfPages` synced.
- `lib/core/storage/storage_providers.dart` — Add `pdfDocumentServiceProvider` and `flattenedPdfExporterProvider`.
- `lib/features/library/state/library_controller.dart` — Add `importPdfNotebook` and `exportNotebookPdf`.
- `lib/features/editor/canvas/template_paper_painter.dart` — Accept optional `pdfBackgroundImage` in `CommittedPageRenderer`.
- `lib/features/editor/presentation/editor_toolbar.dart` — Add optional `onExportPdf` and `Export & Backup` menu on `EditorTopNavBar`.
- `lib/features/editor/presentation/editor_screen.dart` — Wire `PdfPageTileCache`, zoom debounce, post-frame disposal, and `onExportPdf`.
- `lib/features/editor/pages/page_overview_modal.dart` — Render PDF thumbnail backgrounds and `PDF` badge in `PageOverviewModal`.
- `lib/features/library/presentation/library_screen.dart` — Wire `Import PDF`, `Export PDF` menu item, and `onExportPdf` callback to `EditorScreen`.
- Tests:
  - `test/core/models_and_coordinates_test.dart`
  - `test/features/editor/ink/ink_geometry_test.dart`
  - `test/features/editor/pdf/pdf_document_service_test.dart`
  - `test/features/editor/pdf/pdf_page_tile_cache_test.dart`
  - `test/features/library/pdf_import_repository_test.dart`
  - `test/features/editor/pdf/flattened_pdf_exporter_test.dart`
  - `test/features/editor/pdf/editor_pdf_integration_test.dart`
  - `test/features/library/presentation/library_screen_test.dart`

## Tasks

- [ ] **Task 0:** Save Milestone 3 plan document and commit.
- [ ] **Task 1:** Add `pdfrx: ^3.0.0` & `pdf: ^3.13.1`, inspect installed APIs, add `PageBackgroundType` / PDF fields on `EditorPageState`, and extract shared `StrokeGeometry` helpers (TDD + commit).
- [ ] **Task 2:** Implement `PdfDocumentService` abstraction and `PdfrxDocumentService` backend + `WidgetsFlutterBinding.ensureInitialized()` in `main.dart` (TDD + commit).
- [ ] **Task 3:** Implement virtualized `[visiblePages ± 1]` `PdfPageTileCache` with strict `ui.Image` disposal (TDD + commit).
- [ ] **Task 4:** Add `LibraryRepository.importPdfNotebook`, metadata propagation in `loadNotebookDocument`/`duplicatePage`/`EditorController`, `pdfDocumentServiceProvider`, and `LibraryController.importPdfNotebook` (TDD + commit).
- [ ] **Task 5:** Implement `FlattenedPdfExporter`, `flattenedPdfExporterProvider`, and `LibraryController.exportNotebookPdf` (TDD + commit).
- [ ] **Task 6:** Render virtualized PDF pages in `CommittedPageRenderer`, `EditorScreen`, `PageOverviewModal`, and add `Export & Backup` menu on `EditorTopNavBar` (TDD + commit).
- [ ] **Task 7:** Wire `Import PDF` and `Export PDF` in `LibraryScreen`, update & expand tests, run full `flutter analyze` and `flutter test`, and commit.
