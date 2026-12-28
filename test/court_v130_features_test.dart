import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/court/court_allowance_calculator.dart';
import 'package:osm_pinmap_offline/core/court/village_leader_store.dart';
import 'package:osm_pinmap_offline/core/db/app_database.dart';
import 'package:osm_pinmap_offline/core/io/pin_import_service.dart';
import 'package:osm_pinmap_offline/core/io/share_intent_service.dart';

void main() {
  test('CourtAllowanceCalculator matches official 1 Jan 2570 Phol Court schedule', () {
    // ต.เมืองพล: เขตเทศบาล (ถนน) = 350 vs นอกเขต (มีหมู่) = 500
    expect(
      CourtAllowanceCalculator.getOfficialCourtRate(
        district: 'พล',
        subdistrict: 'เมืองพล',
        road: 'ถนนมิตรภาพ',
      )?.rate,
      350,
    );
    expect(
      CourtAllowanceCalculator.getOfficialCourtRate(
        district: 'พล',
        subdistrict: 'เมืองพล',
        moo: '4',
      )?.rate,
      500,
    );

    // อ.หนองสองห้อง แยกอัตรารายหมู่ 700 / 800
    expect(
      CourtAllowanceCalculator.getOfficialCourtRate(
        district: 'หนองสองห้อง',
        subdistrict: 'คึมชาด',
        moo: '5',
      )?.rate,
      800,
    );
    expect(
      CourtAllowanceCalculator.getOfficialCourtRate(
        district: 'หนองสองห้อง',
        subdistrict: 'คึมชาด',
        moo: '2',
      )?.rate,
      700,
    );
    expect(
      CourtAllowanceCalculator.getOfficialCourtRate(
        district: 'เปือยน้อย',
        subdistrict: 'สระแก้ว',
      )?.rate,
      850,
    );
  });

  test('CourtAllowanceCalculator applies +100 same village diff house and 0 same house rules', () {
    final now = DateTime(2027, 1, 15, 10, 0);
    HousePin mkPin(String id, String houseNo) => HousePin(
          id: id,
          version: 1,
          houseNo: houseNo,
          moo: '3',
          roadOrSoi: '',
          subdistrict: 'เก่างิ้ว',
          district: 'พล',
          province: 'ขอนแก่น',
          zoneCode: null,
          refCode: 'ผบE 100/2570',
          lat: 15.82,
          lng: 102.60,
          gpsAccuracy: 5,
          visitStatus: 'VISITED',
          note: '',
          photoPath: null,
          photoDriveId: null,
          assignee: 'จนท.เอ',
          recipientName: 'นาย ก',
          recipientRole: 'จำเลย',
          syncStatus: 'SYNCED',
          deletedAt: null,
          updatedAt: now,
        );

    final rows = CourtAllowanceCalculator.calculateForPins([
      mkPin('p1', '10/1'),
      mkPin('p2', '10/2'), // same case, same village, diff house -> +100
      mkPin('p3', '10/1'), // same case, same village, same house -> 0
    ]);
    expect(rows[0].amount, 450);
    expect(rows[1].amount, 100);
    expect(rows[2].amount, 0);
  });

  test('CourtPinMetaStore parses due_date urgency and persists village leaders & photo2', () async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      final refNow = DateTime(2026, 12, 28);
      expect(
        CourtPinMetaStore.evaluateDueDate('นัด/ครบกำหนด: 2026-12-26', nowOverride: refNow)?.urgency,
        DueUrgency.overdue,
      );
      expect(
        CourtPinMetaStore.evaluateDueDate('2026-12-28', nowOverride: refNow)?.urgency,
        DueUrgency.today,
      );
      expect(
        CourtPinMetaStore.evaluateDueDate('2026-12-30', nowOverride: refNow)?.urgency,
        DueUrgency.soon,
      );

      final key = CourtPinMetaStore.buildLeaderKey(district: 'อ.พล', subdistrict: 'ต.เมืองพล', moo: 'ม.1');
      await CourtPinMetaStore.saveVillageLeaders(db, {
        key: const [VillageLeaderContact(name: 'ผู้ใหญ่สมชาย', role: 'ผู้ใหญ่บ้าน', phone: '081-234-5678')],
      });
      final found = await CourtPinMetaStore.findLeadersForAddress(
        db,
        district: 'พล',
        subdistrict: 'เมืองพล',
        moo: '1',
      );
      expect(found.length, 1);
      expect(found.first.phone, '081-234-5678');

      await CourtPinMetaStore.setPhoto2Path(db, 'pin_1', '/tmp/photo2.jpg');
      expect(await CourtPinMetaStore.getPhoto2Path(db, 'pin_1'), '/tmp/photo2.jpg');
    } finally {
      await db.close();
    }
  });

  test('ShareIntentService.parseSetupUri parses mymap://setup deep link', () {
    final parsed = ShareIntentService.parseSetupUri(
      'mymap://setup?url=https%3A%2F%2Ftkgwyodlexminnapcatj.supabase.co&key=sb_publishable_demo&officer=%E0%B8%AA%E0%B8%A1%E0%B8%8A%E0%B8%B2%E0%B8%A2',
    );
    expect(parsed, isNotNull);
    expect(parsed!.kind, SharePayloadKind.setupConfig);
    expect(parsed.setupUrl, 'https://tkgwyodlexminnapcatj.supabase.co');
    expect(parsed.setupKey, 'sb_publishable_demo');
    expect(parsed.setupOfficer, 'สมชาย');
  });

  test('PinImportService parses Court Pin Map CSV preserving UUID, due_date, document_type, soi, road', () async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      const csv = 'id,black_case_number,party_name,party_role,document_type,due_date,house_no,moo,soi,road,subdistrict,district,lat,lng,officer_name,delivery_status\n'
          '11111111-2222-3333-4444-555555555555,ผบE 99/2569,นายทดสอบ,จำเลยที่ 1,หมายเรียกและสำเนาคำฟ้อง,2027-01-10,45/2,3,ซอยวัด,ถนนมิตรภาพ,เมืองพล,พล,15.815,102.601,จนท.สมชาย,รอส่งหมาย (นำเข้า)\n';
      final parsed = PinImportService(db).parseCsvString(csv);
      expect(parsed.pins.length, 1);
      final pin = parsed.pins.first;
      expect(pin.id, '11111111-2222-3333-4444-555555555555');
      expect(pin.refCode, 'ผบE 99/2569');
      expect(pin.recipientName, 'นายทดสอบ');
      expect(pin.assignee, 'จนท.สมชาย');
      expect(pin.note, contains('2027-01-10'));
      expect(pin.note, contains('หมายเรียกและสำเนาคำฟ้อง'));
      expect(pin.roadOrSoi, contains('ซอย วัด'));
      expect(pin.roadOrSoi, contains('ถนน มิตรภาพ'));
    } finally {
      await db.close();
    }
  });
}
