# Claude Usage

แอป menu bar และ widget บน macOS สำหรับแสดงการใช้งานเทียบกับ limit ของแผน Claude (session 5 ชั่วโมง, รายสัปดาห์, รายสัปดาห์แยกโมเดล) พร้อมเวลาที่ limit จะรีเซ็ต

## ติดตั้ง

```bash
scripts/install.sh            # build แล้วติดตั้งที่ ~/Applications/ClaudeUsage.app และเปิดแอป
```

จากนั้นคลิกขวาที่ desktop → **Edit Widgets…** → ค้นหา **Claude Usage** แล้วเลือกขนาด small หรือ medium

ข้อกำหนด: macOS 14 ขึ้นไป, Xcode, และ Claude Code CLI ที่ล็อกอินด้วยบัญชี claude.ai (`claude` → `/login`)

## การทำงาน

```
Claude Code CLI ──get_usage──▶ ClaudeUsage.app (menu bar) ──usage.json──▶ ClaudeUsageWidget (sandboxed)
```

- แอปเรียก `claude -p` ในโหมด stream-json แล้วส่ง control request `get_usage` หนึ่งรายการทุก 5 นาที (ปรับได้ 2/5/15 นาที) ไม่มีการส่งข้อความถึงโมเดล จึงไม่ใช้โควตา
- CLI เป็นผู้อ่าน credential และติดต่อ Anthropic เอง แอปนี้ไม่อ่าน Keychain และไม่เห็น OAuth token
- ผลลัพธ์ถูกเขียนที่ `~/Library/Application Support/ClaudeUsage/usage.json` (สิทธิ์ 0600) มีเฉพาะเปอร์เซ็นต์ เวลารีเซ็ต และชื่อแผน
- Widget อยู่ใน sandbox ไม่มีสิทธิ์ network และอ่านได้เฉพาะโฟลเดอร์ข้างต้นแบบ read-only

## ข้อจำกัด

- `get_usage` เป็นส่วนของ control protocol ของ Claude Code ที่ไม่มีเอกสารรับรองรูปแบบข้อมูล (ทดสอบกับ v2.1.170) การอัปเดต CLI อาจทำให้ต้องแก้ `Shared/UsageParser.swift`
- แอปเซ็นแบบ ad-hoc (ไม่มี Apple Developer ID) ใช้ได้เฉพาะเครื่องที่ build เอง ไม่เหมาะสำหรับแจกจ่าย
- หากแอปไม่ได้ทำงาน widget จะแสดงข้อมูลล่าสุดที่มี โดยเวลาที่มุมขวาบนจะเป็นสีส้มเมื่อข้อมูลเก่ากว่า 30 นาที
- ระบุตำแหน่ง CLI เองได้ด้วย `defaults write dev.local.ClaudeUsage claudePath /path/to/claude`

## พัฒนา

```bash
swift test                    # ทดสอบ model และ parser ใน Shared/
open ClaudeUsage.xcodeproj    # แก้ไขใน Xcode
```

| โฟลเดอร์ | เนื้อหา |
|---|---|
| `Shared/` | model, parser, ที่เก็บ snapshot, view ที่ใช้ร่วมกัน (compile เข้าทั้งสอง target) |
| `ClaudeUsage/` | แอป menu bar: เรียก CLI, ตั้งเวลา poll, เมนู |
| `ClaudeUsageWidget/` | WidgetKit extension |
| `Config/` | Info.plist และ entitlements ของ widget |

## ถอนการติดตั้ง

```bash
pkill -x ClaudeUsage; rm -rf ~/Applications/ClaudeUsage.app ~/Library/Application\ Support/ClaudeUsage
```
