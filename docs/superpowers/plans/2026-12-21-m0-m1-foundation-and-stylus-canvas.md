# NoteEiei Milestone 0–1 (Foundation, iPad CI & Core Stylus Canvas) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Scaffold the Flutter (`windows`, `ios`) repository with a Public GitHub Actions unsigned `.ipa` CI workflow and build the complete Milestone 1 high-FPS 2-layer stylus canvas engine (Fountain/Ballpoint/Highlighter/Stroke+Partial Eraser, Adaptive Pressure, Palm Rejection, Undo/Redo, 50–500% Zoom/Pan, Template papers) running locally on Windows Desktop and testable on a physical iPad via Sideloadly.

**Architecture:** Feature-first Flutter architecture using `flutter_riverpod` for state, page-local logical PDF-point coordinates (`1 pt = 1/72 inch`), a two-layer per-page canvas (cached static `ui.Image` + lightweight 60–120fps active stroke `CustomPainter`) with `[visible ± 1]` page virtualization and explicit `ui.Image.dispose()`, raw `Listener` pointer routing for hardware-level Apple Pencil palm rejection, and a command-pattern undo/redo stack.

**Tech Stack:** Flutter 3.47.8 (stable), Dart 3.13.7, `flutter_riverpod: ^2.6.1`, `uuid: ^4.5.1`, `path_provider: ^2.1.5`, GitHub Actions (`macos-latest` unsigned `.ipa` build).

**Spec:** `docs/superpowers/specs/2026-12-21-ipad-goodnotes-flutter-design.md`  
**Design System:** `design-system/noteeiei/MASTER.md`

**Scope Note (Subsystem Split):** Per the `writing-plans` Scope Check, the full 6-milestone design document is divided into sequential, independently working subsystem plans:
- **Plan 1 (This Plan): Milestone 0 + Milestone 1** — Project Setup, iPad CI Smoke Test & Core Stylus Canvas
- **Plan 2 (Next): Milestone 2** — Library Screen, Drift SQLite, Multi-Page Persistence & `.noteeiei.zip` Backup/Restore
- **Plan 3: Milestone 3** — `pdfrx` PDF Import & Flattened PDF Export (with 300 DPI Flutter Thai/Emoji Text Box rasterization)
- **Plan 4: Milestone 4** — Power Tools (Lasso, Hold-to-Shape, Text Box, Insert Image)
- **Plan 5: Milestone 5** — iPad Performance Benchmarking & Portfolio Polish

## Global Constraints

- Flutter `3.47.8` (stable), Dart `3.13.7`, Windows 11 host (`Visual Studio Build Tools 2026` `"Desktop development with C++"` workload — `MSVC C++ x64/x86 build tools`, `C++ CMake tools for Windows`, `Windows 10/11 SDK` — required before `flutter run -d windows`).
- Target platforms in v1: `windows` and `ios` (`iPadOS 15.0+`) only — no Flutter Web target.
- Public GitHub repo with `.github/workflows/ios-unsigned-ipa.yml` on `macos-latest` producing `NoteEiei-unsigned.ipa`.
- Logical page coordinate unit: PDF points (`1 pt = 1/72 inch`; A4 Portrait = `595.28 × 841.89 pt`, A4 Landscape = `841.89 × 595.28 pt`, Letter Portrait = `612.0 × 792.0 pt`).
- Adaptive Pressure Input: use hardware `pressure` for Apple Pencil 1st/2nd/Pro, automatically fall back to velocity-based width for Apple Pencil (USB-C) and Windows mouse; always capture `tilt` and `orientation` in stroke JSON (`schemaVersion: 1`), without rendering tilt calligraphy in v1.
- Highlighter rendered in a dedicated layer underneath opaque ink using `BlendMode.multiply` and flat/square cap on light-tone templates (`blank`, `ruled`, `grid`, `dotted`) — no dark templates in v1.
- Eraser supports `stroke` (default) and `partial` (true vector polyline splitting — NEVER white paint); both modes delete intersected `ShapeElement`s whole.
- Undo/Redo command history >= 50 steps (`maxDepth = 100`).
- Zoom clamped to `50% – 500%` (`0.5 – 5.0`), vertical continuous scroll, single open notebook.
- Virtualized page cache keeps `[visiblePages ± 1]` and explicitly calls `ui.Image.dispose()` on eviction/invalidation.
- iPadOS default `"Stylus Only"` palm rejection (`PointerDeviceKind.stylus` / `invertedStylus` draws; `touch` pans/zooms only) with `"Draw with Finger"` toggle; Windows mouse left-drag draws, `Space + Left-drag` / middle-drag pans, `Mouse Wheel` scrolls, `Ctrl + Mouse Wheel` zooms.
- Performance target: minimum `60 fps` on standard iPads and automatic `120 fps` on ProMotion displays, within a safe RAM budget for ~4 GB RAM iPads.
- Visual System (`design-system/noteeiei/MASTER.md`): Light Mode = Warm Paper Studio (`surface #FFFDF9`, `desk #E6E0D3`, `primary #0D9488`, `accent #C2410C`, `paper #FFFEFA`); Dark Mode = Slate Dark Studio + Brand Teal (`surface #141519`, `desk #0B0C10`, `primary #2DD4BF`, `accent #FB923C`, `paper #FFFFFF`); Editor uses Minimal Top Nav Bar + Floating Pill Toolbar (dockable `top` / `left` / `right`) + Focus Mode; all interactive buttons enforce `>= 44×44pt` touch targets with crisp vector icons (zero emojis).

## Review Focus

1. **Apple Pencil (USB-C) constant pressure (`pressure == 1.0` / `pressureMin == pressureMax`) & zero-delta timestamps (`dt == 0`)** → `AdaptivePressureResolver` must fall back to velocity without `NaN`/division-by-zero and produce visible variable width (pinned in Task 3).
2. **Single-point stylus tap (dot) & mid-stroke `PointerCancelEvent` (iPadOS edge swipe / rejected palm)** → single tap renders a visible dot without ribbon crash; `PointerCancelEvent` discards active stroke cleanly without committing stray ink or polluting Undo history (pinned in Tasks 3 & 8).
3. **Partial Eraser slicing a stroke multiple times, at endpoints, or into degenerate `< 2`-point stubs, plus hitting `ShapeElement`s** → splits polylines into clean non-empty sub-strokes preserving style/pressure/tilt with fresh IDs, never mutates input lists, and deletes whole `ShapeElement`s (pinned in Task 4).
4. **Highlighter layer blending (`BlendMode.multiply`) & non-destructive overlap** → highlighter draws in its own multiply `saveLayer` beneath opaque ink so underlying template lines and pen ink remain crisp (pinned in Task 6).
5. **Rapid scrolling/zooming across 20+ pages & out-of-bounds pinch scale (`0.1`, `10.0`, `NaN`)** → scale clamps strictly to `[0.5, 5.0]` without invalid transforms, `[visible ± 1]` eviction calls `ui.Image.dispose()` on every evicted page, and painting never accesses a disposed `ui.Image` (pinned in Tasks 6 & 7).

## File Structure

- `.github/workflows/ios-unsigned-ipa.yml` — Public repo CI workflow running `flutter test`, `flutter build ios --release --no-codesign`, packaging `Payload/Runner.app` into `NoteEiei-unsigned.ipa`, and uploading the artifact.
- `pubspec.yaml` — Flutter package manifest (`flutter_riverpod`, `uuid`, `path_provider`).
- `ios/Runner.xcodeproj/project.pbxproj` — iOS deployment target set to `IPHONEOS_DEPLOYMENT_TARGET = 15.0;` (`ios/Podfile` updated only if generated).
- `lib/main.dart` — App entry point wrapping `MaterialApp` in `ProviderScope` with `AppTheme` and `EditorScreen`.
- `lib/core/geometry/page_coordinate_transform.dart` — `PageSizePt` constants and bidirectional screen↔page-local PDF-point coordinate transforms.
- `lib/core/models/page_elements.dart` — Immutable models (`PaperTemplate`, `ToolType`, `EraserMode`, `PenKind`, `ShapeKind`, `StrokePoint`, `Stroke`, `ShapeElement`, `TextElement`, `ImageElement`, `PageContent` with `schemaVersion: 1`, `EditorPageState`).
- `lib/core/theme/app_theme.dart` — `NoteEieiColors extends ThemeExtension<NoteEieiColors>` + `AppTheme.light()` (Warm Paper Studio) & `AppTheme.dark()` (Slate Dark Studio + Brand Teal `#2DD4BF`).
- `lib/features/editor/ink/adaptive_pressure_resolver.dart` — Hardware pressure vs velocity fallback resolver with `dt == 0` guard and USB-C constant-pressure detection.
- `lib/features/editor/ink/stroke_geometry.dart` — Midpoint quadratic Bezier smoothing, Ballpoint path, variable-width Fountain ribbon polygon outline, and flat-cap Highlighter path.
- `lib/features/editor/tools/eraser_engine.dart` — Pure-function `stroke` eraser and true vector polyline-splitting `partial` eraser (plus whole-shape deletion).
- `lib/features/editor/history/editor_history.dart` — Command-pattern `EditorCommand` implementations and bounded `HistoryStack` (`maxDepth = 100`).
- `lib/features/editor/canvas/template_paper_painter.dart` — Vector renderer for `blank`, `ruled`, `grid`, and `dotted` light-tone paper templates.
- `lib/features/editor/canvas/committed_page_cache.dart` — `CommittedPageRenderer` (layered template → multiply highlighter → opaque ink/shapes) and `PageCacheManager` enforcing `[visible ± 1]` retention with explicit `ui.Image.dispose()`.
- `lib/features/editor/canvas/active_stroke_painter.dart` — Lightweight 60–120fps `CustomPainter` rendering only the active in-progress stroke.
- `lib/features/editor/canvas/input_policy.dart` — Stateless pointer classifier for iPadOS `"Stylus Only"` / `"Draw with Finger"` palm rejection and Windows mouse/keyboard ergonomics.
- `lib/features/editor/canvas/viewport_controller.dart` — Clamped zoom (`0.5–5.0`), pan/vertical scroll state, and `[visible ± 1]` page buffer index computation.
- `lib/features/editor/state/editor_controller.dart` — Riverpod `Notifier` (`EditorController`) managing pages, active stroke lifecycle, tools, presets, eraser, undo/redo, and palm rejection toggle.
- `lib/features/editor/presentation/editor_toolbar.dart` — Minimal Top Navigation Bar, Floating Pill Toolbar (dockable `top`/`left`/`right`, horizontal/vertical orientation, dock-aware Eraser popover, 44×44pt hit targets), Focus Mode restore pill, and Bottom-Right Zoom & Page pill.
- `lib/features/editor/presentation/editor_screen.dart` — Scrollable virtualized multi-page workspace wired to raw `Listener`, `CanvasViewportController`, `PageCacheManager`, and `ActiveStrokePainter`.
- `test/app_smoke_test.dart` — Smoke test confirming app boots inside `ProviderScope`.
- `test/core/models_and_coordinates_test.dart` — Unit tests for Task 2.
- `test/features/editor/ink/ink_geometry_test.dart` — Unit tests for Task 3.
- `test/features/editor/tools/eraser_engine_test.dart` — Unit tests for Task 4.
- `test/features/editor/history/editor_history_test.dart` — Unit tests for Task 5.
- `test/features/editor/canvas/page_cache_and_renderer_test.dart` — Unit/canvas tests for Task 6.
- `test/features/editor/canvas/input_and_viewport_test.dart` — Unit tests for Task 7.
- `test/features/editor/presentation/editor_screen_test.dart` — Controller & widget integration tests for Task 8.

---

### Task 1: Project Scaffold, Dependencies & iOS Unsigned IPA CI Workflow (Milestone 0)

**Files:**
- Create: `.github/workflows/ios-unsigned-ipa.yml`
- Create: `test/app_smoke_test.dart`
- Modify: `pubspec.yaml`
- Modify: `ios/Runner.xcodeproj/project.pbxproj` (`ios/Podfile` if present)
- Modify: `lib/main.dart`

**Interfaces:**
- Consumes: Host Flutter `3.47.8` & Git `2.54.0`.
- Produces: Runnable Flutter project (`windows`, `ios`), `NoteEieiApp` root widget in `lib/main.dart`, and unsigned `.ipa` CI workflow emitting artifact `NoteEiei-unsigned.ipa`.

- [ ] **Step 1: Verify prerequisite status & scaffold Flutter project (preserving `docs/`)**

Run: `flutter doctor`
Check: If Visual Studio `"Desktop development with C++"` workload is still missing, record that `flutter run -d windows` requires installing it via Visual Studio Installer before visual desktop verification; `flutter test` and iOS CI work immediately.

Run:
```powershell
git init
flutter create --platforms=windows,ios --org=com.noteeiei --project-name=noteeiei .
```
Expected: `windows/`, `ios/`, `lib/main.dart`, `pubspec.yaml`, `.gitignore` created while `docs/` remains untouched.

- [ ] **Step 2: Add dependencies to `pubspec.yaml` and set iOS deployment target**

Run:
```powershell
flutter pub add flutter_riverpod:^2.6.1 uuid:^4.5.1 path_provider:^2.1.5
```
Edit `ios/Runner.xcodeproj/project.pbxproj` to set `IPHONEOS_DEPLOYMENT_TARGET = 15.0;` for all build configurations (Debug, Release, Profile). If `ios/Podfile` exists after `flutter pub add`, uncomment/set `platform :ios, '15.0'`; otherwise do not hand-create an empty Podfile (CocoaPods/Flutter generates it when native iOS plugins are added in Plan 2/3 on macOS).

- [ ] **Step 3: Create `.github/workflows/ios-unsigned-ipa.yml`**

Workflow triggers on `push` to `main` and `workflow_dispatch`, runs on `macos-latest`:
1. `actions/checkout@v4`
2. `subosito/flutter-action@v2` with `flutter-version: '3.47.8'`, `channel: 'stable'`, `cache: true`
3. `flutter pub get`
4. `flutter test`
5. `flutter build ios --release --no-codesign`
6. Shell step packing `build/ios/iphoneos/Runner.app` into `Payload/Runner.app` and zipping to `NoteEiei-unsigned.ipa`
7. `actions/upload-artifact@v4` with `name: NoteEiei-unsigned.ipa` and `path: NoteEiei-unsigned.ipa`

- [ ] **Step 4: Write failing smoke test `test/app_smoke_test.dart`**

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/main.dart';

void main() {
  testWidgets('NoteEieiApp renders title in ProviderScope', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: NoteEieiApp()));
    expect(find.text('NoteEiei'), findsOneWidget);
  });
}
```

- [ ] **Step 5: Run smoke test to verify it fails**

Run: `flutter test test/app_smoke_test.dart`
Expected: FAIL because `NoteEieiApp` is not defined in `lib/main.dart`.

- [ ] **Step 6: Implement minimal `NoteEieiApp` in `lib/main.dart`**

Replace default counter app with `class NoteEieiApp extends StatelessWidget` rendering a `MaterialApp(title: 'NoteEiei', home: Scaffold(appBar: AppBar(title: Text('NoteEiei')), body: SizedBox.expand()))`.

- [ ] **Step 7: Verify smoke test and CI YAML syntax**

Run:
```powershell
flutter test test/app_smoke_test.dart
python -c "import yaml; yaml.safe_load(open('.github/workflows/ios-unsigned-ipa.yml', encoding='utf-8')); print('YAML OK')"
```
Expected: `All tests passed!` and `YAML OK` (if Python is unavailable, validate workflow indentation manually with `Get-Content`).

- [ ] **Step 8: Commit**

```powershell
git add .github/workflows/ios-unsigned-ipa.yml pubspec.yaml pubspec.lock lib/main.dart test/app_smoke_test.dart ios/ windows/ .gitignore docs/
git commit -m "chore: scaffold Flutter windows/ios project and unsigned IPA CI"
```

---

### Task 2: Logical PDF-Point Coordinate System & Core Page Data Models

**Files:**
- Create: `lib/core/geometry/page_coordinate_transform.dart`
- Create: `lib/core/models/page_elements.dart`
- Test: `test/core/models_and_coordinates_test.dart`

**Interfaces:**
- Consumes: `dart:ui` (`Offset`, `Rect`, `Size`), `dart:math`.
- Produces:
  - `class PageSizePt` with `const PageSizePt(double width, double height)`, static constants `a4Portrait = PageSizePt(595.28, 841.89)`, `a4Landscape = PageSizePt(841.89, 595.28)`, `letterPortrait = PageSizePt(612.0, 792.0)`, `Size get toSize`.
  - `class PageCoordinateTransform` with `const PageCoordinateTransform({required PageSizePt pageSize, required double scale, Offset pageOriginPx = Offset.zero})`, `Offset screenToPage(Offset screenPoint)`, `Offset pageToScreen(Offset pagePoint)`, `Rect pageRectToScreen(Rect pageRect)`, `bool isInsidePage(Offset pagePoint)`.
  - Enums: `PaperTemplate { blank, ruled, grid, dotted }`, `ToolType { pen, highlighter, eraser, lasso, textBox, image }`, `PenKind { fountain, ballpoint }`, `EraserMode { stroke, partial }`, `ShapeKind { line, rectangle, ellipse, triangle }`.
  - `class StrokePoint { final double x, y, pressure, tilt, orientation; final int timestampMs; }` with `Offset get offset`, `toJson()`, `fromJson(Map<String, dynamic>)`.
  - `class Stroke { final String id; final ToolType toolType; final PenKind? penKind; final int colorArgb; final double baseWidthPt; final List<StrokePoint> points; }` with `Rect get boundingBox`, `Stroke copyWith(...)`, `toJson()`, `fromJson(...)`.
  - `class ShapeElement { final String id; final ShapeKind kind; final int colorArgb; final double strokeWidthPt; final bool isHighlighter; final Offset start, end; }` with `Rect get boundingBox`, `toJson()`, `fromJson(...)`.
  - `class TextElement { final String id; final String text; final double x, y, widthPt, fontSizePt; final int colorArgb; final bool isBold, isItalic; final String textAlign; }` with `toJson()`, `fromJson(...)`.
  - `class ImageElement { final String id, assetId; final double x, y, widthPt, heightPt, rotationRad; }` with `toJson()`, `fromJson(...)`.
  - `class PageContent { static const int currentSchemaVersion = 1; final int schemaVersion; final List<Stroke> strokes; final List<ShapeElement> shapes; final List<TextElement> textBoxes; final List<ImageElement> images; }` with `PageContent.empty()`, `copyWith(...)`, `toJson()`, `fromJson(...)`.
  - `class EditorPageState { final String pageId; final PageSizePt sizePt; final PaperTemplate template; final PageContent content; final int contentRevision; }` with `copyWith(...)`.

- [ ] **Step 1: Write failing tests in `test/core/models_and_coordinates_test.dart`**

Assertions to cover:
- `screenToPage` and `pageToScreen` round-trip within `1e-6` at scales `0.5`, `1.0`, `5.0` with non-zero `pageOriginPx`.
- `isInsidePage` returns `true` for `(0, 0)` and `(595.28, 841.89)`, `false` for `(-0.1, 10)` and `(595.3, 10)`.
- `PageContent.toJson()` emits `'schemaVersion': 1`, and `PageContent.fromJson()` round-trips `StrokePoint` (`pressure`, `tilt`, `orientation`, `timestampMs`), `Stroke`, `ShapeElement`, `TextElement` (with Thai text `'สวัสดีครับ ข้อความทดสอบ'`), and `ImageElement` with exact field equality.
- `Stroke.boundingBox` returns `Rect.zero` for empty points and tight min/max rect padded by `baseWidthPt / 2` for multi-point strokes.
- `PageContent` uses unmodifiable lists so callers cannot silently mutate snapshots.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/models_and_coordinates_test.dart`
Expected: FAIL with missing target URI imports.

- [ ] **Step 3: Implement `lib/core/geometry/page_coordinate_transform.dart` and `lib/core/models/page_elements.dart`**

Follow the exact class names, fields, JSON keys, and constants in **Interfaces**. Wrap list fields in `List.unmodifiable(...)` inside constructors.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/core/models_and_coordinates_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/core/geometry/page_coordinate_transform.dart lib/core/models/page_elements.dart test/core/models_and_coordinates_test.dart
git commit -m "feat: add PDF-point coordinate transform and page element models"
```

---

### Task 3: Adaptive Pressure Resolver & Ink Geometry Engine

**Files:**
- Create: `lib/features/editor/ink/adaptive_pressure_resolver.dart`
- Create: `lib/features/editor/ink/stroke_geometry.dart`
- Test: `test/features/editor/ink/ink_geometry_test.dart`

**Interfaces:**
- Consumes: `Stroke`, `StrokePoint`, `PenKind`, `ToolType` from `lib/core/models/page_elements.dart`; `dart:ui` (`Offset`, `Path`, `PointerDeviceKind`).
- Produces:
  - `class AdaptivePressureResolver` with:
    - `static bool isVaryingHardwarePressure({required PointerDeviceKind kind, required double pressure, required double pressureMin, required double pressureMax})` — returns `false` for mouse/touch or when `pressureMax <= pressureMin`; returns `true` only for `stylus`/`invertedStylus` with a real hardware range (`pressureMax - pressureMin > 0.01`).
    - `double resolveNormalizedPressure({required PointerDeviceKind kind, required double rawPressure, required double pressureMin, required double pressureMax, required Offset? previousPoint, required Offset currentPoint, required int dtMs, double? previousResolvedPressure})` — returns value clamped to `[0.18, 1.0]`. Uses normalized hardware pressure when available; otherwise computes velocity fallback (slower = thicker, faster = thinner, exponential smoothing with `previousResolvedPressure`). If `dtMs <= 0` or `previousPoint == null`, returns `previousResolvedPressure ?? 0.55` without dividing by zero or emitting `NaN`.
  - `class StrokeGeometry` with:
    - `static List<Offset> smoothMidpoints(List<StrokePoint> points)`
    - `static Path buildBallpointPath(List<StrokePoint> points)`
    - `static Path buildHighlighterPath(List<StrokePoint> points)`
    - `static Path buildFountainOutlinePath(List<StrokePoint> points, double baseWidthPt)` — builds a closed variable-width ribbon polygon using perpendicular normals scaled by `pressure` (tapered lightly at start/end), returning a filled circle path of radius `max(baseWidthPt * 0.5 * p, 0.5)` for a 1-point tap and an empty `Path()` for 0 points.

- [ ] **Step 1: Write failing tests in `test/features/editor/ink/ink_geometry_test.dart`**

Assertions to cover (including **Review Focus #1 & #2**):
- **USB-C Apple Pencil fallback:** With `kind: PointerDeviceKind.stylus`, `rawPressure: 1.0`, `pressureMin: 1.0`, `pressureMax: 1.0`, slow movement (`2 pt` in `50 ms`) resolves to strictly larger width than fast movement (`60 pt` in `16 ms`).
- **Zero-delta timestamp guard:** `dtMs: 0` and `dtMs: -5` return finite value in `[0.18, 1.0]` (`isNaN == false`, `isFinite == true`).
- **Hardware pressure:** With `pressureMin: 0.0`, `pressureMax: 1.0`, `rawPressure: 0.9` > `rawPressure: 0.25`.
- **Empty & single-point dot:** `buildFountainOutlinePath([], 3.0)`, `buildBallpointPath([])`, `buildHighlighterPath([])` produce empty bounds (`Rect.zero`); 1-point input produces non-empty closed bounds centered on that point without throwing.
- **Fountain pressure widening:** Horizontal stroke with pressure `0.95` yields taller bounding box height than identical stroke with pressure `0.25`.
- **Smoothing:** 4-point L-shaped stroke produces smoothed midpoint samples starting at the first point and ending at the last point.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/ink/ink_geometry_test.dart`
Expected: FAIL with missing target imports.

- [ ] **Step 3: Implement `adaptive_pressure_resolver.dart` and `stroke_geometry.dart`**

Keep both classes pure Dart + `dart:ui` (zero widget dependencies). Ensure ribbon normal computation skips duplicate zero-length segments cleanly using fallback unit normal.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/features/editor/ink/ink_geometry_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/features/editor/ink/ test/features/editor/ink/ink_geometry_test.dart
git commit -m "feat: add adaptive pressure resolver and ink geometry engine"
```

---

### Task 4: Eraser Engine (Stroke Eraser & True Vector Partial/Split Eraser)

**Files:**
- Create: `lib/features/editor/tools/eraser_engine.dart`
- Test: `test/features/editor/tools/eraser_engine_test.dart`

**Interfaces:**
- Consumes: `EraserMode`, `PageContent`, `ShapeElement`, `Stroke`, `StrokePoint` from `lib/core/models/page_elements.dart`.
- Produces:
  - `class EraserResult { final PageContent updatedContent; final bool didChange; }`
  - `class EraserEngine` with `EraserResult erase({required PageContent content, required List<Offset> eraserPathPt, required double eraserRadiusPt, required EraserMode mode, required String Function() nextId})`

Approach notes for partial eraser (only the algorithm the signature doesn't pin):
- Test each stroke segment against the swept eraser polyline capsules (distance from segment to segment `<= eraserRadiusPt + stroke.baseWidthPt * 0.5`).
- In `stroke` mode: remove any `Stroke` or `ShapeElement` whose segments/edges intersect the eraser path.
- In `partial` mode: sample/subdivide hit stroke segments into runs of points outside the eraser radius, keeping contiguous runs with `>= 2` points (emitting single-point strokes only if the original stroke itself had 1 point and wasn't hit), assign `nextId()` to newly split sub-strokes, and copy `toolType`, `penKind`, `colorArgb`, `baseWidthPt`, plus interpolated `pressure`/`tilt`/`orientation`/`timestampMs`. Delete intersected `ShapeElement`s whole (never downgrade shapes to polylines).

- [ ] **Step 1: Write failing tests in `test/features/editor/tools/eraser_engine_test.dart`**

Assertions to cover (including **Review Focus #3**):
- `stroke` mode deletes a touched horizontal stroke and leaves an untouched parallel stroke intact (`didChange == true`).
- `stroke` mode and `partial` mode both delete an intersected `ShapeElement` whole (test `rectangle` and `line`).
- `partial` mode slicing across the middle of a horizontal stroke produces exactly 2 sub-strokes with distinct IDs from `nextId()`, preserves `colorArgb`, `penKind`, `baseWidthPt`, `tilt`, and leaves a gap covering the eraser diameter (never adds a white stroke).
- `partial` mode slicing a stroke in 2 separate places produces 3 valid sub-strokes.
- `partial` mode slicing near an endpoint drops `< 2`-point stubs (no degenerate 1-point remnants).
- Input `PageContent.strokes` and `PageContent.shapes` remain unchanged after `erase(...)`.
- Eraser missing all elements returns `didChange == false`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/tools/eraser_engine_test.dart`
Expected: FAIL with missing target import.

- [ ] **Step 3: Implement `lib/features/editor/tools/eraser_engine.dart`**

Implement segment-to-segment distance helper, shape boundary hit-testing (`line`, `rectangle`, `ellipse`, `triangle`), and clean polyline splitting.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/features/editor/tools/eraser_engine_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/features/editor/tools/eraser_engine.dart test/features/editor/tools/eraser_engine_test.dart
git commit -m "feat: add stroke and vector-splitting partial eraser engine"
```

---

### Task 5: Command-Pattern Undo / Redo History Engine

**Files:**
- Create: `lib/features/editor/history/editor_history.dart`
- Test: `test/features/editor/history/editor_history_test.dart`

**Interfaces:**
- Consumes: `EditorPageState`, `PageContent`, `Stroke` from `lib/core/models/page_elements.dart`.
- Produces:
  - `abstract class EditorCommand { List<EditorPageState> apply(List<EditorPageState> pages); List<EditorPageState> revert(List<EditorPageState> pages); }`
  - `class AddStrokeCommand implements EditorCommand { AddStrokeCommand({required String pageId, required Stroke stroke}); }`
  - `class ReplacePageContentCommand implements EditorCommand { ReplacePageContentCommand({required String pageId, required PageContent before, required PageContent after}); }`
  - `class AddPageCommand implements EditorCommand { AddPageCommand({required EditorPageState page, required int insertIndex}); }`
  - `class HistoryStack` with `final int maxDepth` (default `100`), `bool get canUndo`, `bool get canRedo`, `int get undoCount`, `int get redoCount`, `List<EditorPageState> execute(EditorCommand command, List<EditorPageState> pages)`, `List<EditorPageState>? undo(List<EditorPageState> pages)`, `List<EditorPageState>? redo(List<EditorPageState> pages)`, `void clear()`.

- [ ] **Step 1: Write failing tests in `test/features/editor/history/editor_history_test.dart`**

Assertions to cover:
- Executing `AddStrokeCommand`, calling `undo`, then `redo` restores exact stroke list and increments `contentRevision`.
- Executing `ReplacePageContentCommand` reverts eraser output cleanly on `undo` and reapplies on `redo`.
- Executing `AddPageCommand` inserts at `insertIndex` and removes cleanly on `undo`.
- Executing a new command after `undo` clears `redoStack` (`canRedo == false`).
- Executing `120` commands with `maxDepth: 100` caps `undoCount == 100` (exceeding spec minimum of 50 steps) and drops the oldest 20 entries.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/history/editor_history_test.dart`
Expected: FAIL with missing target import.

- [ ] **Step 3: Implement `lib/features/editor/history/editor_history.dart`**

Keep all list updates immutable so Riverpod state comparisons stay deterministic.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/features/editor/history/editor_history_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/features/editor/history/editor_history.dart test/features/editor/history/editor_history_test.dart
git commit -m "feat: add command-pattern undo/redo history stack"
```

---

### Task 6: Template Paper Renderer & Two-Layer Virtualized Page Cache

**Files:**
- Create: `lib/features/editor/canvas/template_paper_painter.dart`
- Create: `lib/features/editor/canvas/committed_page_cache.dart`
- Create: `lib/features/editor/canvas/active_stroke_painter.dart`
- Test: `test/features/editor/canvas/page_cache_and_renderer_test.dart`

**Interfaces:**
- Consumes: `EditorPageState`, `PaperTemplate`, `Stroke`, `ToolType`, `PenKind` (Task 2); `StrokeGeometry` (Task 3).
- Produces:
  - `class TemplatePaperRenderer` with `static void paint(Canvas canvas, Size pageSizePt, PaperTemplate template)` — paints light cream/white base (`#FFFFFF`) plus subtle ruled lines (`24 pt` spacing + left margin), grid lines (`20 pt`), or dot grid (`20 pt`).
  - `class CommittedPageRenderer` with:
    - `static void paintToCanvas(Canvas canvas, EditorPageState page)` — paints in strict order: (1) `TemplatePaperRenderer.paint`, (2) Highlighter `saveLayer` with `Paint()..blendMode = BlendMode.multiply` containing highlighter strokes & highlighter shapes, (3) Opaque ink strokes (`fountain` filled polygon / `ballpoint` rounded stroke) and opaque shapes.
    - `static Future<ui.Image> rasterize(EditorPageState page, {required double pixelRatio})`
  - `class CachedPageEntry { final ui.Image image; final int contentRevision; final double pixelRatio; final VoidCallback onDispose; bool get isDisposed; void dispose(); }`
  - `class PageCacheManager` with `CachedPageEntry? getIfValid(String pageId, int contentRevision, double pixelRatio)`, `void put(String pageId, CachedPageEntry entry)` (disposes previous entry for same page if replaced), `void evictOutside(Set<String> keepPageIds)` (disposes every entry not in `keepPageIds`), `void invalidate(String pageId)`, `void disposeAll()`, `int get entryCount`.
  - `class ActiveStrokePainter extends CustomPainter` taking `Stroke? activeStroke` and `double scale` (paints ONLY the single in-progress stroke directly onto the live layer).

- [ ] **Step 1: Write failing tests in `test/features/editor/canvas/page_cache_and_renderer_test.dart`**

Assertions to cover (including **Review Focus #4 & #5**):
- Rendering each of `PaperTemplate.blank`, `ruled`, `grid`, `dotted` via `ui.PictureRecorder` produces valid rasterized `ui.Image`s with exact expected pixel dimensions (`(595.28 * 0.25).ceil()` × `(841.89 * 0.25).ceil()`) and non-uniform pixels for `ruled`/`grid`/`dotted`.
- **Highlighter multiply & layer order:** Render a page containing a horizontal dark pen stroke and a crossing yellow highlighter stroke; verify overlapping pixels are darker than pure highlighter (multiply blending) and the opaque ink stroke stays sharp on top.
- **Cache eviction & explicit disposal:** Populate `PageCacheManager` with 5 pages (`p0`..`p4`) wrapping tracked `onDispose` hooks; call `evictOutside({'p1', 'p2', 'p3'})` → assert `p0` and `p4` are disposed (`isDisposed == true`), `entryCount == 3`, `getIfValid('p0', ...)` returns `null`, and `put` replacing `p1` disposes the old `p1` entry. Call `disposeAll()` → assert all remaining entries disposed and `entryCount == 0`.
- `ActiveStrokePainter.shouldRepaint` returns `true` when `activeStroke` reference changes and `false` when identical.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/canvas/page_cache_and_renderer_test.dart`
Expected: FAIL with missing target imports.

- [ ] **Step 3: Implement `template_paper_painter.dart`, `committed_page_cache.dart`, and `active_stroke_painter.dart`**

Note: In `PageCacheManager.getIfValid`, check `!entry.isDisposed` before returning so a disposed `ui.Image` can never be handed to `canvas.drawImageRect`. Track `bool _disposed` in `CachedPageEntry` and guard `dispose()` to be idempotent.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/features/editor/canvas/page_cache_and_renderer_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/features/editor/canvas/ test/features/editor/canvas/page_cache_and_renderer_test.dart
git commit -m "feat: add template paper renderer and virtualized two-layer page cache"
```

---

### Task 7: Input Policy, Palm Rejection & Viewport Controller

**Files:**
- Create: `lib/features/editor/canvas/input_policy.dart`
- Create: `lib/features/editor/canvas/viewport_controller.dart`
- Test: `test/features/editor/canvas/input_and_viewport_test.dart`

**Interfaces:**
- Consumes: `flutter/gestures.dart` (`PointerDeviceKind`, `kPrimaryMouseButton`, `kMiddleMouseButton`), `dart:ui` (`Offset`, `Size`).
- Produces:
  - `enum PointerAction { draw, pan, ignore }`
  - `class InputPolicy` with `static PointerAction classifyPointer({required PointerDeviceKind kind, required int buttons, required bool stylusOnlyMode, required bool spaceKeyPressed})`
  - `class CanvasViewportController extends ChangeNotifier` with:
    - `static const double minScale = 0.5; static const double maxScale = 5.0; static const double pageGapPt = 16.0;`
    - `double get scale`, `Offset get panOffset`
    - `void setScale(double newScale, {Offset? focalPointPx})` (strictly clamps to `[0.5, 5.0]`; ignores `NaN` / `Infinity`)
    - `void panBy(Offset deltaPx)`
    - `void scrollVertical(double deltaY)`
    - `void resetView()`
    - `Set<int> computeBufferedPageIndices({required List<Size> pageSizesPt, required double viewportHeightPx, required double scrollOffsetPx})` — returns exact indices for `[firstVisible - 1 .. lastVisible + 1]` clamped to `[0, pageSizesPt.length - 1]`.

- [ ] **Step 1: Write failing tests in `test/features/editor/canvas/input_and_viewport_test.dart`**

Assertions to cover (including **Review Focus #5**):
- Palm rejection matrix:
  - `stylusOnlyMode: true`: `stylus` → `draw`; `invertedStylus` → `draw`; `touch` → `pan`.
  - `stylusOnlyMode: false`: `touch` → `draw`.
  - Desktop `mouse`: primary button → `draw`; primary + `spaceKeyPressed: true` → `pan`; middle button → `pan`; right/unknown button → `ignore`.
- Scale clamping: `setScale(0.1)` → `0.5`; `setScale(10.0)` → `5.0`; `setScale(double.nan)` and `setScale(double.infinity)` keep previous valid finite scale unchanged.
- Buffered window: Given 25 A4 pages (`841.89 pt` tall each + `16 pt` gap), viewport `900 px`, `scrollOffsetPx` pointing near page 10 → returns exact contiguous range including page 9, visible pages, and page 11+1; at top returns `{0, 1, ...}` with no negative index; at bottom clamps to `24`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/canvas/input_and_viewport_test.dart`
Expected: FAIL with missing target imports.

- [ ] **Step 3: Implement `input_policy.dart` and `viewport_controller.dart`**

Keep `InputPolicy.classifyPointer` purely stateless. Keep `CanvasViewportController` free of widget refs so it tests cleanly without `tester`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/features/editor/canvas/input_and_viewport_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```powershell
git add lib/features/editor/canvas/input_policy.dart lib/features/editor/canvas/viewport_controller.dart test/features/editor/canvas/input_and_viewport_test.dart
git commit -m "feat: add stylus palm-rejection input policy and clamped viewport controller"
```

---

### Task 8: Editor State Controller, Floating Pill Workspace UI & Theme Integration

**Files:**
- Create: `lib/core/theme/app_theme.dart`
- Create: `lib/features/editor/state/editor_controller.dart`
- Create: `lib/features/editor/presentation/editor_toolbar.dart`
- Create: `lib/features/editor/presentation/editor_screen.dart`
- Modify: `lib/main.dart`
- Test: `test/features/editor/presentation/editor_screen_test.dart`

**Interfaces:**
- Consumes: All types from Tasks 2–7 (`PageSizePt`, `PageCoordinateTransform`, `PaperTemplate`, `ToolType`, `PenKind`, `EraserMode`, `Stroke`, `StrokePoint`, `PageContent`, `EditorPageState`, `AdaptivePressureResolver`, `EraserEngine`, `HistoryStack`, `AddStrokeCommand`, `ReplacePageContentCommand`, `AddPageCommand`, `PageCacheManager`, `CommittedPageRenderer`, `ActiveStrokePainter`, `InputPolicy`, `CanvasViewportController`) and `design-system/noteeiei/MASTER.md`.
- Produces:
  - `enum ToolbarDock { top, left, right }`
  - `class NoteEieiColors extends ThemeExtension<NoteEieiColors>` (exact semantic tokens from `MASTER.md`: `surface`, `surfaceAlt`, `desk`, `textPrimary`, `textMuted`, `border`, `primary`, `onPrimary`, `primarySoft`, `accent`, `destructive`, `paperBase`, `paperRuleLine`, `pillBackground`)
  - `class AppTheme { static ThemeData light(); static ThemeData dark(); }`
  - `class EditorSessionState` (immutable snapshot: `pages`, `activeTool`, `activePenKind`, `eraserMode`, `eraserRadiusPt`, `selectedColorArgb`, `strokeWidthPt`, `colorPresets`, `widthPresets`, `stylusOnlyMode`, `toolbarDock`, `focusMode`, `themeMode`, `activeStrokePageId`, `activeStroke`, `canUndo`, `canRedo`).
  - `class EditorController extends Notifier<EditorSessionState>` with methods:
    - `void selectTool(ToolType tool)`
    - `void selectPenKind(PenKind kind)`
    - `void selectEraserMode(EraserMode mode)`
    - `void setEraserRadius(double radiusPt)`
    - `void selectColor(int colorArgb)`
    - `void selectWidth(double widthPt)`
    - `void toggleStylusOnlyMode()`
    - `void cycleToolbarDock()` / `void setToolbarDock(ToolbarDock dock)`
    - `void toggleFocusMode()`
    - `void cycleThemeMode()` / `void setThemeMode(ThemeMode mode)`
    - `void addBlankPage({PaperTemplate? template, PageSizePt? sizePt})`
    - `void beginPointerStroke({required String pageId, required Offset pagePointPt, required PointerDeviceKind kind, required double pressure, required double pressureMin, required double pressureMax, required double tilt, required double orientation, required int timestampMs})`
    - `void updatePointerStroke({required Offset pagePointPt, required PointerDeviceKind kind, required double pressure, required double pressureMin, required double pressureMax, required double tilt, required double orientation, required int timestampMs})`
    - `void endPointerStroke()`
    - `void cancelStroke()`
    - `void undo()`
    - `void redo()`
  - `final editorControllerProvider = NotifierProvider<EditorController, EditorSessionState>(EditorController.new);`
  - `class EditorTopNavBar extends StatelessWidget` (Minimal Top Nav: title `'NoteEiei'`, Stylus-Only toggle, ThemeMode cycle button, Focus Mode toggle)
  - `class FloatingPillToolbar extends StatelessWidget` (dockable `top`/`left`/`right`, horizontal when `top`, vertical when `left`/`right`; Undo/Redo, Fountain, Ballpoint, Highlighter, Eraser — tapping Eraser when inactive selects it, tapping again while active opens dock-aware mode popover for `Stroke` / `Partial` and radius slider — 3 context color swatches, 3 width dots, dock-cycle button; all interactive controls `>= 44×44pt`, crisp vector icons, zero emojis)
  - `class EditorScreen extends ConsumerStatefulWidget` (wires `Focus` + `HardwareKeyboard` / `KeyboardListener` — NOT deprecated `RawKeyboard` — for `Space` pan modifier on Windows, `Listener` for raw stylus/mouse events + `PointerCancelEvent` → `cancelStroke()`, pinch-zoom & 2-finger pan restricted to touch when `stylusOnlyMode == true`, `Mouse Wheel` scroll / `Ctrl + Wheel` zoom, `PageCacheManager.evictOutside` on scroll/build changes + `disposeAll()` in `dispose()`, Focus Mode floating restore pill, and Bottom-Right Zoom & Page pill with quick `+ Page` button).

- [ ] **Step 1: Write failing controller & widget tests in `test/features/editor/presentation/editor_screen_test.dart`**

Assertions to cover (including **Review Focus #2** and `MASTER.md` UX/UI verification):
- **Mid-stroke `PointerCancelEvent`:** Call `beginPointerStroke` → `updatePointerStroke` → `cancelStroke()`; assert `activeStroke == null`, page stroke count remains `0`, and `canUndo == false`.
- **Completed stroke commit & undo/redo:** Call `beginPointerStroke` → `updatePointerStroke` → `endPointerStroke()`; assert 1 stroke committed, `canUndo == true`; `undo()` restores 0 strokes; `redo()` restores 1 stroke.
- **Eraser commit:** Draw a stroke, switch to `ToolType.eraser`, run eraser across it; assert stroke removed and `undo()` restores it.
- **Theme tokens verification:** `AppTheme.light().extension<NoteEieiColors>()!.primary == Color(0xFF0D9488)` and `AppTheme.dark().extension<NoteEieiColors>()!.primary == Color(0xFF2DD4BF)` and `AppTheme.dark().extension<NoteEieiColors>()!.desk == Color(0xFF0B0C10)`.
- **Floating Pill & Focus Mode UI:** Pump `ProviderScope(child: NoteEieiApp())` at iPad landscape logical size (`1024 × 768`); verify top nav renders `'NoteEiei'`, zoom badge `'100%'`, Floating Pill controls (Fountain, Ballpoint, Highlighter, Eraser, Undo, Redo, Dock cycle, Stylus-Only toggle, Focus Mode, Theme toggle, Add Page); verify dock-cycle switches `top → left → right → top`; tapping Focus Mode hides Nav + Floating Pill and shows Restore button (and tapping Restore brings them back); tapping Add Page increments page count; tapping Eraser once selects `ToolType.eraser`, and tapping it a second time opens the mode popover (`Stroke` / `Partial`); verify every primary toolbar button hit-box size is `>= 44.0 × 44.0`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/features/editor/presentation/editor_screen_test.dart`
Expected: FAIL with missing target imports.

- [ ] **Step 3: Implement `app_theme.dart`, `editor_controller.dart`, `editor_toolbar.dart`, `editor_screen.dart`, and wire `NoteEieiApp` in `lib/main.dart`**

Ensure:
- `NoteEieiApp` consumes `themeMode` from `editorControllerProvider`, passes `theme: AppTheme.light()`, `darkTheme: AppTheme.dark()`, `themeMode: state.themeMode` to `MaterialApp`.
- All UI surfaces/borders/icons read `Theme.of(context).extension<NoteEieiColors>()!` — zero hardcoded hex literals in widget build methods.
- Wrap each page's `ActiveStrokePainter` in a `RepaintBoundary` so live strokes never force sibling pages or the Floating Pill to repaint.
- Keep `LibraryScreen`, `Lasso`, `Hold-to-Shape`, `TextBox`, `Image`, and `pdfrx` out of this plan (they arrive cleanly in Plans 2–4).
- Disable Undo/Redo buttons when `canUndo`/`canRedo` are `false`.
- Ensure `app_smoke_test.dart` still passes (`find.text('NoteEiei')`).

- [ ] **Step 4: Run full test suite & static analyzer**

Run:
```powershell
flutter analyze
flutter test
```
Expected: `No issues found!` and `All tests passed!`.

- [ ] **Step 5: Commit**

```powershell
git add lib/ test/ design-system/
git commit -m "feat: add Floating Pill editor workspace, Focus Mode, and dual-theme design system"
```

---

## Post-Plan Manual Smoke Check (End of Milestone 0 + 1)

1. Push repo to **Public GitHub** → confirm `.github/workflows/ios-unsigned-ipa.yml` succeeds and uploads **`NoteEiei-unsigned.ipa`**.
2. Install **`NoteEiei-unsigned.ipa`** onto physical **iPad** via **Sideloadly** on Windows.
3. Verify on real iPad + Apple Pencil:
   - Resting palm on screen produces zero accidental marks (`Stylus Only` enabled).
   - Writing rapidly with Fountain Pen, Ballpoint, and Highlighter stays smooth (no jagged corners or lag).
   - Apple Pencil 1st/2nd/Pro changes stroke width with pressure; Apple Pencil USB-C falls back smoothly to velocity.
   - Partial Eraser splits ink cleanly without white paint; Undo/Redo and 50–500% pinch-zoom work cleanly.
4. Once Visual Studio `"Desktop development with C++"` workload is installed on Windows, run `flutter run -d windows` to verify desktop mouse drawing, `Space + Left-drag` pan, `Mouse Wheel` scroll, and `Ctrl + Wheel` zoom.
