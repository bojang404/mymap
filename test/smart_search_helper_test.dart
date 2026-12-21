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
  });
}
