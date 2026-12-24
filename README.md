# NoteEiei

Offline-first iPad note-taking and PDF annotation app inspired by Goodnotes, built with **Flutter 3.50** (`material_ui`) and **Dart 3.14**.

Developed on **Windows 11 (no local Mac)** with automated **Codemagic (`mac_mini_m2`)** unsigned `.ipa` builds sideloaded onto physical iPad + Apple Pencil hardware via **Sideloadly**.

---

## Features (v1 — Milestones 0–5)

- **Smooth Stylus & Ink Engine:**
  - Logical **PDF Points** coordinate system (`1 pt = 1/72 in`) decoupled from display DPI and zoom (`50%–500%`).
  - **Fountain Pen** with adaptive input (real Apple Pencil pressure when available, automatic velocity fallback for USB-C Pencil/mouse, preserving `tilt`/`orientation`).
  - **Ballpoint Pen** and **Highlighter** rendered in a dedicated `BlendMode.multiply` layer beneath opaque ink.
  - **Eraser** with both whole-stroke removal and analytical **partial vector polyline splitting** (never paints white over content).
  - **Palm Rejection** (`Stylus Only` toggle) plus desktop shortcuts (`Space + Drag` / middle-drag pan, `Mouse Wheel` scroll, `Ctrl + Wheel` zoom).
- **Power Tools (Milestone 4):**
  - **Hold-to-Shape** (`8 pt` / `450 ms`): snaps strokes to parametric `Line`, `Rectangle`, `Ellipse`, or `Triangle` with live drag-resize before lifting.
  - **Single-Page Lasso:** freehand polygon selection (bbox pre-filter + ray-casting) across strokes, shapes, text boxes, and images — Move, Scale, Recolor (preserving highlighter alpha), Duplicate, and Delete.
  - **Thai & Emoji Text Box:** box-wide styling (size, bold, italic, alignment, color) powered by a shared `TextBoxRenderer` for exact parity across canvas, Lasso, and PDF export.
  - **Insert Image:** aspect-locked placement, drag, corner resize, and free rotation with SHA-256 content-addressed storage.
- **PDF Import, Virtualization & Flattened Export (Milestone 3):**
  - Native PDFium rendering via `pdfrx` (1 PDF per notebook in v1, password-protected PDFs rejected gracefully) with interleaved template note pages.
  - **Flattened PDF Export** via `pdf`: pure vector templates/ink/shapes/highlighter multiply layers, `216–300 DPI` PDF backgrounds, and `300 DPI` Flutter-rasterized Thai/Emoji text layer (`rawStraightRgba`).
- **Offline Library, Persistence & Backup (Milestone 2):**
  - Hierarchical folders, notebook grid/list views, Minimal Vector Covers, and full CRUD backed by **Drift SQLite** (sync-ready columns preserved for v2).
  - Atomic per-page JSON writes (`temp -> rename`) with `500 ms` debounce + app-lifecycle flush and unreferenced asset garbage collection.
  - **`.noteeiei.zip` Backup & Restore** (per-notebook and full library) with safe **Clone with new UUIDs** default and optional **Overwrite** confirmation.
- **Studio Design System & UX:**
  - Dual token-driven themes (**Warm Paper Studio** Light Mode & **Slate Dark Studio + Teal** Dark Mode), `System / Light / Dark` switcher.
  - Minimal Top Bar, dockable **Floating Pill Toolbar** (`Top / Left / Right` — compact 2-column vertical mode on `1024×768`), **Focus Mode**, and **Page Overview Modal**.
  - Accessible `>= 44×44pt` touch targets, `MediaQuery.disableAnimationsOf(context)` support, `SafeArea`, and vector-only iconography.

---

## Architecture

```mermaid
flowchart TD
    Input["Raw Pointer Input & Palm Rejection\n(Stylus Pressure / Velocity Fallback)"] --> Viewport["CanvasViewportController\n(50%-500% Zoom, Vertical Continuous Scroll)"]
    Viewport --> Canvas["Two-Layer Per-Page Canvas\n(Committed Raster Cache + ActiveStrokePainter)"]
    Canvas --> Virtual["[visiblePages ± 1] Virtualization\n& 24-Slot LRU Overview Thumbnails"]
    Input --> Controller["EditorController (Riverpod)\n& 50+ Step Command Undo/Redo"]
    Controller --> Tools["Vector Tools\n(Eraser Split, Hold-to-Shape, Lasso, TextBox, Image)"]
    Controller --> AutoSave["AutoSaveCoordinator\n(500 ms Debounce + Lifecycle Flush)"]
    AutoSave --> JSON["PageContentStore\n(Atomic .tmp -> rename JSON)"]
    AutoSave --> DB["Drift SQLite\n(folders, notebooks, pages + sync columns)"]
    DB --> Assets["AssetStore\n(SHA-256 PDFs & Images + GC)"]
    Assets --> Backup["BackupArchiveService\n(.noteeiei.zip Exclusive Export / Safe Restore)"]
    Assets --> PdfExport["FlattenedPdfExporter\n(Vector Ink + 216-300 DPI PDF/Thai Layers)"]
```

---

## Engineering & Performance Highlights

| Area | Design Choice |
|---|---|
| Coordinate System | Unified page-local PDF points (`595.28 × 841.89 pt` A4 or source PDF page dimensions) |
| GPU Memory Discipline | `[visiblePages ± 1]` buffer with explicit post-frame `ui.Image.dispose()` |
| Raster & Tile Safety Cap | `4096 px` max longest edge in both `PdfPageTileCache` and `CommittedPageRenderer.rasterize` |
| Overview Thumbnails | Bounded `24`-slot LRU cache (`320 px` max edge, ~6.9 MB RGBA ceiling for 100–500+ page PDFs) |
| Sub-Pixel Alignment | `rasterize` scales by `(widthPx / widthPt, heightPx / heightPt)` to avoid ceiling-pixel stretch |
| Storage Safety | `BackupArchiveService` exports & restores serialized via `LibraryRepository.runExclusive`; Windows-safe ID validation & rollback-safe asset GC |
| Verification | Automated unit, widget, integration, and stress suites (120-page PDF virtualization, 24-slot LRU eviction, 1,200-stroke / 24,000-point page, 25-page backup/restore & PDF export) — run `flutter test` for live totals |

---

## Project Structure

```text
lib/
  core/
    geometry/    # PageCoordinateTransform & PageSizePt
    models/      # Immutable DTOs (Stroke, Shape, TextElement, ImageElement, PageContent)
    storage/     # Drift DB, Atomic PageContentStore, SHA-256 AssetStore, BackupArchiveService
    theme/       # NoteEieiColors & AppTheme (Light / Dark)
  features/
    library/
      data/      # Transactional LibraryRepository & asset GC
      models/    # FolderModel, NotebookSummary, NotebookDocument
      presentation/ # LibraryScreen, LibrarySidebar, NotebookDialogs
      state/     # Riverpod LibraryController
    editor/
      canvas/    # Two-layer painters, PageCacheManager, PageImageCache, InputPolicy, Viewport
      history/   # Command-pattern Undo/Redo stack
      ink/       # Adaptive pressure/velocity resolver & stroke outline geometry
      pages/     # PageOverviewModal (LRU PDF thumbnails, insert/duplicate/delete/reorder)
      pdf/       # pdfrx PdfDocumentService, PdfPageTileCache, FlattenedPdfExporter
      presentation/ # EditorScreen, FloatingPillToolbar, M4 interactive overlays
      state/     # EditorController & AutoSaveCoordinator
      tools/     # EraserEngine, ShapeRecognizer, LassoEngine, TextBoxRenderer, ImageImportService
```

---

## Getting Started (Local Development)

### Prerequisites
- Flutter `3.50+` (`channel stable`, `Dart 3.14+`)
- Note: import `package:material_ui/material_ui.dart` (Flutter 3.50+ standalone Material package).
- Visual Studio Build Tools with **Desktop development with C++** (for Windows builds) or Android SDK / emulator.

### Analyze & Run Tests
```bash
flutter pub get
flutter analyze
flutter test
```

> **Windows tip:** If your workspace or Flutter SDK path contains spaces (which can affect native C asset compilation for `pdfium_dart` / `objective_c`), invoke Flutter using Windows 8.3 short paths from `cmd`:
> ```cmd
> cmd /c "cd /d D:\NOTEEI~1 && D:\FLUTTE~1\flutter\bin\flutter.bat test"
> ```

---

## Building & Installing on iPad (Windows → Codemagic → Sideloadly)

1. Push commits to `main` on GitHub (`ggze123/note-for-ios`).
2. Run the **`ios-unsigned-ipa`** workflow defined in [`codemagic.yaml`](codemagic.yaml) (`mac_mini_m2` runner: `flutter pub get` → `flutter analyze` → `flutter test` → `flutter build ios --release --no-codesign` → packages `NoteEiei-unsigned.ipa`).
3. Download `NoteEiei-unsigned.ipa` from Codemagic artifacts.
4. Sideload onto iPad using **Sideloadly** on Windows with your Apple ID.
5. **7-Day Free Signing Tip:** Export a **Full Library Backup (`.noteeiei.zip`)** from the Library sidebar before refreshing your sideload certificate.

---

## Roadmap

- **v1 (Complete — M0–M5):** Setup & CI, Core Stylus Canvas, Library/Drift/Backup, PDF Import & Flattened Export, Power Tools (Shape/Lasso/Text/Image), Performance Hardening & Portfolio Polish.
- **v2 (Planned):** Cloud sync & auth (schema columns already reserved), handwriting OCR & PDF text search, audio sync, study tape/flashcards, multi-tab notebooks, dark paper templates, multi-PDF notebooks.
