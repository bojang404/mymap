# บันทึกความคืบหน้า & แผนเชื่อมต่อ Court Pin Map (v74 → v75) ↔ MyMap (v1.3.2+14)

> อัปเดตล่าสุด: 28 ธันวาคม 2569  
> เว็บแอป (Production): https://court-pin-map.vercel.app (`court-pin-map-v74`)  
> Supabase Project: `https://tkgwyodlexminnapcatj.supabase.co`  
> MyMap ล่าสุด: **`v1.3.2+14`** (https://github.com/bojang404/mymap/releases/tag/v1.3.2 · ผ่าน 74/74 unit tests)

---

## 1. สถานะฝั่ง MyMap (`v1.3.2+14` — เสร็จสมบูรณ์ครบทุกข้อแล้ว ✅)

### สิ่งที่ MyMap รองรับเต็มรูปแบบสำหรับการเชื่อมต่อกับ Court Pin Map
1. **ซิงก์ 2 ทางกับ `public.delivery_records` (`lib/core/sync/supabase_sync_service.dart`):**
   - รองรับ `sb_publishable_...` และ JWT `anon` key
   - ส่ง/รับครบทุกคอลัมน์: `id` (UUID), `black_case_number`, `red_case_number`, `due_date` (`YYYY-MM-DD`), `party_name`, `party_role`, `document_type`, `delivery_status` (ตรงกันทั้ง 5 สถานะ), `lat`, `lng`, `house_no`, `moo`, `soi`, `road`, `subdistrict`, `district`, `province`, `note`, `officer_name`, `image_url`, **`image_url_2`**, `updated_at`
   - **รูปถ่าย 2 ใบ (`image_url` + `image_url_2`)**: ย่อขนาด `640 px` · คุณภาพ `68%` JPEG ประทับลายน้ำเฉพาะ `วันที่ พ.ศ. + พิกัด + บ้านเลขที่` (ไม่ใส่เวลา) ส่งแบบ non-clobbering (ไม่ลบรูปเดิมบน Court Pin Map ถ้าในเครื่องไม่มีรูปใหม่)
   - **Process-Wide Static Single-Flight Lock**: กันซิงก์ชนกันเมื่อมีการเช็คอิน + กลับมาออนไลน์ + เปิดจอกลับเข้าแอป (`AppLifecycleState.resumed`) พร้อมกัน
2. **ซิงก์ `public.village_overrides` (`lib/core/court/village_leader_store.dart`):**
   - ดึงพิกัดหมู่บ้าน + ซอย/ถนน + **`leaders` (`jsonb` array ของ `{name, role/title, phone/tel}`)** เก็บออฟไลน์
   - แสดงปุ่ม **📞 โทรผู้นำหมู่บ้าน** 1 แตะ ทั้งบนหน้าเช็คอินส่งหมาย (`CourtDeliveryCheckInSheet`) และแผ่นรายละเอียดหมุดบ้าน (`_showPinBottomSheet`)
3. **แจ้งเตือนวันครบกำหนด (`due_date`) & อัตราค่านำหมาย 1 ม.ค. 2570 (`lib/core/court/court_allowance_calculator.dart`):**
   - พอร์ตตารางอัตราและกติกาจาก `court-pin-map/js/allowance.js` ครบ 100% (8 อำเภอ 62 ตำบล + เมืองพล 350/500 + หนองสองห้องรายหมู่ 700/800 + กติกา +100/0 บ.)
   - แสดงป้าย `⏰ เลยกำหนด / ครบกำหนดวันนี้ / เหลือ ≤3 วัน` และ `💰 XXX บ.` บนป้ายภารกิจลอย, หน้าเช็คอิน, แผ่นหมุดบ้าน, และการ์ดสรุปค่านำหมายบนหน้าสรุปงาน (`SummaryTab`)
4. **Post-Save Quick Flow (`lib/features/map/map_screen.dart`):**
   - หลังบันทึกผลปิดหมาย มีปุ่ม **🧭 นำทางไปจุดถัดไปทันที** และ **👥 เพิ่มคู่ความอีกคนในคดีเดิม (+100 บ.)** (ส่ง `initialRefCode` เลขคดีดำ/แดง + ที่อยู่ + พิกัดมาครบ และ Auto-Sync ทันทีหลังบันทึก)
5. **Zero-Config Deep Link Setup (`mymap://setup?url=...&key=...&officer=...`):**
   - ลงทะเบียนใน `AndroidManifest.xml`, `MainActivity.kt`, `ShareIntentService`, `main.dart`, และปุ่ม **วางลิงก์ตั้งค่าด่วน** ในหน้าตั้งค่า
   - ตั้งค่า Supabase URL + Publishable Key + ชื่อเจ้าหน้าที่ + เปิดกรองเฉพาะเจ้าหน้าที่ + สลับ Backend หลักเป็น Supabase + ซิงก์ทันทีใน 1 แตะ
6. **รองรับ CSV Export (`📲 ส่งคิวเข้า MyMap`) (`lib/core/io/pin_import_service.dart`):**
   - อ่านคอลัมน์ `id` (UUID), `black_case_number`, `red_case_number`, `party_name`, `party_role`, `document_type`, `due_date`, `house_no`, `moo`, `soi`, `road`, `subdistrict`, `district`, `lat`, `lng`, `officer_name`, `delivery_status` ครบไม่สร้างรายการซ้ำ
7. **โหมดออฟไลน์เต็มระบบใน 8 อำเภอ + ทั่วไทย 77 จังหวัด:**
   - แผนที่เวกเตอร์ 8 อำเภอ + กราฟถนนนำทาง 8 อำเภอฝังใน APK, แพคเสริมทั่วไทย 77 จังหวัด (หมู่บ้าน 32,835 แห่ง + กราฟทางหลวง 77 จว. + กราฟซอยรายจังหวัด 77 จว.), เข็มทิศ + ทิศที่หันหน้า + มาตราส่วน, ไอคอน POI หมวดหมู่, เมนูกดค้าง (Street View / Google Maps / แชร์ / คัดลอก / เพิ่มภารกิจ)
8. **ปรับเทียบพิกัดสำคัญครบทั้ง 8 อำเภอหลักตรง Longdo Map + ระบบตรวจเวอร์ชันแพคอัตโนมัติ (`v1.3.2+14`):**
   - ปรับเทียบพิกัดศาลจังหวัดพล (`15.80757, 102.60117`), ที่ว่าการอำเภอ, สภ., รพ., เทศบาล/อบต., โรงเรียน, ปั๊มน้ำมัน, ธนาคาร และ 7-Eleven ครบทั้ง 8 อำเภอ (พล, แวงน้อย, แวงใหญ่, หนองสองห้อง, โนนศิลา, บ้านไผ่, ชนบท, เปือยน้อย) รวม 9,629 จุดสำคัญ (`v22_kk8_all_longdo_exact`)
   - ตรวจเวอร์ชันพิกัดหลักจาก `core_landmarks_version.json` และเทียบขนาดแพคเสริมกับ `manifest.json` บน GitHub พร้อมจุดแจ้งเตือนสีส้มที่ปุ่มชั้นแผนที่ + ไฮไลต์การ์ด `🆕 มีอัปเดตใหม่` / `✅ เป็นเวอร์ชันล่าสุดแล้ว`
   - ยกระดับการแสดงผล: ป้ายชื่อ POI/หมุดบ้านสีขาวขอบดำคมชัดในโหมดมืดและดาวเทียม, เส้นถนนโปร่งแสง 72% บนภาพดาวเทียม, พื้นหลังกันแสงแฟลชขาวตอนสลับชั้นแผนที่, และแคช viewport กันรีโหลดซ้ำให้เลื่อนลื่น 60fps

---

## 2. สิ่งที่ควรทำต่อในฝั่ง Court Pin Map (`d:\Project\court-pin-map` → `v75`) เพื่อให้ 2 แอปเชื่อมต่อกันสมบูรณ์ที่สุด

### ลำดับความสำคัญสูง (P0 — ปิดลูป Zero-Config & รายงาน A4 ให้เนียน 100%)
1. **สร้าง QR Code & ปุ่มก๊อปลิงก์ `mymap://setup?...` ในหน้า `👥 ผู้ใช้` และหน้า `📱 เช็กเครื่อง/MyMap`:**
   - รูปแบบลิงก์ที่ MyMap v1.3.1 รองรับแล้ว:
     ```
     mymap://setup?url=https%3A%2F%2Ftkgwyodlexminnapcatj.supabase.co&key=<SUPABASE_PUBLISHABLE_KEY>&officer=<URL_ENCODED_OFFICER_NAME>
     ```
   - ให้แอดมินหรือเจ้าหน้าที่กดสร้าง QR / ก๊อปลิงก์ส่งเข้า LINE ส่วนตัวของเจ้าหน้าที่แต่ละคน → แตะลิงก์หรือวางใน MyMap ครั้งเดียวจบ ไม่ต้องกรอก URL / Key / ชื่อเจ้าหน้าที่เองเลย
2. **ตรวจการล้าง Metadata ใน `note` ตอนออกรายงาน A4 (`js/reports.js`, `js/docx-template.js`):**
   - MyMap อาจใส่ tag รูปแบบต่อไปนี้ไว้ในคอลัมน์ `note` (คั่นด้วย ` | `):
     - `[ผลส่ง: ปิดหมาย]` / `[ผลส่ง: ส่งได้ (รับหมายไว้)]` / `[ผลส่ง: ...]`
     - `นัด/ครบกำหนด: YYYY-MM-DD`
     - ประเภทหมายนำหน้า (เช่น `หมายเรียกและสำเนาคำฟ้อง`)
   - ตรวจสอบให้ `js/reports.js` และ `js/docx-template.js` ล้าง `[ผลส่ง: ...]` และ `นัด/ครบกำหนด: ...` ออกสะอาดก่อนพิมพ์รายงาน A4 / DOCX / Excel
3. **ตรวจการแสดงผล `image_url` และ `image_url_2` ที่อัปโหลดมาจาก MyMap:**
   - MyMap อัปโหลดรูปเป็น `data:image/jpeg;base64,...` (640px @ 68% JPEG) ลงใน `image_url` และ `image_url_2`
   - ตรวจสอบในหน้ารายละเอียดประวัติ + รายงาน A4 + ใบปะหน้า PDF/DOCX ว่ารองรับทั้ง `data:image/jpeg;base64,...` และลิงก์ Google Drive ได้ครบทั้ง 2 รูป (รูปหน้าบ้าน + รูปตอนปิดหมาย)

### ลำดับความสำคัญกลาง (P1 — ยกระดับความสะดวกในการส่งงานข้ามแอป)
4. **อัปเดตปุ่ม `📲 ส่งคิวเข้า MyMap` (CSV Export) ให้ตรง Schema ล่าสุด 100%:**
   - ยืนยันว่าหัวคอลัมน์ CSV ที่ส่งออกมีครบ:
     `id,black_case_number,red_case_number,party_name,party_role,document_type,due_date,house_no,moo,soi,road,subdistrict,district,lat,lng,officer_name,delivery_status,note`
   - ใช้ UTF-8 BOM (`\uFEFF`) เพื่อให้เปิดใน Excel หรือแชร์เข้า MyMap แล้วภาษาไทยไม่เพี้ยน
5. **อัปเดตลิงก์ดาวน์โหลด MyMap ในหน้า `📱 เช็กเครื่อง/MyMap`:**
   - ชี้ไปยัง Release ล่าสุด `https://github.com/bojang404/mymap/releases/latest` (ปัจจุบันคือ `v1.3.2`, แนะนำไฟล์ `MyMap-v1.3.2-arm64-v8a.apk`) พร้อมแสดงเวอร์ชันแนะนำ `v1.3.2+`
6. **แสดง Badge ระบุแหล่งที่มา/รูปครบ 2 ใบ ในหน้าประวัติ (`js/app.js`):**
   - เช่น ไอคอน `📸×2` เมื่อมีทั้ง `image_url` และ `image_url_2` ครบพร้อมพิมพ์ A4, และแสดงป้าย `⏰` สำหรับงานที่เลยกำหนด/ใกล้ครบกำหนด (`due_date`) ให้สอดคล้องกับ MyMap

---

## 3. เช็กลิสต์ทดสอบ End-to-End (MyMap v1.3.1 ↔ Court Pin Map v75)
1. **Zero-Config Setup:** เปิดลิงก์ `mymap://setup?...` จาก Court Pin Map → MyMap ตั้งค่า Supabase + ชื่อเจ้าหน้าที่ + ดึงงานรอส่ง + ดึงเบอร์ผู้นำหมู่บ้านสำเร็จ
2. **Offline Field Run (8 อำเภอ):** ปิดเน็ตบนมือถือ → นำทางออฟไลน์ → กดเช็คอิน 5 สถานะ + ถ่ายรูปที่ 1 + รูปที่ 2 + เพิ่มคู่ความคนที่ 2 (+100 บ.)
3. **Reconnect Auto-Sync:** เปิดเน็ตหรือสลับกลับมาเปิดแอป → MyMap ซิงก์ `PENDING` ขึ้น Supabase อัตโนมัติ (ไม่ซ้ำ, ไม่ชนกัน)
4. **Court Pin Map Verification:** รีเฟรช Court Pin Map → เห็นสถานะใหม่, พิกัด GPS ใหม่, รูปครบ 2 ใบ, ยอดค่านำหมายตรงกัน (`+100 บ.`), และพิมพ์ A4 ได้สะอาดไม่มี tag แปลกปลอม
