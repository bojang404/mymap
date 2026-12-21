# MyMap — บันทึกความคืบหน้า (Progress Log)

## 2026-12-21 — Release v1.1.0 + ติดตั้งผ่าน USB

### สรุปงานที่เสร็จแล้ว
- ตรวจสอบโครงสร้างโปรเจกต์ `D:\Project\MyMap` (Flutter + Drift/SQLite + MapLibre + Apps Script sync)
- รันชุดทดสอบ `flutter test` ผ่านทั้งหมด **48 tests**
- บิลด์ Release APK แบบ `--split-per-abi` เวอร์ชัน **1.1.0+5** (versionCode `2005`) สำเร็จครบ 3 ABI
  - ใช้ `--dart-define` สำหรับ `SYNC_WEBAPP_URL`, `SYNC_API_KEY`, `MAP_PACKS_BASE_URL`, `LONGDO_API_KEY` (ค่าจริงไม่ได้เก็บใน repo)
  - ตรวจลายเซ็นด้วย Release Keystore `org.phnc.mymap` ผ่าน
- สร้างแท็ก `v1.1.0` ที่ commit `751056374943d126e8ed469a277ab0bb157a8b96`
- เผยแพร่ GitHub Release (Published): https://github.com/bojang404/mymap/releases/tag/v1.1.0
  - `MyMap-v1.1.0-arm64-v8a.apk` (41,180,238 bytes)
  - `MyMap-v1.1.0-armeabi-v7a.apk` (36,238,996 bytes)
  - `MyMap-v1.1.0-x86_64.apk` (42,921,183 bytes)
  - `SHA256SUMS.txt`
- ติดตั้งผ่าน USB (`adb install -r`) บน vivo V2231 (Android 15, arm64-v8a) สำเร็จ
  - ยืนยันในเครื่อง: `versionName=1.1.0`, `versionCode=2005`

### ไฟล์บิลด์ในเครื่อง
- `build/release-v1.1.0/` — APK ทั้ง 3 ตัว + `SHA256SUMS.txt`

### หมายเหตุสำหรับรอบถัดไป
- ตอนบิลด์มีคำเตือนจาก Flutter ว่า plugin `flutter_tts` และ `share_plus` ยังใช้ Kotlin Gradle Plugin แบบเดิม (อนาคตอาจต้องอัปเดตเวอร์ชัน)
- ก่อนออกรีลิสใหม่: อัปเดต `version` ใน `pubspec.yaml`, รัน `flutter test`, บิลด์ด้วย `--split-per-abi` พร้อม `--dart-define` ทั้ง 4 ค่า, เปลี่ยนชื่อไฟล์ APK เป็น `MyMap-vX.Y.Z-<abi>.apk`, สร้าง `SHA256SUMS.txt`, แล้ว `gh release create`
- หลีกเลี่ยงการบันทึก API key / Web App URL / รหัสผ่าน keystore ลงในไฟล์ที่ถูก commit
