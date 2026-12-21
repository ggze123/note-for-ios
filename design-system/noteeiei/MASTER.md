# NoteEiei — Master UX/UI Design System (`MASTER.md`)

**Status:** Approved by User (2026-12-21)  
**Target Platform:** Flutter (`iPadOS 15.0+` primary, `Windows Desktop` daily dev)  
**Interactive Reference:** `noteeiei-ux-ui-explorer.html` (session artifact)

---

## 1. Visual Identity & Theme Pairing

NoteEiei uses a curated dual-theme pairing tailored for long lecture/study sessions:
- **Light Mode — Warm Paper Studio:** Japanese stationery warmth with low eye strain during daytime studying.
- **Dark Mode — Slate Dark Studio (Brand Teal):** Procreate/Noteful-style deep slate chrome that frames bright white paper cleanly in dim classrooms, unified with Light Mode through a bright Teal brand accent.
- **User Theme Mode:** Supports `ThemeMode.system` (default), `ThemeMode.light`, and `ThemeMode.dark` toggleable inside the app.

### Semantic Color Tokens (`NoteEieiColors extends ThemeExtension<NoteEieiColors>`)

| Token | Light Mode (Warm Paper Studio) | Dark Mode (Slate Dark Studio + Teal) | Usage |
|---|---|---|---|
| `surface` | `#FFFDF9` | `#141519` | Top Nav Bar, Popovers, Library Top Bar, Cards |
| `surfaceAlt` | `#F6F3EC` | `#1E2028` | Library Sidebar, Secondary Containers |
| `desk` | `#E6E0D3` | `#0B0C10` | Canvas backdrop behind pages, Library Grid background |
| `textPrimary` | `#1C2B29` | `#F1F5F9` | Titles, primary labels, active icons (contrast >= 4.5:1) |
| `textMuted` | `#55645F` | `#94A3B8` | Metadata, secondary labels, inactive hints (>= 4.5:1) |
| `border` | `#CFC7B8` | `#2E3340` | Hairline dividers, pill borders, input outlines (>= 3:1) |
| `primary` | `#0D9488` | `#2DD4BF` | Active tool ring, primary CTA, active folder, focus ring |
| `onPrimary` | `#FFFFFF` | `#0B1120` | Text/icons on primary fill |
| `primarySoft` | `#CCFBF1` | `#2E2DD4BF` (`rgba(45,212,191,0.18)`) | Active tool fill, selected folder pill, palm-rejection active badge |
| `accent` | `#C2410C` | `#FB923C` | Secondary highlight, warm cover accent, warning emphasis |
| `destructive` | `#DC2626` | `#F87171` | Permanent delete confirmation |
| `paperBase` | `#FFFEFA` | `#FFFFFF` | Light-tone canvas paper base (optimized for `BlendMode.multiply` highlighter) |
| `paperRuleLine` | `#D9E1DC` | `#DDE5EF` | Ruled, Grid, and Dotted template lines |
| `pillBackground` | `#EDFFFDF9` (`93%` opacity) | `#EB181A22` (`92%` opacity) | Floating Pill Toolbar, Zoom Pill, Focus Restore Pill |

### Notebook Cover Palette (Minimal Vector Covers — Milestone 2)
`['#0D9488', '#C2410C', '#4D7C0F', '#475569', '#0F766E', '#6366F1']`

---

## 2. Editor Workspace Layout & iPadOS Ergonomics

### Minimal Top Navigation Bar
- Respects top `SafeArea`.
- Left: Back to Library (M2+), Notebook Title, compact `PDF` page-count badge (M3+).
- Right: `Stylus Only` palm-rejection status pill/toggle, `Theme` quick toggle (`System/Light/Dark`), `Focus Mode` button, `Export / Backup` menu.

### Floating Pill Toolbar (`ToolbarDock { top, left, right }`)
- Default dock: `ToolbarDock.top` (centered horizontally below the Nav Bar).
- User can dock the Floating Pill to **`top`**, **`left`** (great for right-handed users keeping right edge clear or quick left-thumb switching), or **`right`** (great for left-handed users) via a 1-tap dock-cycle button on the pill.
- Orientation adapts cleanly: horizontal row when `top`, vertical column when `left` or `right`.
- Visual treatment: `BorderRadius.circular(18)`, `1px` `border`, `pillBackground` + subtle backdrop blur / soft elevation shadow.
- Contents:
  - Undo / Redo (clearly disabled when unavailable)
  - Tools: Fountain Pen, Ballpoint Pen, Highlighter, Eraser (tap when inactive selects; tap again while active opens **dock-aware Eraser Popover** with `Stroke` / `Partial` toggle + radius slider), plus Lasso / Text Box / Image in Milestone 4
  - 3 Quick Color Swatches (context-switched between Pen palette and Highlighter palette)
  - 3 Quick Width Dots
  - Dock Position Cycle button (`Top → Left → Right`)

### Focus Mode
- Tapping **Focus Mode** smoothly hides both the Top Navigation Bar and the Floating Pill Toolbar, leaving 100% uncluttered paper canvas.
- A single compact **Floating Restore Pill** remains anchored in the top-right safe area to exit Focus Mode in one tap.

### Bottom-Right Zoom & Page Pill
- Compact floating capsule showing current zoom percentage (`100%`, tappable to reset zoom) + page indicator (`1 / N`) + quick `+ Page` button.

---

## 3. Library Screen Layout (Milestone 2)

- **Split Workspace on iPad/Desktop:**
  - Left Sidebar (`220–240 pt` fixed width on tablet/desktop, collapsible drawer on narrow widths): App logo mark, `All Notes`, hierarchical Folders list, and a dedicated bottom **`.noteeiei.zip` Backup Card** reminding the user to back up safely before 7-day Sideloadly expiry.
  - Main Area: Top header (`Folder Title`, notebook count, `Import PDF` secondary button, `+ New Notebook` primary button) + responsive Grid of **Minimal Vector Notebook Covers** (`2–4` columns) with crisp `PDF` badge on imported PDFs.

---

## 4. Non-Negotiable UI Quality & Accessibility Rules (`pro-rules.md`)

1. **Zero Emojis as Structural Icons:** Use crisp Flutter vector icons (`Icons.*` / custom vector paths) with uniform visual weight across all bars and menus.
2. **Touch Targets >= 44×44pt:** Every toolbar icon button, swatch button, dock toggle, and modal action MUST enforce `minWidth: 44, minHeight: 44` (`BoxConstraints(minWidth: 44, minHeight: 44)`).
3. **Token-Driven Theming Only:** Widgets MUST read `Theme.of(context).extension<NoteEieiColors>()!` and `Theme.of(context).textTheme` — never scatter raw `Color(0xFF...)` literals in screens/widgets.
4. **Stable Press States:** Tap/active feedback uses color, border, and opacity transitions (`130–180 ms`) without shifting layout bounds or jiggling neighboring buttons.
5. **Contrast & Safe Areas:** Maintain >= `4.5:1` text contrast and >= `3:1` icon/border contrast independently in BOTH Light and Dark modes; honor `SafeArea` on all fixed/floating bars; respect `MediaQuery.disableAnimations` for reduced motion.
6. **Accessible Labels:** Every icon-only control provides a descriptive `tooltip` and `Semantics(label: ..., selected/toggled: ...)`.
