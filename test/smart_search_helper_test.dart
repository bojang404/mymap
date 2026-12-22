import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/search/smart_search_helper.dart';

void main() {
  group('SmartSearchHelper voice & Thai address parsing', () {
    test('parses tambon + moo voice navigation command', () {
      final cmd = SmartSearchHelper.parseVoiceCommand('นำทางไป ตำบลโสกนกเต็น หมู่ 2');
      expect(cmd.isNav, isTrue);
      expect(cmd.category, isNull);
      expect(cmd.query, 'ตำบลโสกนกเต็น หมู่ 2');

      final groups = SmartSearchHelper.expandTokenGroups(cmd.query);
      expect(groups.length, 2);
      expect(groups[0], contains('โสกนกเต็น'));
      expect(groups[1], contains('ม.2'));
    });

    test('handles spaced Thai admin prefixes from speech-to-text', () {
      final cmd = SmartSearchHelper.parseVoiceCommand('นำทางไป ตำบล โสกนกเต็น หมู่ 2 อำเภอ พล');
      final groups = SmartSearchHelper.expandTokenGroups(cmd.query);
      expect(groups.length, 3);
      expect(groups[0], contains('โสกนกเต็น'));
      expect(groups[1], contains('ม.2'));
      expect(groups[2], contains('พล'));
    });

    test('converts spoken Thai moo numerals', () {
      final groups = SmartSearchHelper.expandTokenGroups('ตำบลโสกนกเต็น หมู่สอง');
      expect(groups.length, 2);
      expect(groups[0], contains('โสกนกเต็น'));
      expect(groups[1], contains('ม.2'));
    });

    test('expands house number with spaced tambon and moo', () {
      final groups = SmartSearchHelper.expandTokenGroups('บ้านเลขที่ 45 หมู่ 2 ตำบล โสกนกเต็น');
      expect(groups.length, 3);
      expect(groups[0], contains('45'));
      expect(groups[1], contains('ม.2'));
      expect(groups[2], contains('โสกนกเต็น'));
    });

    test('parses hands-free mission, location, ETA, and trip log voice actions', () {
      expect(
        SmartSearchHelper.parseVoiceControlAction('เยี่ยมแล้ว'),
        VoiceControlAction.missionVisited,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('ไม่พบตัว'),
        VoiceControlAction.missionNotHome,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('ไปหลังถัดไป'),
        VoiceControlAction.missionNext,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('ตอนนี้อยู่ไหน'),
        VoiceControlAction.whereAmI,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('เหลืออีกกี่กิโล'),
        VoiceControlAction.remainingEta,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('เริ่มบันทึกเส้นทาง'),
        VoiceControlAction.startTripLog,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('หยุดบันทึกเส้นทาง'),
        VoiceControlAction.stopTripLog,
      );
      expect(
        SmartSearchHelper.parseVoiceControlAction('ตำแหน่งของฉัน'),
        VoiceControlAction.goToMyLocation,
      );
    });

    test('parseVoicePinForm extracts houseNo, moo, soi, road, recipientName, role, and note', () {
      final res = SmartSearchHelper.parseVoicePinForm(
        'บ้านเลขที่ 45 ทับ 2 หมู่สอง ซอย 5 ถนนมิตรภาพ ตำบลโสกนกเต็น อำเภอพล ชื่อ นายสมชาย ใจดี ฐานะ จำเลย หมายเหตุ บ้านสีขาว',
      );
      expect(res.houseNo, '45/2');
      expect(res.moo, '2');
      expect(res.soi, '5');
      expect(res.road, 'มิตรภาพ');
      expect(res.subdistrict, 'โสกนกเต็น');
      expect(res.district, 'พล');
      expect(res.recipientName, 'นายสมชาย ใจดี');
      expect(res.recipientRole, 'จำเลย');
      expect(res.note, 'บ้านสีขาว');
    });

    test('parseVoicePinForm handles short dictation with known role fallback', () {
      final res = SmartSearchHelper.parseVoicePinForm(
        '99 หมู่ 4 ผู้รับ นางสาวสุดา พยาน',
      );
      expect(res.houseNo, '99');
      expect(res.moo, '4');
      expect(res.recipientName, contains('นางสาวสุดา'));
      expect(res.recipientRole, 'พยาน');
    });
  });
}
