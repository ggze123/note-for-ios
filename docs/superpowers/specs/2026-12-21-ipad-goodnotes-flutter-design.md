# เอกสารออกแบบระบบ (Design Document): แอปจดโน้ตสไตล์ Goodnotes บน iPad ด้วย Flutter

**วันที่:** 2026-12-21  
**สถานะ:** รอการอนุมัติขั้นสุดท้ายจากผู้ใช้ (Builder Check Resolved — Ready for Approval)  
**ขนาดโปรเจกต์:** Full Project (Milestone 0 + 5 Milestones)

---

## 1. เจตนา บริบท และเป้าหมาย (Intent, Context & Goals)

### เจตนาและที่มา
ผู้ใช้ต้องการสร้างแอปจดโน้ตสไตล์ Goodnotes เพื่อใช้งานจริงในการเรียน/จดเลคเชอร์ประจำวันบน **iPad + Apple Pencil** ควบคู่กับการเรียนรู้และสร้างผลงาน **Portfolio สาย Mobile Cross-platform** (ผู้ใช้มีพื้นฐาน Flutter / React Native อยู่แล้ว) โดยเริ่มจาก **v1 (MVP ที่ครบเครื่องสำหรับการใช้งานเรียนจริง)** และเขียนลื่นไหลจริงก่อน แล้วค่อยต่อยอดฟีเจอร์ขั้นสูงใน v2

### สภาพแวดล้อมและข้อจำกัดฮาร์ดแวร์ (ตรวจสอบจริงแล้ว)
- **เครื่องพัฒนา:** Windows 11 (26H2) — **ไม่มีเครื่อง Mac**
- **เครื่องมือที่ติดตั้งอยู่แล้วบนเครื่อง:**
  - `Flutter 3.47.8` (channel stable)
  - `Dart 3.13.7`
  - `Git 2.54.0.windows.1`
  - Android SDK `36.0.0` และ Chrome
- **ข้อกำหนดเบื้องต้นที่ยังขาด (Verified Prerequisite จาก `flutter doctor`):**
  - มี `Visual Studio Build Tools 2026 (18.10.2)` แต่ **ยังขาดคอมโพเนนต์** ใน workload **`"Desktop development with C++"`**:
    - `MSVC C++ x64/x86 build tools` (เวอร์ชันล่าสุด / ตามที่ `flutter doctor` แนะนำ)
    - `C++ CMake tools for Windows`
    - `Windows 10/11 SDK`
  - **ต้องติดตั้งให้เรียบร้อยใน Milestone 0** เพื่อให้คำสั่ง `flutter run -d windows` ทำงานได้
- **อุปกรณ์เป้าหมายสำหรับใช้งานจริง:** iPad + Apple Pencil (Physical Device — **ออกแบบให้รองรับ Apple Pencil ทุกรุ่น** ทั้ง 1st Gen / 2nd Gen / USB-C / Pro)
- **Minimum iPadOS Target & Performance Budget:** ตั้ง `iPadOS 15.0+` (ปรับเพิ่มได้ตามที่ Flutter/Xcode กำหนดตอนสร้างโปรเจกต์), ตั้งเป้า **60 fps ขั้นต่ำ** บนจอปกติ และรองรับ **120 fps อัตโนมัติ** บน iPad รุ่น ProMotion โดยจำกัด Cache RAM ให้อยู่ในเกณฑ์ปลอดภัยแม้บน iPad ระดับเริ่มต้น (~4 GB RAM)
- **GitHub Repository:** **Public repo** (ได้ `macos-latest` GitHub Actions ฟรีไม่จำกัดและใช้แสดงโค้ดใน Portfolio ได้โดยตรง)

---

## 2. เป้าหมาย ขอบเขตที่ไม่ทำ และเงื่อนไขความล้มเหลว (Goals, Non-Goals & Anti-Goals)

### Goals (สิ่งที่ต้องทำสำเร็จใน v1)
1. **ประสบการณ์การเขียนที่ลื่นและแม่นยำ:** รองรับ Apple Pencil ทุกรุ่น (`PointerDeviceKind.stylus` — ใช้แรงกดจริง `pressure` เมื่ออุปกรณ์รองรับ และสลับเป็น **Velocity Fallback** อัตโนมัติสำหรับ Apple Pencil USB-C หรือเมาส์) พร้อมบันทึกค่า `tilt`/`orientation` ไว้ในข้อมูลเส้น, ความหน่วงต่ำ, และระบบกันฝ่ามือโดนจอ (Palm Rejection) ที่เข้มงวด
2. **สถาปัตยกรรมหน้ากระดาษแบบรวมศูนย์ (Unified Paginated Document):** รองรับทั้งสมุดโน้ตแบ่งหน้า (Blank / Ruled / Grid / Dotted) และการนำเข้าไฟล์ PDF (ชีท/สไลด์เรียน) มาขีดเขียนทับในสมุดเดียวกัน รวมถึงแทรกหน้ากระดาษโน้ตคั่นกลางหน้า PDF ได้
3. **Offline-First & ความปลอดภัยของข้อมูล:** เก็บข้อมูลทั้งหมดไว้ในเครื่อง ใช้งานในห้องเรียนได้แม้ไม่มีอินเทอร์เน็ต ไม่มีค่าเซิร์ฟเวอร์ พร้อมฟีเจอร์สำรอง/กู้คืนไฟล์ **`.noteeiei.zip`** และส่งออกเป็น **PDF แบบรวมชั้น (Flattened PDF Export)**
4. **ชุดเครื่องมือการเรียนครบเครื่องใน v1:**
   - ปากกาหมึกซึม (Fountain Pen), ปากกาลูกลื่น (Ballpoint Pen), ปากกาไฮไลต์ (Highlighter)
   - ยางลบทั้งแบบลบทั้งเส้น (Stroke Eraser) และแบบลบเฉพาะส่วน (Precision / Partial Eraser)
   - Undo / Redo (อย่างน้อย 50 ขั้นต่อเซสชัน)
   - Lasso Tool (ย้าย, ย่อ/ขยาย, เปลี่ยนสี, ทำซ้ำ, ลบ)
   - Hold-to-Shape (เส้นตรง, สี่เหลี่ยม, วงกลม/วงรี, สามเหลี่ยม)
   - Text Box (กล่องข้อความ) และ Insert Image (แทรกรูปภาพ)
   - จัดการโฟลเดอร์, สมุดโน้ต และหน้ากระดาษ (เพิ่ม/แทรก/ทำซ้ำ/ลบ/ลากสลับลำดับ)
5. **Delivery Pipeline จาก Windows สู่ iPad ที่ทำซ้ำได้:** พัฒนาและ Hot-Reload รายวันบน Windows Desktop แล้วบิลด์ไฟล์ `.ipa` (unsigned) ผ่าน GitHub Actions (`macos-latest` ฟรี) เพื่อติดตั้งลง iPad จริงผ่าน **Sideloadly** บน Windows

### Non-Goals (เลื่อนไป v2)
- Cloud Sync และระบบบัญชีผู้ใช้ (User Authentication) — *แต่โครงสร้าง DB ใน v1 จะใส่ฟิลด์เผื่อ Sync ไว้แล้ว*
- ระบบแปลงลายมือเป็นข้อความ (Handwriting OCR) และการค้นหาในลายมือ/ข้อความ PDF
- บันทึกเสียงซิงก์กับจังหวะการเขียน (Audio Recording Sync)
- เทปปิดคำศัพท์ (Study Tape) และระบบ Flashcards
- เปิดหลายสมุดเป็นแท็บ (Multi-Tab) และโหมดปัดหน้าซ้าย-ขวา (Horizontal Page Flip)
- เป้าหมาย Flutter Web
- การเผยแพร่/ระบบจ่ายเงินบน App Store

### Anti-Goals (ถือว่าล้มเหลว แม้ฟีเจอร์จะทำงานได้ทางเทคนิค)
- เส้นหมึกหน่วงตามปลายปากกาอย่างเห็นได้ชัด หรือเส้นหักเป็นเหลี่ยมเมื่อเขียนเร็วด้วย Apple Pencil
- มีรอยปากกา/จุดขีดเขียนหลุดจากการวางฝ่ามือพักบนหน้าจอ iPad
- เส้นเวกเตอร์แตกเบลอเมื่อซูมเข้า (200%–500%) หรือตำแหน่งเส้นเพี้ยน/เลื่อนหลุดออกจากตัวหนังสือใน PDF
- แอปแครชจากปัญหาหน่วยความจำเต็ม (iPadOS OOM Kill) เมื่อเปิดไฟล์ PDF เลคเชอร์ขนาด 100+ หน้า
- ข้อมูลโน้ตสูญหายเมื่อใบรับรอง Sideloadly แบบฟรี (7 วัน) หมดอายุ โดยไม่มีทางสำรองข้อมูลออกมาได้อย่างสะดวก

---

## 3. ทางเลือกทางเทคนิคที่พิจารณา (Approaches Considered)

| แนวทาง | ภาพการทำงาน | ข้อดี | ข้อเสีย / ข้อแลกเปลี่ยน | ผลการพิจารณา |
|---|---|---|---|---|
| **1. React + TypeScript PWA** (`HTML5 Canvas` + `pdf.js` + `pdf-lib`) | เขียนบน Windows เปิดผ่าน Safari บน iPad แล้ว Add to Home Screen ทำงาน Offline ด้วย Service Worker + IndexedDB | ทดสอบ Apple Pencil บน iPad สดๆ ผ่าน Wi-Fi ได้ทันที ไม่ต้องต่ออายุ Sideload 7 วัน แชร์ลิงก์ Portfolio ให้ลองเล่นได้เลย | Safari มีข้อจำกัด RAM กับ PDF ใหญ่, Latency สูงกว่า Native เล็กน้อย (~15–25ms), Portfolio ออกไปทาง Web/PWA มากกว่า Mobile | ไม่เลือก (ผู้ใช้ต้องการสาย Mobile แท้) |
| **2. Flutter + `CustomPainter` + Impeller + Cloud iOS Build** | พัฒนาและเทสต์รายวันบน Windows Desktop แล้วใช้ GitHub Actions (`macos-latest`) บิลด์ `.ipa` ลง iPad ผ่าน Sideloadly | ได้ **Portfolio สาย Mobile Cross-platform แท้** (iPadOS + Windows + Android), รองรับ `PointerDeviceKind.stylus` และเอนจิน 2D ความเร็วสูงในตัว, ใช้ Native SQLite & PDFium ไม่มีเพดาน RAM ของ Safari | ไม่มี Hot-Reload ตรงบน iPad จาก Windows (เทสต์บน Windows ก่อนแล้วบิลด์ขึ้น Cloud เป็นรอบๆ), ต้อง re-sign ผ่าน Sideloadly ทุก 7 วัน (หากใช้ Apple ID ฟรี) | **เลือกแนวทางนี้** |
| **3. React Native (Expo) + React Native Skia** | ใช้ RN + `@shopify/react-native-skia` + ไลบรารี PDF Native | ตรงสาย React Native ที่ตลาดงานนิยมมาก | Expo Go ฟรี *ไม่รองรับ* Skia และ Native PDF engine ทำให้ต้องใช้ EAS Custom Dev Client ซึ่งฝั่ง iOS บังคับ Apple Developer Account ($99/ปี) | ไม่เลือก (ติดกำแพง $99/ปี ตั้งแต่เริ่มต้น) |

**เหตุผลที่เลือกแนวทางที่ 2:** ตรงเป้าหมายการต่อยอดสาย Mobile Cross-platform ที่มีพื้นฐานอยู่แล้ว รองรับ Native PDFium/SQLite บน iPadOS และ Windows เต็มประสิทธิภาพ 100% และไม่มีค่าใช้จ่ายบังคับในช่วงเริ่มต้น

---

## 4. ประสบการณ์ผู้ใช้และขอบเขตฟีเจอร์ v1 (UX & Feature Specifications)

### 4.1 หน้าคลังสมุด (Library Screen)
*(ดูรายละเอียด Design System และ Token สีทั้งหมดที่ `design-system/noteeiei/MASTER.md`)*
- **โครงสร้างหน้าจอแบบ Split Workspace (iPad/Desktop):**
  - **Sidebar ด้านซ้าย:** รายการ `ทั้งหมด` + **โฟลเดอร์แบบลำดับชั้น (Hierarchical Folders)** (สร้าง/เปลี่ยนชื่อ/ย้าย/ลบโฟลเดอร์ย่อยได้) + การ์ดปุ่มลัด **สำรองข้อมูล `.noteeiei.zip`** ด้านล่างเพื่อป้องกันข้อมูลหายก่อนครบ 7 วัน Sideloadly
  - **พื้นที่หลัก (Grid / List View):** แสดงปกสมุดสไตล์ **Minimal Vector Covers** (ไม่ใช้ Emoji เป็นไอคอน), ชื่อสมุด, จำนวนหน้า, เวลาที่แก้ไขล่าสุด และแท็ก `PDF` คมชัดบนสมุดที่นำเข้าจาก PDF
- **การดำเนินการหลัก:**
  - สร้างสมุดโน้ตใหม่ (เลือกชื่อ, โฟลเดอร์, สีปก, ขนาดหน้ามาตรฐาน A4 / Letter / A5 แนวตั้งหรือแนวนอน, Template เริ่มต้น **โทนสีอ่อน: Blank / Ruled / Grid / Dotted** — กระดาษโทนมืดเลื่อนไป v2)
  - นำเข้าไฟล์ PDF เป็นสมุดโน้ตใหม่ (Import PDF as New Notebook — **v1 จำกัด 1 ไฟล์ PDF ต่อสมุด**; หากไฟล์ PDF มีรหัสผ่านจะปฏิเสธอย่างสุภาพพร้อมข้อความแจ้งเตือน)
  - สำรองข้อมูลทั้งคลังสมุด (**Full Library Backup** `.noteeiei.zip`) และนำเข้า/กู้คืนไฟล์ `.noteeiei.zip` (เมื่อ UUID ชนกับของเดิม: **ค่าเริ่มต้นคือสร้างสำเนาใหม่ด้วย UUID ใหม่** พร้อมตัวเลือก **แทนที่ของเดิม (Overwrite)** ในหน้ายืนยัน)
  - เมนูจัดการต่อเล่ม: เปลี่ยนชื่อ (Rename), ย้ายโฟลเดอร์ (Move), ลบ (Delete — ยืนยันก่อนลบจริงและล้างไฟล์ asset ที่ไม่มีหน้าใดอ้างอิง), ส่งออก PDF (Export PDF), ส่งออกไฟล์สำรองเฉพาะเล่ม (Export `.noteeiei.zip`)

### 4.2 หน้าพื้นที่เขียนและระบบ UX/UI (Editor Workspace & Visual System)
- **คู่ธีมสว่าง/มืด (Approved Visual Direction — อ้างอิง `design-system/noteeiei/MASTER.md`):**
  - **Light Mode — Warm Paper Studio:** กรอบครีมอุ่น (`#FFFDF9` / `#F6F3EC`), โต๊ะพื้นหลัง `#E6E0D3`, สีหลัก Teal (`#0D9488`) + Accent ส้มอิฐ (`#C2410C`), กระดาษขาวนวลถนอมสายตา (`#FFFEFA`)
  - **Dark Mode — Slate Dark Studio (Brand Teal):** กรอบเทาเข้มสไตล์ Procreate/Noteful (`#141519` / `#1E2028`), โต๊ะพื้นหลัง `#0B0C10`, สีหลักเขียวมิ้นต์ Teal สว่าง (`#2DD4BF`) คุมโทนแบรนด์เดียวกับโหมดสว่าง, กระดาษขาวคม (`#FFFFFF`) ลอยเด่นลดแสงจ้า
  - รองรับตัวสลับธีม **`System / Light / Dark`** และทุกปุ่มกดมีพื้นที่สัมผัสขั้นต่ำ **`44×44pt`** ใช้ไอคอนเวกเตอร์ทั้งหมด (ห้ามใช้ Emoji เป็นไอคอน UI)
```text
┌─────────────────────────────────────────────────────────────────────────┐
│ [< คลังสมุด] ชื่อสมุด [PDF]          [Pencil เท่านั้น] [ธีม] [โฟกัส] [ส่งออก] │
├─────────────────────────────────────────────────────────────────────────┤
│            ╭────────────────────────────────────────────────╮           │
│            │ [Undo][Redo] │ [ปากกา][ไฮไลต์][ยางลบ]... │ สี/ขนาด [ย้ายฝั่ง] │
│            ╰────────────────────────────────────────────────╯           │
│                     พื้นที่กระดาษ / หน้า PDF (เลื่อนแนวตั้ง)               │
│     (Floating Pill ย้ายฝั่ง บน/ซ้าย/ขวา ได้ + ปุ่ม Focus Mode ซ่อนแถบทั้งหมด)  │
│                                                    [100% | 1 / N | +หน้า] │
└─────────────────────────────────────────────────────────────────────────┘
```
- **Minimal Top Navigation Bar + Floating Pill Toolbar + Focus Mode:**
  - **Navigation Bar (แถบบนแบบเรียบ):** กลับคลังสมุด, ชื่อสมุด, ป้าย `PDF` (ถ้ามี), ปุ่มสลับ `Apple Pencil เท่านั้น` (Palm Rejection), สลับธีม Light/Dark/System, ปุ่ม **Focus Mode**, เมนู Export / Backup
  - **Floating Pill Toolbar (แคปซูลลอยย้ายฝั่งได้ `Top / Left / Right`):** ปรับเป็นแนวนอนเมื่ออยู่ด้านบน และแนวตั้งเมื่อย้ายไปซ้าย/ขวา รองรับทั้งคนถนัดขวาและถนัดซ้าย ภายในมี Undo/Redo, Fountain Pen, Ballpoint Pen, Highlighter, Eraser (กดซ้ำเปิด Popover ปรับทิศตามฝั่งที่ Dock สำหรับสลับ Stroke/Partial และขนาด), Lasso, Text Box, Insert Image, ชุดสี 3 สี (สลับชุดสีตาม Pen/Highlighter), ชุดขนาด 3 ระดับ และปุ่มสลับฝั่ง Dock
  - **Focus Mode:** ซ่อนแถบบนและแคปซูลลอยทั้งหมดให้เหลือพื้นที่กระดาษเต็มจอ พร้อมปุ่มแคปซูลเล็กมุมขวาบนสำหรับเรียกแถบกลับในแตะเดียว
  - **Zoom & Page Pill (มุมขวาล่าง):** แสดงระดับซูม (`50%–500%`, กดเพื่อรีเซ็ต 100%), เลขหน้าปัจจุบัน และปุ่มเพิ่มหน้าด่วน (`+`)
- **การเลื่อนหน้าและซูม (v1):**
  - **Vertical Continuous Scroll** (เปิดทีละ 1 สมุด)
  - ซูมได้ **50% – 500%** ด้วย Pinch-Zoom 2 นิ้ว (iPad) หรือ `Ctrl + Mouse Wheel` (Windows)
- **Page Overview Modal:**
  - แสดง Thumbnail ของทุกหน้าในสมุดแบบ Grid
  - รองรับ: เพิ่มหน้ากระดาษเปล่า/Template (ต่อท้าย หรือ **แทรกหลังหน้าที่เลือก** รวมถึงแทรกคั่นกลางหน้า PDF ได้), ทำซ้ำหน้า (Duplicate), ลบหน้า (Delete), และลากสลับลำดับหน้า (Drag-to-Reorder)

### 4.3 รายละเอียดการทำงานของเครื่องมือแต่ละตัว (Tool Specifications)

| เครื่องมือ | พฤติกรรมที่ชัดเจน |
|---|---|
| **Fountain Pen** | เส้นความหนายืดหยุ่นด้วย **Adaptive Pressure Input**: ใช้ค่า `pressure` จริงเมื่อ Apple Pencil รุ่นนั้นรองรับ (1st / 2nd / Pro) และสลับเป็น **Velocity Fallback** อัตโนมัติเมื่อเป็น Apple Pencil (USB-C) หรือ Windows Mouse (คงบันทึก `tilt` และ `orientation` ลง JSON เผื่อแปรง Calligraphy ใน v2 แต่ v1 ยังไม่เรนเดอร์เอฟเฟกต์เอียงหัวปากกา) ทำเส้นโค้งเนียนด้วย Quadratic Bezier / Catmull-Rom และสร้าง Polygon Outline แบบ Variable-Width ที่หัว-ท้ายเรียวสวย |
| **Ballpoint Pen** | เส้นความหนาสม่ำเสมอ วาดด้วย Quadratic Bezier พร้อม `StrokeCap.round` และ `StrokeJoin.round` |
| **Highlighter** | เส้นโปร่งแสงปลายตัด (`StrokeCap.square` / flat cap) วาดในเลเยอร์เฉพาะ **ใต้ชั้นหมึกปากกาทึบ** และใช้ `BlendMode.multiply` เพื่อไม่ให้ทับตัวหนังสือ PDF/กระดาษโทนอ่อนจนซีดจาง *(หมายเหตุ: Template กระดาษสีเข้มและโหมดไฮไลต์สำหรับพื้นมืดเลื่อนไป v2)* |
| **Eraser** | มี Popover ให้สลับ 2 โหมด: <br>1. **Stroke Eraser (ค่าเริ่มต้น):** แตะ/ลากผ่านเส้นหรือรูปทรง (`Shape`) ใดลบทั้งชิ้น <br>2. **Precision / Partial Eraser:** ตัดแยกเส้นเวกเตอร์ `Stroke` ออกเป็นเส้นย่อยที่เหลือจริง (sub-strokes) — **ห้ามใช้วิธีวาดสีขาวทับ** เพื่อให้ใช้ได้ดีบนไฟล์ PDF และกระดาษมีเส้น/กริด *(หากลากโดน `Shape` จะลบทั้งรูปทรง เพื่อคง `Shape` เป็นวัตถุ parametric)* |
| **Undo / Redo** | ใช้ Command Pattern เก็บประวัติระดับเซสชัน **>= 50 ขั้น** ครอบคลุมการเพิ่ม/ลบ/แก้ Stroke, Shape, Text Box, Image, การ Transform ด้วย Lasso และคำสั่งจัดการหน้ากระดาษ |
| **Lasso Tool** | ลากวงอิสระ (Freehand Polygon) **จำกัดขอบเขตภายในหน้าเดียว (`pageId`) ใน v1** คัดกรองด้วย Bounding-Box pre-filter + Point-in-Polygon เพื่อเลือก Stroke, Shape, Text Box และ Image พร้อมกัน เมื่อเลือกแล้วแสดง Floating Action Toolbar: **ลากย้าย (Move), ย่อ/ขยายจากมุม (Scale), เปลี่ยนสี (Recolor — เฉพาะ stroke/shape/text), ทำซ้ำ (Duplicate), ลบ (Delete)** *(การย้ายข้ามหน้าเลื่อนไป v2)* |
| **Hold-to-Shape** | ขณะใช้ Pen หรือ Highlighter หากหยุดปลายปากกาค้างในรัศมี **8 pt** เป็นเวลา **~450 ms** เส้นจะ Snap เป็นรูปทรงเวกเตอร์มาตรฐาน: **Line, Rectangle/Square, Circle/Ellipse, Triangle** (วิเคราะห์ด้วย Douglas-Peucker + circularity / corner detection) และสามารถลากปรับจุดปลาย/ขนาดได้ขณะยังไม่ยกปากกา |
| **Text Box** | แตะวางและแก้ไขข้อความแบบ **Box-wide styling** (`TextElement`: ข้อความ, ขนาดฟอนต์, ตัวหนา/เอียง, สี, การจัดวางซ้าย/กลาง/ขวา, ความกว้างกล่อง, ตำแหน่ง — รองรับภาษาไทยและ Emoji เต็มรูปแบบ; inline mixed spans เลื่อนไป v2) ลากย้ายกล่อง และลากขอบปรับความกว้างได้ |
| **Insert Image** | เลือกรูปจาก Photos/Files บน iPad หรือ Files บน Windows (`image_picker` / `file_picker`) คัดลอกเก็บเข้า Local Asset Store และวางเป็น `ImageElement` ที่รองรับลากย้าย, ย่อ/ขยายจากมุม (ล็อกอัตราส่วนเป็นค่าเริ่มต้น) และหมุนได้ |

---

## 5. สถาปัตยกรรมทางเทคนิคและโครงสร้างข้อมูล (Technical Architecture & Data Model)

### 5.1 ระบบพิกัดหน้ากระดาษแบบรวมศูนย์ (Unified Logical Page Coordinate System)
- ทุกหน้ากระดาษใช้หน่วย **PDF Points** (`1 pt = 1/72 inch`) เช่น:
  - A4 แนวตั้ง = `595.28 × 841.89 pt`
  - หน้าจาก PDF = ใช้ค่า `width` และ `height` จริงของหน้านั้นๆ จากไฟล์ PDF ต้นฉบับ
- พิกัดของ Stroke points, Shapes, Text Boxes และ Images ทั้งหมดถูกเก็บเป็นพิกัด **Page-Local (`0..pageWidth`, `0..pageHeight`)** แยกขาดจากความละเอียดจอ (DPI) และระดับการซูม (Zoom Level) ทำให้ลายมือไม่เคยหลุดตำแหน่งจาก PDF และซูมแล้วคมชัดเสมอ

### 5.2 สถาปัตยกรรม Canvas 2 ชั้นเพื่อความลื่น 60–120fps (Per Visible Page)
1. **Committed Static Layer (Cache Layer):**
   - เก็บ `ui.Image` / `ui.Picture` แยกองค์ประกอบ:
     - พื้นหลัง (Template เวกเตอร์ หรือ Tile ความละเอียดสูงจาก `pdfrx`)
     - เลเยอร์ไฮไลต์ (`BlendMode.multiply`)
     - เลเยอร์หมึก/รูปทรง (Opaque Ink & Shapes)
     - เลเยอร์วัตถุ (`ImageElement` และ `TextElement` — Text ที่กำลังโฟกัสแก้ไขใช้ Widget ชั่วคราวทับตำแหน่งเดียวกัน)
   - Re-rasterize เฉพาะเมื่อมีการแก้ไขเนื้อหา หรือเมื่อหยุดซูม (Zoom Settled)
2. **Active Live Layer:**
   - `CustomPainter` น้ำหนักเบา วาดเฉพาะ **Stroke เดียวที่กำลังลากอยู่** หรือกรอบ Transform ของ Lasso ปัจจุบัน ที่ความเร็ว 60–120fps
3. **Page Virtualization & Memory Discipline:**
   - คง High-DPI Raster Cache ไว้เฉพาะหน้าที่อยู่ในหน้าจอ **`[visiblePages ± 1]`** เท่านั้น
   - เมื่อหน้าเลื่อนพ้นหน้าต่างบัฟเฟอร์ ต้องเรียก **`ui.Image.dispose()`** อย่างชัดเจน เพื่อป้องกัน iPadOS OOM Kill บน PDF 100+ หน้า

### 5.3 การรับ Input และระบบกันฝ่ามือ (Input & Palm Rejection)
- ใช้ `Listener` รับอีเวนต์ดิบ (`PointerDownEvent`, `PointerMoveEvent`, `PointerUpEvent`, `PointerCancelEvent`) โดยตรง ไม่ผ่าน `GestureDetector` สำหรับการวาด เพื่อตัด Latency ของ Gesture Arena
- **iPadOS (ค่าเริ่มต้น `"Stylus Only"`):**
  - เฉพาะ `PointerDeviceKind.stylus` และ `invertedStylus` เท่านั้นที่ส่งเข้าเอนจินวาดเขียน
  - `PointerDeviceKind.touch` ถูกเพิกเฉยจากเอนจินวาด และส่งต่อไปยัง Viewport สำหรับซูม/เลื่อน 2 นิ้ว (และใช้แตะปุ่ม UI)
  - มีสวิตช์ `"Draw with Finger"` ในเมนูตั้งค่าสำหรับกรณีฉุกเฉินที่ไม่ได้พก Apple Pencil
- **Windows Desktop (เพื่อความสะดวกในการพัฒนาและทดสอบ):**
  - คลิกซ้ายลาก (`PointerDeviceKind.mouse`) = วาด (จำลองแรงกดจากความเร็วเมาส์)
  - Middle-drag หรือ `Space + Left-drag` = เลื่อนหน้าจอ (Pan)
  - `Mouse Wheel` = เลื่อนแนวตั้ง (Vertical Scroll)
  - `Ctrl + Mouse Wheel` = ซูมเข้า/ออก (Zoom)

### 5.4 โครงสร้างการจัดเก็บข้อมูลแบบ Offline-First (v2 Sync-Ready Schema)

#### A. ฐานข้อมูล Metadata (SQLite ผ่าน `drift` + `sqlite3_flutter_libs`)
ทุกตารางจะมีคอลัมน์มาตรฐานเผื่อ Cloud Sync ใน v2:
- `id` (`TEXT PK`, UUID v4)
- `createdAt` (`INTEGER`, epoch ms UTC)
- `updatedAt` (`INTEGER`, epoch ms UTC)
- `deletedAt` (`INTEGER NULL`, soft-delete tombstone)
- `syncVersion` (`INTEGER`, เริ่มที่ `0`)

ตารางหลัก:
- **`folders`**: `id`, `name`, `parentFolderId` (nullable FK), `colorHex`, + sync columns
- **`notebooks`**: `id`, `folderId` (nullable FK), `title`, `coverStyle`, `defaultPaperTemplate`, `defaultPageWidthPt`, `defaultPageHeightPt`, + sync columns
- **`pages`**: `id`, `notebookId` (FK), `sortOrder` (`INTEGER`), `pageWidthPt`, `pageHeightPt`, `backgroundType` (`template` | `pdf`), `templateType` (nullable), `pdfAssetId` (nullable), `pdfPageIndex` (nullable, 1-based), + sync columns

#### B. ข้อมูลเวกเตอร์รายหน้า (Atomic Versioned JSON)
- พาธไฟล์: `<appDocDir>/notebooks/<notebookId>/pages/<pageId>.json`
- โครงสร้างหลัก:
  ```json
  {
    "schemaVersion": 1,
    "strokes": [],
    "shapes": [],
    "textBoxes": [],
    "images": []
  }
  ```
- บันทึกแบบ **Atomic Write** (เขียนลง `.tmp` แล้วค่อย `rename` ทับไฟล์เดิม) เพื่อกันไฟล์เสียหายหากแอปปิดกะทันหัน
- **กลไก Auto-Save:** บันทึกด้วย **Debounce 500 ms** หลังการแก้ไขล่าสุด และบังคับ flush ทันทีเมื่อเปลี่ยนหน้า, ปิด Editor, หรือแอปเข้าสู่สถานะ `paused` / `inactive`

#### C. ไฟล์ Binary Assets แบบ Immutable
- PDF นำเข้า: `<appDocDir>/assets/pdfs/<assetId>.pdf`
- รูปภาพที่แทรก: `<appDocDir>/assets/images/<assetId>.<ext>`
- ใช้ UUID หรือ SHA-256 เป็น `assetId` (เพื่อรองรับการลดไฟล์ซ้ำ) และใน v1 เมื่อผู้ใช้ยืนยันลบสมุด/หน้า (ยังไม่มีหน้า Trash UI) จะลบไฟล์ข้อมูลและรัน **Unreferenced Asset GC** เพื่อคืนพื้นที่จัดเก็บทันที (คงคอลัมน์ `deletedAt` ไว้ใน schema เพื่อเตรียมพร้อมสำหรับ Trash UI & Cloud Sync ใน v2)

### 5.5 PDF Rendering, Flattened PDF Export และ Backup Archive
- **การเรนเดอร์ PDF ในแอป:** `pdfrx` (Native PDFium บนทั้ง Windows และ iPadOS) — v1 รองรับ **1 ไฟล์ PDF ต่อสมุด** และแจ้งเตือนปฏิเสธอย่างสุภาพหากเป็น PDF ที่มีรหัสผ่าน (schema `pages.pdfAssetId` เผื่อ multi-PDF ไว้สำหรับ v2 แล้ว)
- **Flattened PDF Export (ใช้แพ็กเกจ Dart `pdf` — ไม่ต้องใช้ไลบรารี Commercial):**
  - หน้า Template: วาดพื้นหลังกระดาษโทนอ่อนเป็น **Vector** คมชัดโดยตรง
  - หน้า PDF เดิม: เรนเดอร์พื้นหลังด้วย `pdfrx` ที่ความละเอียดระดับสิ่งพิมพ์ (**216–300 DPI**) วางเป็นพื้นหลังหน้า PDF
  - เส้นหมึก, ไฮไลต์ และรูปทรงของผู้ใช้: วาดทับลงไปเป็น **Vector แท้** ในขนาดหน้า (`pageWidthPt × pageHeightPt`) เดียวกัน
  - **Text Box (ภาษาไทย/สระลอย/Emoji):** เรนเดอร์เป็น **เลเยอร์ภาพโปร่งใสความละเอียด 300 DPI ด้วยเอนจิน Flutter เอง** แล้ววางทับตามพิกัดหน้ากระดาษ เพื่อให้วรรณยุกต์ไทยและ Emoji แสดงผลตรงหน้าจอ 100% โดยไม่ติดข้อจำกัดขาด HarfBuzz shaping ของแพ็กเกจ Dart `pdf` *(แลกกับการที่ข้อความ Text Box ในไฟล์ PDF ที่ Export จะเลือกคัดลอกไม่ได้)*
  - รูปภาพ (`ImageElement`): วางทับตามพิกัด ขนาด และมุมหมุนเดิม
- **ไฟล์สำรอง/กู้คืน (`.noteeiei.zip` ด้วยแพ็กเกจ `archive`):**
  - รองรับทั้ง **Export รายสมุด** และ **Full Library Backup** (เก็บทั้งคลังก่อน Sideloadly ครบ 7 วัน)
  - บรรจุ: `manifest.json` (`schemaVersion`, `scope`: `notebook` | `library`, `exportedAt`), `metadata.json` (folders/notebooks/pages ที่เกี่ยวข้อง), ไฟล์ `pages/*.json`, และไฟล์ `assets/pdfs/*` + `assets/images/*` ที่ถูกอ้างอิง
  - **กฎเมื่อ Restore แล้ว UUID ชนกับของเดิม:** ค่าเริ่มต้นคือ **"นำเข้าเป็นสำเนาใหม่ (Clone with new UUIDs)"** (remap ความสัมพันธ์ DB/JSON/Asset ครบ) พร้อมตัวเลือก **"แทนที่ของเดิม (Overwrite)"** ในหน้ายืนยัน — **ห้ามเขียนทับข้อมูลเดิมโดยไม่ถามผู้ใช้**

### 5.6 State Management และโครงสร้างโฟลเดอร์โปรเจกต์
- **State Management:** `flutter_riverpod`
- **โครงสร้างแบบ Feature-First:**
  ```text
  lib/
    core/
      theme/       # Adaptive Light/Dark UI chrome tokens
      storage/     # Drift DB, Atomic JSON store, Asset store, Backup zip service
      geometry/    # Coordinate transforms, Bezier/Catmull-Rom, Douglas-Peucker, hit-testing
      models/      # Immutable DTOs (Stroke, Shape, TextElement, ImageElement, PageModel)
    features/
      library/     # Folders, Notebooks grid/list, Import/Export/Restore flows
      editor/
        canvas/    # Two-layer painter, Viewport zoom/pan, Virtualized page list
        ink/       # Fountain/Ballpoint/Highlighter renderers, velocity fallback
        tools/     # Eraser (stroke & partial split), Lasso, Hold-to-Shape, Text, Image
        pdf/       # pdfrx controller, tile cache, Flattened PDF exporter
        history/   # Command-pattern Undo/Redo stack
        pages/     # Page Overview modal, reorder/insert/duplicate/delete
  ```

### 5.7 Windows -> iPad CI/CD & Sideload Pipeline
- สร้าง Workflow ไฟล์ **`.github/workflows/ios-unsigned-ipa.yml`** (ใช้กับ **Public GitHub repo** ทำให้ `macos-latest` ฟรีไม่จำกัด):
  1. Checkout โค้ด & ตั้งค่า Flutter เวอร์ชันที่ตรงกับโปรเจกต์ (`3.47.8` stable)
  2. รัน `flutter pub get` และ `flutter test`
  3. รัน `flutter build ios --release --no-codesign`
  4. แพ็ก `build/ios/iphoneos/Runner.app` ลงโฟลเดอร์ `Payload/Runner.app` แล้วบีบอัดเป็น **`NoteEiei-unsigned.ipa`**
  5. อัปโหลดเป็น GitHub Actions Artifact
- **การลงเครื่อง iPad จาก Windows:** ดาวน์โหลด `NoteEiei-unsigned.ipa` → ใช้โปรแกรม **Sideloadly** บน Windows เซ็นด้วย Apple ID ฟรีแล้วส่งลง iPad ผ่านสาย USB หรือ Wi-Fi (ต้อง Refresh ทุก 7 วัน — แนะนำให้ Export **Full Library Backup `.noteeiei.zip`** สำรองสม่ำเสมอ)

---

## 6. การตัดสินใจทางเทคนิคที่เราเลือกไว้ให้ (Engineering Calls Made) & สิ่งที่ปล่อยให้ผู้พัฒนาลงรายละเอียด

### การตัดสินใจที่เราเลือกไว้ (ผู้ใช้สามารถตรวจสอบหรือขอปรับแก้ได้)
1. **ชุดแพ็กเกจหลัก:** `flutter_riverpod` (state), `drift` + `sqlite3_flutter_libs` (SQLite), `pdfrx` (PDFium rendering), `pdf` (Flattened PDF export), `archive` (`.noteeiei.zip`), `file_picker` / `image_picker` (นำเข้า PDF & รูปภาพ), `uuid` (UUID v4)
2. **หน่วยพิกัดมาตรฐาน:** PDF Points (`1 pt = 1/72 inch`) เก็บแบบ page-local เพื่อความแม่นยำร่วมกันระหว่างหน้าจอ iPad, Windows และการ Export PDF
3. **วิธีวาดไฮไลต์:** แยกเลเยอร์ไว้ใต้ชั้นหมึกทึบและใช้ `BlendMode.multiply` เพื่อให้อ่านตัวหนังสือใน PDF ชัดเจน
4. **การบันทึกเวกเตอร์:** Atomic JSON รายหน้า + Debounce 500 ms แทนการยัดจุดหมึกทั้งหมดลง SQLite โดยตรง (ช่วยให้เปิดหน้าเร็ว, Git/debug ง่าย และส่งออกสำรองเป็นไฟล์ได้ตรงๆ)
5. **การส่งออกหน้า PDF ที่มีลายมือ & ภาษาไทย:** เรนเดอร์พื้นหลัง PDF เดิมที่ 216–300 DPI + วาดลายมือ/ไฮไลต์/รูปทรงเป็นเวกเตอร์แท้ + เรนเดอร์ Text Box (ไทย/Emoji) เป็นภาพโปร่งใส 300 DPI จากเอนจิน Flutter (ตามการตัดสินใจของผู้ใช้เพื่อให้วรรณยุกต์ไทยตรงหน้าจอ 100%)
6. **คีย์ลัดทดสอบบน Windows:** คลิกซ้ายวาด, `Space + Left-drag` หรือ Middle-drag เลื่อน, `Mouse Wheel` เลื่อนแนวตั้ง, `Ctrl + Mouse Wheel` ซูม
7. **การปรับปรุงจาก Builder Check (Minor Engineering Calls — ตรวจสอบ/ปรับแก้ได้):**
   - **Adaptive Pressure + `tilt`:** บันทึก `tilt`/`orientation` ลง JSON ไว้ แต่ v1 เรนเดอร์ความหนาเส้นด้วย `pressure` เมื่ออุปกรณ์รองรับ และ fallback เป็นความเร็วอัตโนมัติสำหรับ Apple Pencil (USB-C) / เมาส์
   - **Text Box styling:** ใช้ **box-wide styling** ใน v1 (inline mixed spans เลื่อนไป v2)
   - **Eraser บน `Shape`:** ทั้ง Stroke Eraser และ Partial Eraser จะลบ `Shape` ทั้งชิ้น เพื่อคง `Shape` เป็น parametric เวกเตอร์
   - **ขอบเขต Lasso:** จำกัดการย้าย/แก้ไขภายในหน้าเดียว (`pageId`) ใน v1
   - **PDF scope:** จำกัด 1 PDF ต่อสมุดใน v1 และปฏิเสธ PDF ที่มีรหัสผ่านพร้อมแจ้งเตือนสุภาพ (schema เผื่อ multi-PDF ไว้แล้ว)
   - **การลบข้อมูล vs Trash UI:** v1 ยืนยันลบแล้วลบจริงพร้อม Asset GC เพื่อคืนพื้นที่ PDF (คงคอลัมน์ `deletedAt` ไว้ใน schema สำหรับ Trash/Sync ใน v2)
   - **Backup/Restore conflict:** รองรับทั้งรายสมุดและทั้งคลังสมุด เมื่อ UUID ชนกันใช้ **Clone with new UUIDs** เป็นค่าเริ่มต้น พร้อมตัวเลือก Overwrite ในหน้ายืนยัน
   - **Template & Highlighter:** v1 เน้น Template กระดาษโทนอ่อนที่เข้ากับ `BlendMode.multiply` (กระดาษสีเข้มเลื่อนไป v2)

### สิ่งที่ปล่อยให้ผู้พัฒนาตัดสินใจในขั้นลงมือ (Left to the Builder)
- รายละเอียด micro-animation ภายในกรอบ `130–180 ms` (เคารพ reduced motion) และการเลือกชุดเวกเตอร์ไอคอนให้สอดคล้องกันทั้งแอป (ตามโทเคนและกฎใน `design-system/noteeiei/MASTER.md`)
- ค่าพารามิเตอร์จูนเส้น (เช่น `epsilon` ของ Douglas-Peucker, สัมประสิทธิ์แรงกด-ความกว้างปากกาหมึกซึม, tolerance ของ Stroke Eraser / Partial Eraser)
- การแบ่งไฟล์ย่อยของ Widget และ Provider ภายในแต่ละ feature
- รายละเอียดการจัดชุด Unit Tests และ Widget Tests (ตราบเท่าที่ครอบคลุมเรขาคณิต, Eraser split, Undo/Redo, Serialization และ Backup/Restore)

---

## 7. แผนการทำงานทีละขั้น (5-Milestone Roadmap — เริ่มต้นอย่างไร?)

แผนนี้ตอบคำถามตั้งต้นว่า *"ควรเริ่มทำอย่างไร"* โดยเรียงลำดับเพื่อลดความเสี่ยงตั้งแต่ต้น (โดยเฉพาะการพิสูจน์ว่า `.ipa` จาก Windows ขึ้น iPad จริงได้ก่อนลงแรงเขียนฟีเจอร์เต็ม)

- **Milestone 0 — เตรียมเครื่อง & ทดสอบท่อส่งลง iPad (Setup & End-to-End Smoke Test)**
  - ติดตั้ง `"Desktop development with C++"` ใน Visual Studio Installer และรัน `flutter doctor` ให้ผ่าน
  - สร้างโปรเจกต์ Flutter (`flutter create`) และตั้งค่า GitHub Actions (`.github/workflows/ios-unsigned-ipa.yml`)
  - ทดสอบบิลด์แอปหน้า Canvas เปล่าๆ เป็น `NoteEiei-unsigned.ipa` แล้วลงบน **iPad จริงผ่าน Sideloadly** เพื่อยืนยัน Pipeline, การรับ `PointerDeviceKind.stylus` (แยกนิ้ว/ปากกา), และตรวจจับแรงกด (ถ้ามี) / Velocity Fallback (กรณี Apple Pencil USB-C)
- **Milestone 1 — แกนหลัก Canvas & ระบบเขียนลื่น (Core Canvas & Smooth Stylus Engine)**
  - ระบบพิกัด PDF Points + Canvas 2 ชั้น + Virtualized Page View (Template: Blank/Ruled/Grid/Dotted)
  - Fountain Pen, Ballpoint Pen, Highlighter (`BlendMode.multiply`), Eraser (Stroke + Partial vector split)
  - Undo/Redo (>= 50 ขั้น), Pinch-Zoom/Pan (50%–500%), Palm Rejection + Windows controls
- **Milestone 2 — คลังสมุด หลายหน้า และการบันทึกออฟไลน์ (Library, Multi-Page & Persistence)**
  - Drift SQLite (`folders`, `notebooks`, `pages` พร้อม sync columns)
  - Library Screen (CRUD โฟลเดอร์และสมุด), Page Overview (เพิ่ม/แทรก/ทำซ้ำ/ลบ/สลับลำดับ)
  - Atomic JSON Auto-Save (debounce 500 ms + lifecycle flush) และ `.noteeiei.zip` Backup/Restore
- **Milestone 3 — นำเข้า & ส่งออก PDF (PDF Import & Flattened Export)**
  - เชื่อมต่อ `pdfrx` พร้อม `[visible ± 1]` cache และ `ui.Image.dispose()`
  - ทดสอบแทรกหน้ากระดาษโน้ตคั่นกลางหน้า PDF และการตรงตำแหน่งของลายมือทุกระดับการซูม
  - ส่งออก Flattened PDF ด้วยแพ็กเกจ `pdf` (Template/PDF bg + Vector overlay)
- **Milestone 4 — เครื่องมือครบเครื่อง (Power Tools)**
  - Lasso Tool (Move / Scale / Recolor / Duplicate / Delete)
  - Hold-to-Shape (Line / Rectangle / Circle-Ellipse / Triangle)
  - Text Box (Rich Text พื้นฐาน) และ Insert Image (ลาก/ย่อขยาย/หมุน)
- **Milestone 5 — จูนประสิทธิภาพบน iPad จริง & ขัดเกลา Portfolio (Performance & Polish)**
  - Benchmark ด้วยไฟล์ PDF 100+ หน้า และหน้าที่มี 1,000+ เส้นบน iPad จริง (เป้า **60 fps ขั้นต่ำ / 120 fps บน ProMotion** และคุม RAM ให้อยู่ในเกณฑ์ปลอดภัย)
  - ปรับแต่ง UI Light/Dark chrome และสร้าง `README.md` ระดับ Portfolio พร้อมแผนภาพสถาปัตยกรรมและวิดีโอ/ภาพตัวอย่าง
