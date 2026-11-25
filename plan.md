# ReLang — Implementation Plan

## 1. Overview & Goal
**ReLang** เป็นแอปพลิเคชันขนาดเล็กบน macOS (Menu Bar Utility) เขียนด้วย **Swift** (SwiftPM Executable, target `macOS 13+`, Swift 6.4) สำหรับแก้ปัญหาการลืมเปลี่ยนภาษาก่อนพิมพ์

เมื่อผู้ใช้กดปุ่ม **Caps Lock สองครั้งติดกัน (Double-Tap)** แอปจะทำงานตามลำดับ 3 ขั้นตอน:
1. **ส่ง Backspace** ลบข้อความที่พิมพ์ผิดล่าสุดตามจำนวนปุ่มที่บันทึกไว้ใน buffer
2. **สลับภาษาคีย์บอร์ดของ macOS (`EN <-> TH`)** ผ่าน Carbon TIS
3. **Replay ปุ่มที่กดในอดีต** (`keyCode` + `Shift` state) กลับเข้าไปใหม่ด้วย `CGEvent` เพื่อให้ macOS แปลเป็นตัวอักษรของภาษาใหม่โดยอัตโนมัติ (เช่น พิมพ์ `"อรกำน"` -> กด Caps Lock 2 ครั้ง -> ลบ 5 ตัว -> สลับเป็น EN -> replay ปุ่ม `v, i, d, e, o` -> ได้ `"video"`)

---

## 2. Core Mechanism, Assumptions & Tradeoffs
- **Keystroke Recording (`TypingBuffer`):**
  - บันทึก raw physical keystrokes (`keyCode: UInt16`, `isShifted: Bool`) ผ่าน `CGEventTap`
  - รองรับ Backspace เพื่อ pop keystroke ล่าสุดออกจาก buffer ทีละปุ่ม
  - รีเซ็ต buffer อัตโนมัติเมื่อกด `Enter/Return`, Arrow/Navigation keys, `Escape`, `Tab`, `Option+Backspace` / `Cmd+Backspace`, Cmd/Ctrl shortcuts, คลิกเมาส์, หรือสลับแอป; จำกัดความยาว buffer สูงสุด เช่น 200 keystrokes
- **ข้อดีของการ Replay แทน `NSPasteboard` + ตารางแปลง:**
  - ไม่แตะต้อง Clipboard ของผู้ใช้เลย (ไม่มีปัญหาข้อมูลใน clipboard หายหรือ race condition ตอน restore)
  - ไม่ต้องดูแลตาราง mapping ตัวอักษรเอง และรองรับทุก layout ที่เปิดใช้ใน macOS โดยอัตโนมัติ (ทั้ง Kedmanee, Pattachote, ABC, US, ฯลฯ)
  - จำนวน Backspace ตรงกับจำนวน physical keystrokes แบบ 1:1 (แก้ปัญหาสระ/วรรณยุกต์ไทยกับ `String.count` ไปในตัว)
  - สามารถคง `TypingBuffer` ไว้หลัง replay เพื่อให้กด Caps Lock 2 ครั้งซ้ำเพื่อสลับกลับไปมาได้ทันที
- **Tradeoff:** ใช้งานได้กับข้อความที่เพิ่งพิมพ์ต่อเนื่อง (อยู่ใน buffer) เท่านั้น ไม่รองรับการคลุมดำข้อความเก่าที่พิมพ์ไว้นานแล้วมาแปลง (เหมาะสมกับเป้าหมายหลักและทำให้โค้ดเรียบง่ายตาม `karpathy-guidelines`)
- **สิทธิ์ระบบ & การตั้งค่า macOS:**
  - ต้องใช้สิทธิ์ **Accessibility** (สำหรับ `CGEventTap` และการส่ง synthetic keystrokes)
  - ควรปิดตัวเลือก *"Use the Caps Lock key to switch to and from ABC"* ใน System Settings > Keyboard > Input Sources เพื่อไม่ให้ชนกับการทำงานของแอป
  - กด Caps Lock 1 ครั้งทำงานปกติ; กด 2 ครั้งภายใน `350ms` เพื่อลบ-สลับภาษา-replay (เมื่อเริ่มจาก Caps Lock OFF การกด 2 ครั้งจะทำให้สถานะ Caps Lock กลับมาเป็น OFF พอดี)

---

## 3. Proposed File Structure

```text
ReLang/
├── Package.swift
├── Sources/ReLang/
│   ├── DoubleTapDetector.swift      # Pure state machine ตรวจจับ double-tap Caps Lock
│   ├── TypingBuffer.swift           # Pure buffer เก็บ [RecordedKeystroke] (keyCode + isShifted)
│   ├── InputSourceSwitcher.swift    # Carbon TIS wrapper สลับ input source ระหว่าง EN <-> TH
│   ├── KeystrokeReplayer.swift      # ส่ง Backspace N ครั้ง -> สลับภาษา -> replay keystrokes
│   ├── EventMonitor.swift           # Global CGEventTap (keyDown, flagsChanged, mouseDown)
│   └── ReLang.swift                 # @main Menu Bar app + NSWorkspace app-switch observer
└── Tests/ReLangTests/
    ├── DoubleTapDetectorTests.swift
    └── TypingBufferTests.swift
```

รายละเอียดแต่ละไฟล์:
1. **`Sources/ReLang/DoubleTapDetector.swift`** — Pure `struct` ตรวจสอบระยะห่างระหว่างการกด Caps Lock (`0.35s` threshold) พร้อม cooldown หลังตรวจพบ double-tap เพื่อป้องกันการกดครั้งที่ 3 ทริกเกอร์ซ้ำ
2. **`Sources/ReLang/TypingBuffer.swift`** — Pure `struct` เก็บ `[RecordedKeystroke]` (`keyCode: UInt16`, `isShifted: Bool`), จัดการ `append`, `backspace`, `clear`, และ `maxLength` (200) แยกออกมาเพื่อให้ unit test ได้ 100%
3. **`Sources/ReLang/InputSourceSwitcher.swift`** — Wrapper บน `Carbon` (`TISCopyInputSourceList`, `TISCopyCurrentKeyboardInputSource`, `TISSelectInputSource`) เพื่อสลับ input source ระหว่าง EN <-> TH
4. **`Sources/ReLang/KeystrokeReplayer.swift`** — ส่ง synthetic Backspace `N` ครั้ง -> รอ input source อัปเดตสั้นๆ -> replay `[RecordedKeystroke]` ด้วย `CGEvent` พร้อมติด tag `eventSourceUserData` ของ ReLang
5. **`Sources/ReLang/EventMonitor.swift`** — `CGEvent.tapCreate` ดัก `.keyDown`, `.flagsChanged`, `.leftMouseDown`, `.rightMouseDown`: บันทึก printable keystrokes (รวม Space), จัดการ Backspace/reset keys, ส่ง Caps Lock ให้ `DoubleTapDetector`, ข้าม synthetic events ที่มี tag ของ ReLang, ตรวจ `AXIsProcessTrustedWithOptions`, และ auto re-enable เมื่อ `.tapDisabledByTimeout` / `.tapDisabledByUserInput`
6. **`Sources/ReLang/ReLang.swift`** — `@main` รัน `NSApplication` แบบ `.accessory` (Menu Bar only, ไม่มี Dock icon), `NSStatusItem` แสดงสถานะ/สิทธิ์ + ปุ่ม `Quit`, และ `NSWorkspace` observer เพื่อ reset buffer เมื่อสลับแอป
7. **`Tests/ReLangTests/`** — Unit tests ด้วย Swift Testing (`@Test`, `#expect`) ครอบคลุม `DoubleTapDetector` และ `TypingBuffer` (`append`, `backspace`, `clear`, `maxLength`, `isShifted`)

---

## 4. Implementation Phases & Verification Criteria

### Phase 1 — Pure Core Logic + Unit Tests
- **งาน:** สร้าง `DoubleTapDetector.swift`, `TypingBuffer.swift` และ unit tests ทั้ง 2 ไฟล์
- **Verify:** รัน `swift test` ผ่าน 100%

### Phase 2 — Input Source Switcher & Keystroke Replayer
- **งาน:** สร้าง `InputSourceSwitcher.swift` (Carbon TIS) และ `KeystrokeReplayer.swift` (synthetic Backspace + post-switch delay + keystroke replay)
- **Verify:** `swift build` ผ่าน และทดสอบสลับภาษาพร้อม replay ปุ่มใน TextEdit หรือ Notes

### Phase 3 — Global Event Monitor (`CGEventTap`)
- **งาน:** สร้าง `EventMonitor.swift` ดัก Caps Lock double-tap + บันทึก `keyCode`/`isShifted` + reset on click/navigation/shortcuts + filter synthetic events
- **Verify:** พิมพ์ `"อรกำน"` แล้วกด Caps Lock 2 ครั้ง -> ลบ 5 ตัว + สลับเป็น EN + replay ได้ `"video"` และกด 2 ครั้งซ้ำสลับกลับเป็น `"อรกำน"` ได้

### Phase 4 — Menu Bar App Integration & Edge Cases
- **งาน:** เชื่อมทุกส่วนใน `ReLang.swift` (`NSStatusItem`, app-switch buffer reset, permission check, ปุ่ม `Quit`)
- **Verify:** `swift build && swift test` ผ่าน, เปิดแอปแล้วเห็นไอคอนบน Menu Bar โดยไม่มี Dock icon, และทดสอบใช้งานข้ามหลายแอป (Browser, Notes, Terminal, Chat apps)

### Phase 5 (Optional / Later) — Packaging
- **งาน:** แพ็กเป็น `ReLang.app` พร้อม `Info.plist` (`LSUIElement = true`) และ Login Item / LaunchAgent ถ้าต้องการ

---

## 5. Known macOS Pitfalls to Watch
- **Input Source Switch Propagation Delay:** `TISSelectInputSource` return ทันที แต่ระบบ/แอปปลายทางอาจใช้เวลา `20–50ms` กว่า layout ใหม่จะมีผลกับ synthetic `CGEvent` — ควรหน่วงเวลาสั้นๆ หลังสลับภาษา และสร้าง `CGEventSource` ใหม่หลังสลับภาษา (หรือใช้ `nil`) พร้อมปรับ inter-key delay เล็กน้อย (`2–5ms`) หากแอป Electron/Web รับ event ไม่ทัน
- **Synthetic Event Self-Trigger Loop:** ต้องติด tag `eventSourceUserData` คงที่ให้กับ `CGEvent` ที่ ReLang สร้าง และข้าม event ที่มี tag นี้ใน `EventMonitor`
- **Explicit Modifier Flags on Replay:** ตั้ง `event.flags = keystroke.isShifted ? .maskShift : []` อย่างชัดเจน เพื่อไม่ให้ flag ค้าง (เช่น `.maskAlphaShift` จาก Caps Lock หรือ modifier อื่น) ปนเข้าไปตอน replay
- **Non-Printable / Modifier-Chord Key Filtering:** บันทึกเฉพาะปุ่มที่พิมพ์ตัวอักษรได้ (printable ANSI keycodes + Space) โดยไม่ติด `Cmd`/`Ctrl`/`Opt` และ reset buffer เมื่อมีการกด shortcut หรือ `Opt/Cmd + Backspace`
- **Secure Input Fields (Password Fields):** macOS ปิดกั้น `CGEventTap` ในช่องรหัสผ่านโดยอัตโนมัติ — buffer จะไม่เก็บข้อมูลรหัสผ่านและต้องรองรับกรณี tap ถูก disable/skip อย่างปลอดภัย
- **`.flagsChanged` Caps Lock Pattern & Swift 6 Concurrency:** ตรวจสอบ event pattern บนคีย์บอร์ดจริง และจัดการ `Unmanaged` pointer / concurrency isolation ให้เข้ากับ `ApproachableConcurrency` ใน `Package.swift`
- **Permission Identity:** การรันผ่าน `swift run` ใช้สิทธิ์ Accessibility ของ Terminal/IDE ส่วน `.app` bundle จะแยกสิทธิ์เป็นของแอปเอง
