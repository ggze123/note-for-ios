# NoteEiei Milestone 2 (Library, Drift Persistence, Page Overview & Backup/Restore) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add offline-first persistence (Drift SQLite + atomic JSON page files + immutable SHA-256 asset store + unreferenced asset GC + 500 ms debounced auto-save with lifecycle flush), portable `.noteeiei.zip` single-notebook and full-library Backup/Restore (with safe clone-vs-overwrite conflict resolution), a Page Overview modal (add/insert/duplicate/delete/reorder pages), and the `MASTER.md`-compliant Split-Workspace Library screen wired to the existing Milestone 1 Editor.

**Architecture:** Clean repository boundary (`LibraryRepository`) coordinating Drift SQLite metadata (`folders`, `notebooks`, `pages` with v2 sync columns), atomic per-page JSON storage (`<appDocDir>/notebooks/<notebookId>/pages/<pageId>.json`), content-addressed binary assets (`<appDocDir>/assets/{pdfs,images}/`), and `BackupArchiveService` (`.noteeiei.zip`), exposed via Riverpod providers to `LibraryScreen` and `EditorScreen`.

**Tech Stack:** Flutter 3.47.8 (stable), Dart 3.13.7, `flutter_riverpod: ^2.6.1`, `drift`, `sqlite3_flutter_libs`, `sqlite3`, `path`, `path_provider: ^2.1.5`, `archive`, `crypto`, `file_picker`, `uuid: ^4.5.1`, dev deps `drift_dev`, `build_runner`.

**Spec:** `docs/superpowers/specs/2026-12-21-ipad-goodnotes-flutter-design.md`  
**Design System:** `design-system/noteeiei/MASTER.md`  
**Prerequisite Completed:** Plan 1 (`docs/superpowers/plans/2026-12-21-m0-m1-foundation-and-stylus-canvas.md`) merged on `main` (`106/106` tests passing, `flutter analyze` clean).

## Global Constraints

- Flutter `3.47.8` (stable), Dart `3.13.7`; local Windows tests run via `D:\FLUTTE~1\flutter\bin\flutter.bat test` (8.3 short path without spaces so `objective_c` native-asset hooks compile cleanly). Commit generated `app_database.g.dart` so CI (`codemagic.yaml` and `.github/workflows/ios-unsigned-ipa.yml`) does not need to run `build_runner`.
- Offline-first local storage (`windows` and `ios` `iPadOS 15.0+` only; no cloud sync/auth and no Flutter Web target in v1).
- Drift SQLite schema includes v2 sync columns on EVERY table (`id` UUID v4 PK, `createdAt` epoch ms UTC, `updatedAt` epoch ms UTC, `deletedAt` nullable epoch ms, `syncVersion` int default `0`) and enables `PRAGMA foreign_keys = ON`.
- Confirmed deletes in v1 hard-delete DB rows + page JSON files and immediately run Unreferenced Asset GC (no Trash UI in v1; `deletedAt` preserved in schema for v2 Trash/Sync).
- Page JSON path: `<appDocDir>/notebooks/<notebookId>/pages/<pageId>.json` with `schemaVersion: 1`, atomic write (write to `.tmp`, flush, then `rename`), auto-save debounced **500 ms** + immediate flush on page switch, editor exit, and `paused`/`inactive`/`detached` app lifecycle.
- Immutable binary assets: `<appDocDir>/assets/pdfs/<assetId>.pdf`, `<appDocDir>/assets/images/<assetId>.<ext>` (SHA-256 keyed, path-traversal sanitized).
- `.noteeiei.zip` archive supports both `scope: 'notebook'` and `scope: 'library'`, containing `manifest.json` (`schemaVersion`, `scope`, `exportedAt`), `metadata.json` (`folders`, `notebooks`, `pages`), `pages/<notebookId>/<pageId>.json`, and referenced `assets/pdfs/*` + `assets/images/*`. Restore conflict rule: default **Clone with new UUIDs** (full FK + JSON path remap), optional **Overwrite** ONLY via explicit user confirmation — never silently overwrite existing data.
- Paper sizes: A4 (`595.28 × 841.89 pt`), Letter (`612.0 × 792.0 pt`), A5 (`419.53 × 595.28 pt`) Portrait & Landscape; light-tone templates only (`blank`, `ruled`, `grid`, `dotted`).
- Library UI (`MASTER.md` §3 & §4): Split Workspace (left sidebar `232 pt` on width `>= 720`, collapsible `Drawer` on narrower screens; `All Notes`, hierarchical Folders, bottom `.noteeiei.zip` Backup Card; main Grid/List of Minimal Vector Notebook Covers using palette `['#0D9488', '#C2410C', '#4D7C0F', '#475569', '#0F766E', '#6366F1']` + crisp `PDF` badge).
- UI rules: zero emojis as structural icons, all interactive touch targets `>= 44×44pt`, zero hardcoded hex color literals in widget `build()` methods (use `NoteEieiColors`), respect `MediaQuery.disableAnimationsOf(context)`, descriptive `tooltip` & `Semantics`, and accessible button alternatives (`Move Up` / `Move Down`) alongside drag-to-reorder.

## Review Focus

1. **Atomic overwrite & corrupt/future-version JSON** → overwriting an existing `<pageId>.json` leaves zero `.tmp` files; malformed JSON or `schemaVersion > 1` throws `CorruptPageContentException` instead of silently returning `PageContent.empty()` and wiping user strokes on the next save (pinned in Task 2).
2. **Folder hierarchy cycle & shared-asset GC safety** → moving a folder into itself or a descendant throws `FolderCycleException`; deleting a notebook deletes unreferenced assets while preserving any content-hashed asset still referenced by another notebook (pinned in Task 3).
3. **Zip-Slip traversal & full UUID remapping on Clone restore** → archive entries containing `../`, leading `/`, or drive prefixes throw `InvalidBackupArchiveException` before writing anything to disk; restoring a colliding archive with default `cloneWithNewIds` remaps every folder/parent/notebook/page UUID + page JSON path without mutating existing rows or files (pinned in Task 4).
4. **Auto-save debounce coalescing, lifecycle flush & post-dispose safety** → rapid edits within 500 ms coalesce to 1 disk write; `flushNow()` on editor exit / `paused` / `inactive` persists immediately with zero lost strokes; disposing cancels timers so no callback fires after unmount (pinned in Tasks 5 & 6).
5. **Last-page deletion guard & contiguous `sortOrder` on reorder** → deleting the sole remaining page in a notebook throws `CannotDeleteLastPageException` (and is disabled in UI), and insert/duplicate/delete/reorder always maintain contiguous `sortOrder` `0..N-1` (pinned in Tasks 3 & 7).

## File Structure

- `pubspec.yaml` — Add `drift`, `sqlite3_flutter_libs`, `sqlite3`, `path`, `archive`, `crypto`, `file_picker` and dev deps `drift_dev`, `build_runner`.
- `lib/core/geometry/page_coordinate_transform.dart` — Add `letterLandscape`, `a5Portrait`, and `a5Landscape` constants on `PageSizePt`.
- `lib/core/storage/app_database.dart` & `app_database.g.dart` — Drift schema (`Folders`, `Notebooks`, `Pages` with v2 sync columns), `PRAGMA foreign_keys = ON`, `inMemory()` and `openAt(File)`.
- `lib/core/storage/page_content_store.dart` — Atomic `.tmp` → `rename` JSON store + `CorruptPageContentException`.
- `lib/core/storage/asset_store.dart` — Immutable SHA-256 PDF/image asset store, path-traversal guards, and unreferenced asset GC.
- `lib/core/storage/backup_archive_service.dart` — `.noteeiei.zip` export (notebook/library), inspect, Zip-Slip validation, and conflict-safe restore (`cloneWithNewIds` / `overwrite`).
- `lib/core/storage/storage_providers.dart` — Riverpod providers wiring database, stores, repository, backup service, auto-save coordinator, and shared `appThemeModeProvider`.
- `lib/features/library/models/library_models.dart` — Immutable domain DTOs (`FolderModel`, `NotebookSummary`, `PageMetadata`, `NotebookDocument`) and domain exceptions (`FolderCycleException`, `CannotDeleteLastPageException`).
- `lib/features/library/data/library_repository.dart` — Transactional folder/notebook/page CRUD coordinated with page JSON files and asset GC.
- `lib/features/library/state/library_controller.dart` — Riverpod `AsyncNotifier` managing folders, notebooks, active folder filter, view mode (`grid`/`list`), and backup/restore actions.
- `lib/features/library/presentation/library_sidebar.dart` — `232 pt` sidebar / drawer with brand mark, `All Notes`, hierarchical folder tree, and `.noteeiei.zip` Backup & Restore card.
- `lib/features/library/presentation/notebook_dialogs.dart` — Create Notebook, Rename/Move/Delete confirmations, and Restore Conflict dialog (default Clone as Copy + explicit Overwrite).
- `lib/features/library/presentation/library_screen.dart` — Split-Workspace Library screen with Minimal Vector Covers, Grid/List toggle, theme toggle, Import PDF M3 notice, and navigation to `EditorScreen`.
- `lib/features/editor/state/auto_save_coordinator.dart` — 500 ms debounced per-page writer with `flushNow()` and safe `dispose()`.
- `lib/features/editor/history/editor_history.dart` — Add `DuplicatePageCommand`, `DeletePageCommand`, and `ReorderPagesCommand`.
- `lib/features/editor/state/editor_controller.dart` — Support opening/persisting a `NotebookDocument`, auto-save wiring, page overview mutations, and shared `ThemeMode`.
- `lib/features/editor/pages/page_overview_modal.dart` — Thumbnail grid modal with Insert After (template picker), Duplicate, Delete (guarded on 1 page), and drag + Move Up/Down reorder.
- `lib/features/editor/presentation/editor_toolbar.dart` — Add optional Back to Library, Notebook Title, `PDF` badge, Page Overview, Export Backup, and subtle save-status indicator on `EditorTopNavBar`.
- `lib/features/editor/presentation/editor_screen.dart` — Wire `AppLifecycleListener` flush, Back-button flush, Page Overview modal, and backup export trigger.
- `lib/main.dart` — Boot into `LibraryScreen` using shared `appThemeModeProvider` while preserving `'NoteEiei'` text for `test/app_smoke_test.dart`.
- `test/core/storage/app_database_test.dart`
- `test/core/storage/file_and_asset_store_test.dart`
- `test/features/library/library_repository_test.dart`
- `test/core/storage/backup_archive_service_test.dart`
- `test/features/editor/state/auto_save_and_page_history_test.dart`
- `test/features/editor/presentation/editor_persistence_integration_test.dart`
- `test/features/editor/pages/page_overview_modal_test.dart`
- `test/features/library/presentation/library_screen_test.dart`

---

### Task 1: Storage Dependencies, Extended `PageSizePt` & Drift `AppDatabase`

**Files:**
- Modify: `pubspec.yaml`
- Modify: `lib/core/geometry/page_coordinate_transform.dart`
- Create: `lib/core/storage/app_database.dart`
- Create (generated): `lib/core/storage/app_database.g.dart`
- Test: `test/core/storage/app_database_test.dart`

**Interfaces:**
- Consumes: `PageSizePt` (`lib/core/geometry/page_coordinate_transform.dart`).
- Produces:
  - `PageSizePt.letterLandscape = PageSizePt(792.0, 612.0)`, `PageSizePt.a5Portrait = PageSizePt(419.53, 595.28)`, `PageSizePt.a5Landscape = PageSizePt(595.28, 419.53)`.
  - Drift tables (each with `id` `TextColumn` PK, `createdAt` `IntColumn`, `updatedAt` `IntColumn`, `deletedAt` `IntColumn` nullable, `syncVersion` `IntColumn` default `0`):
    - `Folders`: `name`, `parentFolderId` (nullable FK → `Folders.id` onDelete cascade), `colorHex` (`TextColumn`).
    - `Notebooks`: `folderId` (nullable FK → `Folders.id` onDelete cascade), `title`, `coverStyle` (`TextColumn`, hex color e.g. `#0D9488`), `defaultPaperTemplate` (`TextColumn`), `defaultPageWidthPt` (`RealColumn`), `defaultPageHeightPt` (`RealColumn`).
    - `Pages`: `notebookId` (FK → `Notebooks.id` onDelete cascade), `sortOrder` (`IntColumn`), `pageWidthPt` (`RealColumn`), `pageHeightPt` (`RealColumn`), `backgroundType` (`TextColumn`, `'template'` | `'pdf'`), `templateType` (nullable `TextColumn`), `pdfAssetId` (nullable `TextColumn`), `pdfPageIndex` (nullable `IntColumn`).
  - `class AppDatabase extends _$AppDatabase` with `schemaVersion => 1`, `MigrationStrategy` executing `PRAGMA foreign_keys = ON;` in `beforeOpen`, `AppDatabase.inMemory()`, and `AppDatabase.openAt(File dbFile)`.

- [ ] **Step 1: Add packages & run `flutter pub get`**
  Add runtime deps `drift`, `sqlite3_flutter_libs`, `sqlite3`, `path`, `archive`, `crypto`, `file_picker` and dev deps `drift_dev`, `build_runner` to `pubspec.yaml` (check caret constraints cleanly so Windows `cmd.exe` does not strip `^`, then run `D:\FLUTTE~1\flutter\bin\flutter.bat pub get`).
- [ ] **Step 2: Write failing test `test/core/storage/app_database_test.dart`**
  Assertions:
  - `PageSizePt.a5Portrait`, `a5Landscape`, `letterLandscape` have exact dimensions.
  - Insert folder → subfolder → notebook → 2 pages; verify `syncVersion == 0` and `deletedAt == null` defaults.
  - Delete notebook cascades deletion to all its `Pages` rows (`PRAGMA foreign_keys = ON`).
  - Delete parent folder cascades deletion to subfolder, notebook, and pages.
  - Inserting a `Page` with non-existent `notebookId` throws a foreign-key `SqliteException`.
- [ ] **Step 3: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/app_database_test.dart`
  Expected: FAIL (missing `app_database.dart` and `PageSizePt` constants).
- [ ] **Step 4: Extend `PageSizePt`, create `lib/core/storage/app_database.dart`, and generate `app_database.g.dart`**
  Run: `dart run build_runner build --delete-conflicting-outputs`
  Expected: `app_database.g.dart` created cleanly with zero errors.
- [ ] **Step 5: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/app_database_test.dart`**
  Expected: PASS with zero analyzer issues.
- [ ] **Step 6: Commit**
  `git add pubspec.yaml pubspec.lock lib/core/geometry/page_coordinate_transform.dart lib/core/storage/app_database.dart lib/core/storage/app_database.g.dart test/core/storage/app_database_test.dart`
  `git commit -m "feat: add Drift SQLite schema with sync metadata and extended page sizes"`

---

### Task 2: Atomic `PageContentStore` & Immutable SHA-256 `AssetStore` + Asset GC

**Files:**
- Create: `lib/core/storage/page_content_store.dart`
- Create: `lib/core/storage/asset_store.dart`
- Test: `test/core/storage/file_and_asset_store_test.dart`

**Interfaces:**
- Consumes: `PageContent` (`lib/core/models/page_elements.dart`), `crypto` (`sha256`), `path`.
- Produces:
  - `class CorruptPageContentException implements Exception { final String message; final Object? cause; }`
  - `class InvalidAssetIdException implements Exception { final String message; }`
  - `class PageContentStore(Directory rootDir)`:
    - `File pageFile(String notebookId, String pageId)` → `<rootDir>/notebooks/<notebookId>/pages/<pageId>.json` (rejects IDs containing path separators, `..`, or empty strings with `ArgumentError`).
    - `Future<void> writePageContent(String notebookId, String pageId, PageContent content)` — creates parent dirs, writes UTF-8 JSON to `<file>.tmp` with `flush: true`, renames atomically over target (on Windows, handles replacing existing target safely).
    - `Future<PageContent> readPageContent(String notebookId, String pageId)` — returns `PageContent.empty()` if file does not exist yet; parses JSON and verifies `schemaVersion == PageContent.currentSchemaVersion` (`1`); throws `CorruptPageContentException` on invalid JSON, non-Map payload, or unsupported `schemaVersion`.
    - `Future<void> deletePageFile(String notebookId, String pageId)` (idempotent if missing).
    - `Future<void> deleteNotebookDir(String notebookId)` (idempotent if missing).
  - `class AssetStore(Directory rootDir)`:
    - `Future<String> storePdfBytes(Uint8List bytes)` — returns lowercase hex SHA-256 `assetId`; writes `<rootDir>/assets/pdfs/<assetId>.pdf` once atomically (skips rewrite if already present).
    - `Future<String> storeImageBytes(Uint8List bytes, {required String extension})` — normalizes & allowlists `png`, `jpg`, `jpeg`, `webp`, `gif`, `heic`; returns lowercase hex SHA-256 `assetId`; writes `<rootDir>/assets/images/<assetId>.<ext>` atomically.
    - `File resolvePdfFile(String assetId)` / `File? resolveImageFile(String assetId)` (validates `assetId` matches `^[a-f0-9]{64}$` or safe UUID regex; throws `InvalidAssetIdException` on traversal attempts).
    - `Future<int> collectGarbage({required Set<String> referencedPdfAssetIds, required Set<String> referencedImageAssetIds})` — deletes unreferenced files under `assets/pdfs/` and `assets/images/` and returns deleted file count.

- [ ] **Step 1: Write failing tests in `test/core/storage/file_and_asset_store_test.dart`**
  Assertions (covering **Review Focus #1**):
  - `writePageContent` twice on same `(notebookId, pageId)` overwrites cleanly, round-trips strokes + Thai `TextElement`, and leaves **zero** `.tmp` files.
  - `readPageContent` on non-existent file returns `PageContent.empty()`.
  - Writing malformed JSON (`"{bad"`) or `{"schemaVersion": 99}` makes `readPageContent` throw `CorruptPageContentException` (does NOT return empty content).
  - Invalid `notebookId`/`pageId` with `../` throws `ArgumentError`.
  - `storePdfBytes` / `storeImageBytes` deduplicate identical bytes to identical SHA-256 `assetId`.
  - `resolvePdfFile('../secret')` throws `InvalidAssetIdException`.
  - `collectGarbage` deletes orphaned PDF/image files and preserves referenced files, returning exact deleted count.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/file_and_asset_store_test.dart`
  Expected: FAIL with missing imports.
- [ ] **Step 3: Implement `page_content_store.dart` and `asset_store.dart` (GREEN)**
  Use `dart:io` temp directories inside tests. Ensure atomic write cleans up `.tmp` on failure.
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/file_and_asset_store_test.dart`**
  Expected: PASS with zero issues.
- [ ] **Step 5: Commit**
  `git add lib/core/storage/page_content_store.dart lib/core/storage/asset_store.dart test/core/storage/file_and_asset_store_test.dart`
  `git commit -m "feat: add atomic page JSON store and content-addressed asset store with GC"`

---

### Task 3: `LibraryRepository` (Transactional Folder, Notebook & Page CRUD)

**Files:**
- Create: `lib/features/library/models/library_models.dart`
- Create: `lib/features/library/data/library_repository.dart`
- Test: `test/features/library/library_repository_test.dart`

**Interfaces:**
- Consumes: `AppDatabase` (Task 1), `PageContentStore` & `AssetStore` (Task 2), `PageSizePt`, `PaperTemplate`, `PageContent`, `EditorPageState`, `Uuid`.
- Produces:
  - Exceptions: `FolderCycleException`, `CannotDeleteLastPageException`.
  - Immutable models: `FolderModel { id, name, parentFolderId, colorHex, createdAt, updatedAt, syncVersion }`, `NotebookSummary { id, folderId, title, coverStyle, defaultPaperTemplate, defaultPageWidthPt, defaultPageHeightPt, pageCount, hasPdfPages, createdAt, updatedAt, syncVersion }`, `PageMetadata { id, notebookId, sortOrder, sizePt, backgroundType, templateType, pdfAssetId, pdfPageIndex, createdAt, updatedAt, syncVersion }`, `NotebookDocument { notebook: NotebookSummary, pages: List<EditorPageState>, pageMetadata: List<PageMetadata> }`.
  - `class LibraryRepository({required AppDatabase db, required PageContentStore pageStore, required AssetStore assetStore, Uuid uuid = const Uuid()})`:
    - `Future<List<FolderModel>> listFolders()`
    - `Future<FolderModel> createFolder({required String name, String? parentFolderId, String colorHex = '#0D9488'})`
    - `Future<void> renameFolder(String folderId, String newName)`
    - `Future<void> moveFolder(String folderId, String? newParentFolderId)` — walks ancestor chain and throws `FolderCycleException` if `newParentFolderId == folderId` or is a descendant.
    - `Future<void> deleteFolder(String folderId)` — gathers all descendant folder/notebook IDs, deletes DB rows (cascade), deletes every affected notebook directory, then runs `runAssetGarbageCollection()`.
    - `Future<List<NotebookSummary>> listNotebooks({String? folderId})` (`folderId == null` lists ALL notebooks sorted by `updatedAt` desc; returns `pageCount` and `hasPdfPages`!).
    - `Future<NotebookSummary> createNotebook({required String title, String? folderId, required String coverStyle, required PaperTemplate defaultTemplate, required PageSizePt defaultPageSize})` — creates notebook + initial page (`sortOrder: 0`) + writes empty page JSON atomically.
    - `Future<void> renameNotebook(String notebookId, String newTitle)`
    - `Future<void> moveNotebook(String notebookId, String? folderId)`
    - `Future<void> deleteNotebook(String notebookId)` — deletes DB row (cascade pages), deletes notebook page dir, runs `runAssetGarbageCollection()`.
    - `Future<NotebookDocument> loadNotebookDocument(String notebookId)` — loads ordered pages (`sortOrder` asc) + reads each page's `PageContent` from `pageStore`.
    - `Future<void> savePageContent(String notebookId, String pageId, PageContent content)` — writes JSON atomically, updates `pages.updatedAt` & `notebooks.updatedAt`, increments `pages.syncVersion`.
    - `Future<EditorPageState> insertPage({required String notebookId, required int insertIndex, required PaperTemplate template, PageSizePt? sizePt})` — normalizes contiguous `sortOrder` `0..N-1` in a DB transaction + writes empty page JSON.
    - `Future<EditorPageState> duplicatePage({required String notebookId, required String sourcePageId})` — inserts copy right after `sourcePageId`, copies `PageContent` JSON, normalizes `sortOrder` `0..N-1`.
    - `Future<void> deletePage({required String notebookId, required String pageId})` — throws `CannotDeleteLastPageException` if notebook has only 1 page; otherwise deletes DB row, reindexes `sortOrder` `0..N-1`, deletes JSON file, and runs `runAssetGarbageCollection()`.
    - `Future<void> reorderPages({required String notebookId, required List<String> orderedPageIds})` — verifies exact permutation of notebook page IDs and updates `sortOrder` `0..N-1` transactionally.
    - `Future<int> runAssetGarbageCollection()` — scans `pages.pdfAssetId` and all page JSON `images[*].assetId` across remaining notebooks, calls `assetStore.collectGarbage(...)`.

- [ ] **Step 1: Write failing tests in `test/features/library/library_repository_test.dart`**
  Assertions (covering **Review Focus #2 & #5**):
  - Folder create → rename → move to valid sibling works; moving folder into itself or grandchild throws `FolderCycleException`.
  - Create notebook with A4/A5/Letter creates initial page (`sortOrder: 0`), `pageCount == 1`; `savePageContent` + `loadNotebookDocument` persists strokes & bumps `updatedAt`.
  - **Shared-asset GC:** Two notebooks reference the same content-hashed image asset (`assetId`); deleting notebook A deletes A's page dir and removes unreferenced assets from B's absence, while **preserving** the shared image referenced by notebook B; deleting notebook B removes it (`collectGarbage` returns `1`).
  - **Last-page guard:** `deletePage` on a 1-page notebook throws `CannotDeleteLastPageException`.
  - `insertPage` (at index 0 and middle), `duplicatePage` (copies strokes into distinct `pageId`), `deletePage` (on multi-page), and `reorderPages` all maintain contiguous `sortOrder` `0..N-1`.
  - `deleteFolder` recursively deletes child folders, notebooks, page dirs, and unreferenced assets.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/library/library_repository_test.dart`
  Expected: FAIL with missing imports.
- [ ] **Step 3: Implement `library_models.dart` and `library_repository.dart` (GREEN)**
  Run DB mutations inside `db.transaction(...)`; never swallow `CorruptPageContentException` during GC or loading.
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/library/library_repository_test.dart`**
  Expected: PASS with zero issues.
- [ ] **Step 5: Commit**
  `git add lib/features/library/models/library_models.dart lib/features/library/data/library_repository.dart test/features/library/library_repository_test.dart`
  `git commit -m "feat: add transactional LibraryRepository with cycle guard and asset GC"`

---

### Task 4: `.noteeiei.zip` `BackupArchiveService` (Export, Inspect & Conflict-Safe Restore)

**Files:**
- Create: `lib/core/storage/backup_archive_service.dart`
- Test: `test/core/storage/backup_archive_service_test.dart`

**Interfaces:**
- Consumes: `AppDatabase`, `PageContentStore`, `AssetStore`, `LibraryRepository`, `archive`, `uuid`.
- Produces:
  - `enum BackupScope { notebook, library }`
  - `enum BackupConflictStrategy { cloneWithNewIds, overwrite }`
  - `class InvalidBackupArchiveException implements Exception { final String message; }`
  - `class BackupInspection { final int schemaVersion; final BackupScope scope; final DateTime exportedAt; final int folderCount; final int notebookCount; final int pageCount; final List<String> conflictingNotebookIds; final List<String> conflictingFolderIds; bool get hasConflicts; }`
  - `class RestoreResult { final int foldersRestored; final int notebooksRestored; final int pagesRestored; final List<String> restoredNotebookIds; final BackupConflictStrategy strategyUsed; }`
  - `class BackupArchiveService({required AppDatabase db, required PageContentStore pageStore, required AssetStore assetStore, required LibraryRepository repository, Uuid uuid = const Uuid()})`:
    - `Future<Uint8List> exportNotebook(String notebookId)` — creates zip with `manifest.json` (`schemaVersion: 1`, `scope: 'notebook'`, `exportedAt`), `metadata.json` (notebook + ancestor folder chain + pages), `pages/<notebookId>/<pageId>.json`, and referenced `assets/pdfs/*` + `assets/images/*`.
    - `Future<Uint8List> exportLibrary()` — same format with `scope: 'library'` covering all folders, notebooks, pages, and referenced assets.
    - `Future<BackupInspection> inspectArchive(Uint8List zipBytes)` — validates zip structure, rejects Zip-Slip paths (`../`, leading `/`, `\` drive prefixes, null bytes) with `InvalidBackupArchiveException`, rejects unsupported `schemaVersion`, and detects existing ID conflicts in DB.
    - `Future<RestoreResult> restoreArchive(Uint8List zipBytes, {BackupConflictStrategy conflictStrategy = BackupConflictStrategy.cloneWithNewIds})` — defaults to `cloneWithNewIds`: generates fresh UUIDs for folders, notebooks, and pages, remaps `parentFolderId`/`folderId`/`notebookId` references cleanly inside a DB transaction, writes page JSONs under remapped paths, and keeps existing rows/files untouched. When `conflictStrategy == BackupConflictStrategy.overwrite`, explicitly replaces matching folder/notebook/page rows and page files, removes stale pages of overwritten notebooks, and runs `repository.runAssetGarbageCollection()`.

- [ ] **Step 1: Write failing tests in `test/core/storage/backup_archive_service_test.dart`**
  Assertions (covering **Review Focus #3**):
  - Single-notebook export → wipe DB/files → `restoreArchive` restores title, cover, folder chain, pages, strokes (Thai text), and referenced image/PDF assets identically.
  - Full-library export → wipe DB/files → `restoreArchive` restores all folders, nested subfolders, and notebooks identically.
  - **Zip-Slip rejection:** Zip crafted with entry `../evil.txt`, `/abs.txt`, or `C:\bad.txt` throws `InvalidBackupArchiveException` and writes zero files to disk.
  - Invalid zip bytes or unsupported `manifest.schemaVersion: 99` throws `InvalidBackupArchiveException`.
  - **Conflict inspect + default `cloneWithNewIds`:** Export notebook, modify original title/stroke locally, call `inspectArchive` → `hasConflicts == true`; call `restoreArchive` (default) → original notebook & modified stroke remain intact, a **new** notebook with distinct UUID and cloned pages/strokes is created, and zero FK violations occur.
  - **Explicit `overwrite`:** Calling `restoreArchive(..., conflictStrategy: BackupConflictStrategy.overwrite)` restores the backed-up state over the existing UUID, removes pages absent in the backup, and runs GC.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/backup_archive_service_test.dart`
  Expected: FAIL with missing import.
- [ ] **Step 3: Implement `lib/core/storage/backup_archive_service.dart` (GREEN)**
  Validate EVERY archive entry path before decoding/writing any file or mutating DB rows. Never silently overwrite on conflict.
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/core/storage/backup_archive_service_test.dart`**
  Expected: PASS with zero issues.
- [ ] **Step 5: Commit**
  `git add lib/core/storage/backup_archive_service.dart test/core/storage/backup_archive_service_test.dart`
  `git commit -m "feat: add .noteeiei.zip BackupArchiveService with Zip-Slip guard and clone/overwrite restore"`

---

### Task 5: `AutoSaveCoordinator` (500 ms Debounce + Lifecycle Flush) & Page History Commands

**Files:**
- Create: `lib/features/editor/state/auto_save_coordinator.dart`
- Modify: `lib/features/editor/history/editor_history.dart`
- Test: `test/features/editor/state/auto_save_and_page_history_test.dart`

**Interfaces:**
- Consumes: `EditorPageState`, `PageContent` (`lib/core/models/page_elements.dart`), `EditorCommand` (`lib/features/editor/history/editor_history.dart`).
- Produces:
  - `typedef SavePageFn = Future<void> Function(String notebookId, String pageId, PageContent content);`
  - `class AutoSaveCoordinator({required SavePageFn onSave, Duration debounceDuration = const Duration(milliseconds: 500), void Function(Object error, StackTrace stackTrace)? onError})`:
    - `bool get hasPendingWrites`
    - `void markDirty({required String notebookId, required String pageId, required PageContent content})` — stores latest snapshot per `(notebookId, pageId)` and restarts 500 ms debounce timer (no-op if disposed).
    - `Future<void> flushNow()` — cancels timer, snapshots and drains pending writes sequentially (catching errors into `onError` and retaining failed entries only if explicitly wanted? Keep clean: report to `onError` and rethrow or let caller observe via `onError` + return `Future<void>` that completes after all writes attempt; serialize concurrent `flushNow()` calls via an in-flight `Future` chain so writes never race out of order!).
    - `void dispose()` — cancels timer and ignores future `markDirty` calls so no timer fires post-unmount.
  - Added to `lib/features/editor/history/editor_history.dart`:
    - `class DuplicatePageCommand implements EditorCommand { const DuplicatePageCommand({required this.sourcePageId, required this.duplicatedPage}); }` — inserts `duplicatedPage` right after `sourcePageId` on `apply`; removes `duplicatedPage.pageId` on `revert`.
    - `class DeletePageCommand implements EditorCommand { const DeletePageCommand({required this.page, required this.removedIndex}); }` — removes `page.pageId` (guarding `pages.length > 1`) on `apply`; reinserts `page` at `removedIndex.clamp(0, pages.length)` on `revert`.
    - `class ReorderPagesCommand implements EditorCommand { ReorderPagesCommand({required List<String> beforeOrder, required List<String> afterOrder}); }` — reorders pages according to `afterOrder` / `beforeOrder` without mutating input lists.

- [ ] **Step 1: Write failing tests in `test/features/editor/state/auto_save_and_page_history_test.dart`**
  Assertions (covering **Review Focus #4**):
  - Calling `markDirty` 5 times within 100 ms with updated `PageContent` executes `onSave` **once** after 500 ms with the **latest** content snapshot.
  - Calling `flushNow()` immediately before 500 ms elapses writes pending changes synchronously in the awaited future and clears `hasPendingWrites`.
  - Calling `markDirty` then `dispose()` cancels timer so `onSave` is never invoked after disposal.
  - Concurrent `flushNow()` calls serialize in order without losing a newer write marked mid-flush.
  - `DuplicatePageCommand`, `DeletePageCommand` (including last-page no-op guard), and `ReorderPagesCommand` round-trip cleanly through `HistoryStack.execute` → `undo` → `redo`.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/editor/state/auto_save_and_page_history_test.dart`
  Expected: FAIL with missing class/file errors.
- [ ] **Step 3: Implement `auto_save_coordinator.dart` and extend `editor_history.dart` (GREEN)**
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/editor/state/auto_save_and_page_history_test.dart`**
  Expected: PASS with zero issues.
- [ ] **Step 5: Commit**
  `git add lib/features/editor/state/auto_save_coordinator.dart lib/features/editor/history/editor_history.dart test/features/editor/state/auto_save_and_page_history_test.dart`
  `git commit -m "feat: add 500ms AutoSaveCoordinator and page management history commands"`

---

### Task 6: Persistent `EditorController` & `EditorScreen` Integration

**Files:**
- Modify: `lib/features/editor/state/editor_controller.dart`
- Modify: `lib/features/editor/presentation/editor_toolbar.dart`
- Modify: `lib/features/editor/presentation/editor_screen.dart`
- Test: `test/features/editor/presentation/editor_persistence_integration_test.dart`

**Interfaces:**
- Consumes: `LibraryRepository` (Task 3), `AutoSaveCoordinator` (Task 5), `PageOverview` hooks (wired in Task 7), `BackupArchiveService` (Task 4).
- Produces (backward-compatible extensions — all existing M1 tests stay green!):
  - Added fields on `EditorSessionState`: `String? notebookId`, `String notebookTitle` (default `'NoteEiei'`), `bool hasPdfPages` (default `false`), `bool isSaving` (default `false`), `String? lastSaveError`.
  - Added methods on `EditorController`:
    - `void loadNotebook(NotebookDocument document, {required AutoSaveCoordinator autoSave})` (replaces current pages/title/`notebookId`/`hasPdfPages`, resets history stack, keeps existing default in-memory `build()` untouched so M1 tests work without SQLite).
    - `Future<void> flushPendingSaves()`
    - `Future<void> insertPageAfter({required int afterIndex, required PaperTemplate template, PageSizePt? sizePt})`
    - `Future<void> duplicatePage(String pageId)`
    - `Future<void> deletePage(String pageId)` (no-op / returns safely if `pages.length <= 1`)
    - `Future<void> reorderPages(List<String> orderedPageIds)`
  - Added optional callbacks on `EditorTopNavBar`: `VoidCallback? onBackToLibrary`, `VoidCallback? onOpenPageOverview`, `VoidCallback? onExportBackup`, `bool hasPdfPages = false`, `bool isSaving = false`.
  - Added optional constructor params on `EditorScreen`: `String? notebookId`, `VoidCallback? onBackToLibrary`, `Future<void> Function(String notebookId)? onExportNotebook`.
  - `EditorScreen` registers `AppLifecycleListener(onPause: ..., onInactive: ..., onDetach: ...)` calling `flushPendingSaves()`. On Back button tap, awaits `flushPendingSaves()` before invoking `onBackToLibrary`.

- [ ] **Step 1: Write failing tests in `test/features/editor/presentation/editor_persistence_integration_test.dart`**
  Assertions (covering **Review Focus #4**):
  - Open a real persisted notebook (in-memory Drift + temp dir `PageContentStore`), commit a stroke via `EditorController` → verify debounced write persists after 500 ms → reopen notebook into a fresh `ProviderContainer` → stroke is restored identically.
  - Commit a stroke and trigger `AppLifecycleState.paused` (and `inactive`) → stroke is flushed to disk immediately without waiting 500 ms.
  - Commit a stroke and tap Back button in `EditorTopNavBar` → `flushPendingSaves()` finishes before `onBackToLibrary` fires, and disk contains the stroke.
  - `undo()` and `redo()` on a persisted notebook mark the affected page dirty so the undone/redone state persists on flush.
  - All existing `editor_screen_test.dart` tests continue passing unchanged.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/editor/presentation/editor_persistence_integration_test.dart`
  Expected: FAIL (new fields/methods/callbacks missing).
- [ ] **Step 3: Update `editor_controller.dart`, `editor_toolbar.dart`, and `editor_screen.dart` (GREEN)**
  Ensure `EditorTopNavBar` keeps `>= 44×44pt` hit targets, vector icons only, zero hardcoded hexes, and clean `SafeArea` layout on both iPad Landscape (`1024×768`) and narrow widths.
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test`**
  Expected: `No issues found!` and ALL tests (existing 106 + new tests) pass.
- [ ] **Step 5: Commit**
  `git add lib/features/editor/ test/features/editor/presentation/editor_persistence_integration_test.dart`
  `git commit -m "feat: integrate debounced auto-save, lifecycle flush, and notebook persistence into editor"`

---

### Task 7: Page Overview Modal (`lib/features/editor/pages/page_overview_modal.dart`)

**Files:**
- Create: `lib/features/editor/pages/page_overview_modal.dart`
- Modify: `lib/features/editor/presentation/editor_screen.dart`
- Test: `test/features/editor/pages/page_overview_modal_test.dart`

**Interfaces:**
- Consumes: `EditorPageState`, `PaperTemplate`, `PageSizePt`, `CommittedPageRenderer` (Task 6 Plan 1), `NoteEieiColors`, `EditorController` page mutation methods (Task 6).
- Produces:
  - `class PageOverviewModal extends StatelessWidget` (with `static Future<int?> show(BuildContext context, ...)` returning the page index the user tapped to jump to, or reading/mutating via callbacks):
    - Responsive thumbnail grid displaying every page (`TemplatePaperRenderer` / `CommittedPageRenderer` scaled preview) with 1-based page number badge.
    - Controls per page (`>= 44×44pt` targets, vector icons, `Semantics`/`tooltip`):
      - **Insert After** (`+`): opens light-tone template picker (`blank`, `ruled`, `grid`, `dotted`) and inserts right after that page.
      - **Duplicate**: duplicates page (including strokes) right after it.
      - **Delete**: **disabled** when `pages.length <= 1`; shows confirmation dialog before deleting on multi-page notebooks.
      - **Reorder**: supports drag-and-drop (`LongPressDraggable` + `DragTarget` or `Reorderable`) AND accessible **Move Earlier / Move Later** icon buttons (for keyboard/accessibility compliance per `pro-rules.md`).
    - Tapping a page thumbnail selects/jumps to that page and closes the modal.

- [ ] **Step 1: Write failing tests in `test/features/editor/pages/page_overview_modal_test.dart`**
  Assertions (covering **Review Focus #5**):
  - Opening modal renders thumbnails & page numbers `1`, `2`, `3` with `>= 44×44pt` action controls and zero emojis.
  - On a 1-page notebook, the Delete button is disabled (`onPressed == null` / disabled semantics).
  - Tapping Insert After on page 1 and picking `PaperTemplate.grid` inserts a grid page at index 1 (page 2).
  - Tapping Duplicate on page 1 creates a copy with identical strokes at index 1.
  - Tapping Move Later on page 1 swaps pages 1 and 2 via `onReorder`.
  - Tapping Delete on a 2-page notebook asks confirmation; cancelling keeps 2 pages, confirming deletes down to 1 page.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/editor/pages/page_overview_modal_test.dart`
  Expected: FAIL (missing file).
- [ ] **Step 3: Implement `page_overview_modal.dart` and wire button into `editor_screen.dart` (GREEN)**
  Pass `colors.paperBase` and `colors.paperRuleLine` into thumbnail painter so thumbnails match Light/Dark themes. Use `NoteEieiColors` only (no raw hexes).
- [ ] **Step 4: Run `flutter analyze` and `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/editor/pages/page_overview_modal_test.dart`**
  Expected: PASS with zero issues.
- [ ] **Step 5: Commit**
  `git add lib/features/editor/pages/page_overview_modal.dart lib/features/editor/presentation/editor_screen.dart test/features/editor/pages/page_overview_modal_test.dart`
  `git commit -m "feat: add Page Overview modal with thumbnails, insert, duplicate, delete, and reorder"`

---

### Task 8: Split-Workspace Library Screen UI, Backup/Restore Dialogs & App Root Wiring

**Files:**
- Create: `lib/core/storage/storage_providers.dart`
- Create: `lib/features/library/state/library_controller.dart`
- Create: `lib/features/library/presentation/library_sidebar.dart`
- Create: `lib/features/library/presentation/notebook_dialogs.dart`
- Create: `lib/features/library/presentation/library_screen.dart`
- Modify: `lib/features/editor/state/editor_controller.dart` (sync `ThemeMode` with `appThemeModeProvider`)
- Modify: `lib/main.dart`
- Test: `test/features/library/presentation/library_screen_test.dart`

**Interfaces:**
- Consumes: `AppDatabase`, `PageContentStore`, `AssetStore`, `LibraryRepository`, `BackupArchiveService`, `NoteEieiColors`, `AppTheme`, `EditorScreen`.
- Produces:
  - `storage_providers.dart`:
    - `appDocumentsDirectoryProvider` (`FutureProvider<Directory>`)
    - `appDatabaseProvider` (`Provider<AppDatabase>`)
    - `libraryRepositoryProvider` (`Provider<LibraryRepository>`)
    - `backupArchiveServiceProvider` (`Provider<BackupArchiveService>`)
    - `appThemeModeProvider` (`NotifierProvider<AppThemeModeNotifier, ThemeMode>`)
  - `enum LibraryViewMode { grid, list }`
  - `class LibraryState` (`folders`, `notebooks`, `selectedFolderId` [null = All Notes], `viewMode`, `isBusy`, `errorMessage`).
  - `class LibraryController extends AsyncNotifier<LibraryState>` with: `refresh`, `selectFolder`, `toggleViewMode`, `createFolder`, `renameFolder`, `moveFolder`, `deleteFolder`, `createNotebook`, `renameNotebook`, `moveNotebook`, `deleteNotebook`, `exportNotebookBackup`, `exportFullLibraryBackup`, `inspectBackupBytes`, `restoreBackupBytes`.
  - `class LibrarySidebar extends StatelessWidget` (`232 pt` wide on split layout, reusable in `Drawer` on narrow widths; vector NoteEiei logo mark, `All Notes`, indented hierarchical folders with add/rename/delete menu, bottom **`.noteeiei.zip` Backup & Restore card** reminding about 7-day Sideloadly expiry).
  - `notebook_dialogs.dart`:
    - `CreateNotebookDialog` (title, folder dropdown, cover color selector from `MASTER.md` 6-color palette `['#0D9488', '#C2410C', '#4D7C0F', '#475569', '#0F766E', '#6366F1']`, page size A4/Letter/A5 Portrait/Landscape, light-tone template picker).
    - `FolderDialog` (create/rename), `MoveToFolderDialog`, `ConfirmDeleteDialog`.
    - `RestoreConflictDialog` (shows counts from `BackupInspection`; **default selected action = `Clone as Copy`** [`BackupConflictStrategy.cloneWithNewIds`], explicit secondary warning button/choice for `Overwrite Existing` [`BackupConflictStrategy.overwrite`]).
  - `class LibraryScreen extends ConsumerStatefulWidget` (Split Workspace at width `>= 720`, `Drawer` below `720`; header with folder title, notebook count, Grid/List toggle, ThemeMode toggle, `Import PDF` button showing friendly `'PDF import will be enabled in Milestone 3'` snackbar/dialog, and `+ New Notebook` primary CTA; Minimal Vector Notebook Covers with `PDF` badge; per-notebook menu for Rename / Move / Export `.noteeiei.zip` / Delete; tapping notebook navigates to `EditorScreen(notebookId: nb.id, onBackToLibrary: ...)` and refreshes library on return).
  - `lib/main.dart`: watches `appThemeModeProvider`, renders `home: const LibraryScreen()`, keeping `'NoteEiei'` visible **immediately even during async DB loading** (so `test/app_smoke_test.dart` passes cleanly without needing a live SQLite DLL override!). Also note `appThemeModeProvider` should be synced with `EditorController.cycleThemeMode()` / `setThemeMode()` so M1 widget tests remain green.

- [ ] **Step 1: Write failing tests in `test/features/library/presentation/library_screen_test.dart`**
  Assertions:
  - Boots into `LibraryScreen` with `'NoteEiei'` branding, `All Notes`, `.noteeiei.zip` Backup card, `+ New Notebook`, and `Import PDF` button; all interactive buttons `>= 44×44pt`; zero emojis.
  - Narrow viewport (`< 720 pt`, e.g. `500 × 800`) collapses sidebar into a `Drawer` without overflow; iPad landscape (`1024 × 768`) renders Split Workspace sidebar (`232 pt`).
  - Create folder → appears in sidebar; create notebook via dialog (choosing A5 Portrait + Grid + `#C2410C` cover) → appears in grid/list → toggle Grid/List view cleanly.
  - End-to-end flow: tap notebook → opens `EditorScreen` → draw stroke → tap Back → returns to `LibraryScreen` → reopen notebook → stroke is still present.
  - `RestoreConflictDialog` defaults to `BackupConflictStrategy.cloneWithNewIds` and returns `overwrite` only when explicitly selected.
  - Light/Dark theme switch updates `LibraryScreen` surfaces (`surface #FFFDF9` vs `#141519`, `desk #E6E0D3` vs `#0B0C10`).
  - `test/app_smoke_test.dart` continues passing unchanged.
- [ ] **Step 2: Run test to verify it fails (RED)**
  Run: `D:\FLUTTE~1\flutter\bin\flutter.bat test test/features/library/presentation/library_screen_test.dart`
  Expected: FAIL with missing imports.
- [ ] **Step 3: Implement `storage_providers.dart`, `library_controller.dart`, `library_sidebar.dart`, `notebook_dialogs.dart`, `library_screen.dart`, sync `appThemeModeProvider` in `editor_controller.dart`, and wire `lib/main.dart` (GREEN)**
  Use `file_picker` for choosing export save path / `.noteeiei.zip` file on user tap, wrapped behind injectable callbacks in `LibraryScreen` so widget tests never hit native OS file dialogs.
- [ ] **Step 4: Run full analyzer & full test suite**
  Run:
  ```powershell
  flutter analyze
  D:\FLUTTE~1\flutter\bin\flutter.bat test
  ```
  Expected: `No issues found!` and `All tests passed!`.
- [ ] **Step 5: Commit**
  `git add lib/ test/`
  `git commit -m "feat: add Split-Workspace LibraryScreen, backup dialogs, and root persistence wiring"`

---

## Post-Plan Manual Smoke Check (End of Milestone 2)

1. Verify `app_database.g.dart` is committed and `codemagic.yaml` builds **`NoteEiei-unsigned.ipa`** cleanly on `mac_mini_m2`.
2. Install on physical iPad via Sideloadly (or run `flutter run -d windows` once VS C++ Desktop workload is installed).
3. Test real persistence: create folder + notebook → write with Apple Pencil → insert/duplicate/reorder pages in Page Overview → force-close app → reopen → verify all pages and strokes remain intact.
4. Test `.noteeiei.zip` safety: export Full Library Backup → delete notebook → restore backup → confirm notebook returns cleanly (and test re-importing while existing to verify **Clone as Copy** default!).
