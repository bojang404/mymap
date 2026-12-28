import '../db/app_database.dart';
import '../io/thai_address_parser.dart';

class OfficialCourtRate {
  const OfficialCourtRate({
    required this.rate,
    required this.label,
  });

  final int rate;
  final String label;
}

class AllowanceRowSummary {
  const AllowanceRowSummary({
    required this.pin,
    required this.baseRate,
    required this.amount,
    required this.claimRule,
    required this.rateSource,
  });

  final HousePin pin;
  final int baseRate;
  final int amount;
  /// `'full'` | `'same_village_100'` | `'none'`
  final String claimRule;
  final String rateSource;

  String get claimRuleLabel => switch (claimRule) {
        'same_village_100' => 'หมู่บ้านเดียวกัน (+100 บ.)',
        'none' => 'ไม่เบิกซ้ำ (บ้านเดียวกัน)',
        _ => 'เต็มอัตรา (บัญชี 1 ม.ค. 70)',
      };
}

/// Exact Dart port of `court-pin-map/js/allowance.js`
/// Official Phol Provincial Court Summons Rate Schedule (เริ่ม 1 มกราคม 2570):
/// - All 8 districts / 62 subdistricts
/// - ต.เมืองพล: เขตเทศบาล (ถนน) = 350 บ. / นอกเขต (มีหมู่) = 500 บ.
/// - อ.หนองสองห้อง: แยกอัตรารายหมู่ 700 / 800 บ. (หนองไผ่ล้อม, คึมชาด, ตะกั่วป่า, ดอนดู่)
/// - กติกาเบิกซ้ำ: เทศบาลเมืองพล/บ้านไผ่คนละถนนแยกหมาย · หมู่บ้านเดียวกันคนละบ้านเลขที่ +100 บ. · บ้านเลขที่เดียวกัน 0 บ.
class CourtAllowanceCalculator {
  const CourtAllowanceCalculator._();

  static const int sameVillageExtraRate = 100;

  static const Map<String, int> subdistrictFixedRates = {
    // อ.พล
    'พล|เก่างิ้ว': 450,
    'พล|เพ็กใหญ่': 450,
    'พล|ลอมคอม': 450,
    'พล|โนนข่า': 450,
    'พล|โจดหนองแก': 500,
    'พล|หนองมะเขือ': 500,
    'พล|โสกนกเต็น': 500,
    'พล|หนองแวงนางเบ้า': 500,
    'พล|หัวทุ่ง': 550,
    'พล|หนองแวงโสกพระ': 600,
    'พล|โคกสง่า': 600,
    // อ.แวงน้อย
    'แวงน้อย|ก้านเหลือง': 550,
    'แวงน้อย|แวงน้อย': 600,
    'แวงน้อย|ทางขวาง': 700,
    'แวงน้อย|ท่านางแนว': 700,
    'แวงน้อย|ละหานนา': 700,
    'แวงน้อย|ท่าวัด': 700,
    // อ.เปือยน้อย
    'เปือยน้อย|เปือยน้อย': 750,
    'เปือยน้อย|วังม่วง': 750,
    'เปือยน้อย|ขามป้อม': 750,
    'เปือยน้อย|สระแก้ว': 850,
    // อ.แวงใหญ่
    'แวงใหญ่|แวงใหญ่': 600,
    'แวงใหญ่|คอนฉิม': 600,
    'แวงใหญ่|ใหม่นาเพียง': 550,
    'แวงใหญ่|โนนสะอาด': 700,
    'แวงใหญ่|โนนทอง': 750,
    // อ.บ้านไผ่
    'บ้านไผ่|หัวหนอง': 700,
    'บ้านไผ่|หนองน้ำใส': 700,
    'บ้านไผ่|แคนเหนือ': 700,
    'บ้านไผ่|ในเมือง': 750,
    'บ้านไผ่|บ้านไผ่': 750,
    'บ้านไผ่|บ้านลาน': 750,
    'บ้านไผ่|ป่าปอ': 750,
    'บ้านไผ่|บ้านสวน': 750,
    'บ้านไผ่|เมืองเพีย': 800,
    'บ้านไผ่|ภูเหล็ก': 800,
    'บ้านไผ่|หินตั้ง': 800,
    // อ.ชนบท
    'ชนบท|ชนบท': 700,
    'ชนบท|ศรีบุญเรือง': 700,
    'ชนบท|กุดเพียขอม': 750,
    'ชนบท|โนนพะยอม': 750,
    'ชนบท|ห้วยแก': 750,
    'ชนบท|บ้านแท่น': 750,
    'ชนบท|ปอแดง': 750,
    'ชนบท|วังแสง': 800,
    // อ.โนนศิลา
    'โนนศิลา|โนนศิลา': 650,
    'โนนศิลา|โนนแดง': 650,
    'โนนศิลา|บ้านหัน': 650,
    'โนนศิลา|หนองปลาหมอ': 650,
    'โนนศิลา|เปือยใหญ่': 700,
    // อ.หนองสองห้อง (ตำบลที่อัตราเดียวทั้งตำบล)
    'หนองสองห้อง|หันโจด': 550,
    'หนองสองห้อง|หนองเม็ก': 550,
    'หนองสองห้อง|สำโรง': 650,
    'หนองสองห้อง|ดอนดั่ง': 650,
    'หนองสองห้อง|วังหิน': 650,
    'หนองสองห้อง|โนนธาตุ': 650,
    'หนองสองห้อง|หนองสองห้อง': 700,
    'หนองสองห้อง|ดงเค็ง': 800,
  };

  static const Map<String, Set<int>> nongSongHongMoo800 = {
    'หนองไผ่ล้อม': {3, 6, 7},
    'คึมชาด': {5},
    'ตะกั่วป่า': {1, 2, 3, 4, 6, 8},
    'ดอนดู่': {3, 4, 5, 8, 12},
  };

  static String _cleanThaiDigits(String val) {
    const map = {
      '๐': '0',
      '๑': '1',
      '๒': '2',
      '๓': '3',
      '๔': '4',
      '๕': '5',
      '๖': '6',
      '๗': '7',
      '๘': '8',
      '๙': '9',
    };
    return val.replaceAllMapped(RegExp(r'[๐-๙]'), (m) => map[m.group(0)] ?? m.group(0)!);
  }

  static String _cleanSub(String val) =>
      val.replaceFirst(RegExp(r'^(?:ตำบล|ต\.|แขวง)\s*'), '').trim();

  static String _cleanDist(String val) =>
      val.replaceFirst(RegExp(r'^(?:อำเภอ|อ\.|เขต)\s*'), '').trim();

  static int? _parseMooInt(String val) {
    final m = RegExp(r'\d+').firstMatch(_cleanThaiDigits(val));
    return m != null ? int.tryParse(m.group(0)!) : null;
  }

  /// Looks up the exact official Phol Provincial Court rate (1 Jan 2570).
  static OfficialCourtRate? getOfficialCourtRate({
    String district = '',
    String subdistrict = '',
    String moo = '',
    String road = '',
    String soi = '',
  }) {
    final dist = _cleanDist(district);
    final sub = _cleanSub(subdistrict);
    final mooNum = _parseMooInt(moo);
    final hasRoadOrSoi = road.replaceAll('-', '').trim().isNotEmpty ||
        soi.replaceAll('-', '').trim().isNotEmpty;

    if (sub.isEmpty) return null;

    // 1. ต.เมืองพล (อ.พล): เขตเทศบาล (ถนน) = 350 บาท / มีหมู่ = 500 บาท
    if (sub == 'เมืองพล' && (dist.isEmpty || dist == 'พล')) {
      if (mooNum != null && mooNum > 0) {
        return const OfficialCourtRate(rate: 500, label: 'ต.เมืองพล (มีหมู่)');
      }
      if (hasRoadOrSoi) {
        return const OfficialCourtRate(rate: 350, label: 'เขตเทศบาลเมืองพล (ถนน)');
      }
      return const OfficialCourtRate(rate: 350, label: 'เขตเทศบาลเมืองพล');
    }

    // 2. อ.หนองสองห้อง (ตำบลที่แยกตามหมู่ที่ 700 / 800)
    if ((dist.isEmpty || dist == 'หนองสองห้อง') && nongSongHongMoo800.containsKey(sub)) {
      final set800 = nongSongHongMoo800[sub]!;
      if (mooNum != null && set800.contains(mooNum)) {
        return OfficialCourtRate(rate: 800, label: 'ต.$sub ม.$mooNum (บัญชี 1 ม.ค. 70)');
      }
      return OfficialCourtRate(
        rate: 700,
        label: 'ต.$sub${mooNum != null ? ' ม.$mooNum' : ''} (บัญชี 1 ม.ค. 70)',
      );
    }

    // 3. Exact district + subdistrict match
    final exactKey = '$dist|$sub';
    if (dist.isNotEmpty && subdistrictFixedRates.containsKey(exactKey)) {
      return OfficialCourtRate(rate: subdistrictFixedRates[exactKey]!, label: 'ต.$sub อ.$dist');
    }

    // 4. Fallback subdistrict-only match
    for (final entry in subdistrictFixedRates.entries) {
      final parts = entry.key.split('|');
      if (parts.length == 2 && parts[1] == sub) {
        return OfficialCourtRate(rate: entry.value, label: 'ต.${parts[1]} อ.${parts[0]}');
      }
    }

    return null;
  }

  /// Calculates estimated allowance rows applying the official 1 Jan 2570 rules:
  /// - Municipal road split in ต.เมืองพล / ในเมือง / บ้านไผ่
  /// - Same date + same case + same village, different houseNo -> +100 THB
  /// - Same date + same case + same village + same houseNo -> 0 THB
  static List<AllowanceRowSummary> calculateForPins(List<HousePin> pins) {
    final seenCluster = <String>{};
    final seenHouse = <String>{};
    final out = <AllowanceRowSummary>[];

    for (final pin in pins) {
      final split = parseRoadAndSoi(pin.roadOrSoi);
      final official = getOfficialCourtRate(
        district: pin.district,
        subdistrict: pin.subdistrict,
        moo: pin.moo,
        road: split.road,
        soi: split.soi,
      );
      final baseRate = official?.rate ?? 500;
      final rateSource = official?.label ?? 'ประมาณการมาตรฐาน';

      final localDate = pin.updatedAt.toLocal();
      final dateKey = '${localDate.year}-${localDate.month}-${localDate.day}';
      final caseKey = (pin.refCode ?? '').trim();
      final subKey = _cleanSub(pin.subdistrict);
      final mooKey = pin.moo.trim();
      final roadKey = split.road.replaceAll('-', '').trim();
      final houseKey = pin.houseNo.trim();

      final isMunicipalRoadZone =
          (subKey == 'เมืองพล' || subKey == 'ในเมือง' || subKey == 'บ้านไผ่') &&
              roadKey.isNotEmpty &&
              mooKey.isEmpty;
      final clusterKey = isMunicipalRoadZone
          ? '$dateKey|$caseKey|$subKey|ROAD:$roadKey'
          : (subKey.isNotEmpty && mooKey.isNotEmpty
              ? '$dateKey|$caseKey|$subKey|MOO:$mooKey'
              : '');
      final houseFullKey =
          (clusterKey.isNotEmpty && houseKey.isNotEmpty) ? '$clusterKey|H:$houseKey' : '';

      var claimRule = 'full';
      if (houseFullKey.isNotEmpty && seenHouse.contains(houseFullKey)) {
        claimRule = 'none';
      } else if (clusterKey.isNotEmpty && seenCluster.contains(clusterKey)) {
        claimRule = 'same_village_100';
      }
      if (clusterKey.isNotEmpty) seenCluster.add(clusterKey);
      if (houseFullKey.isNotEmpty) seenHouse.add(houseFullKey);

      final amount = switch (claimRule) {
        'same_village_100' => sameVillageExtraRate,
        'none' => 0,
        _ => baseRate,
      };

      out.add(
        AllowanceRowSummary(
          pin: pin,
          baseRate: baseRate,
          amount: amount,
          claimRule: claimRule,
          rateSource: rateSource,
        ),
      );
    }
    return out;
  }

  static int sumTotalAllowance(List<HousePin> pins) =>
      calculateForPins(pins).fold<int>(0, (sum, r) => sum + r.amount);
}
