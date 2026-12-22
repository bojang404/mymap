import '../io/google_maps_io_service.dart';

enum VoiceControlAction {
  none,
  stopNavigation,
  muteVoice,
  unmuteVoice,
  darkMode,
  normalMode,
  satelliteMode,
  pinHere,
  missionVisited,
  missionNotHome,
  missionNext,
  whereAmI,
  remainingEta,
  startTripLog,
  stopTripLog,
  goToMyLocation,
  goHomeBase,
}

/// Thai-aware query understanding for offline & hybrid map search:
/// - Direct coordinate / Google Maps URL detection
/// - Thai abbreviation & brand synonym expansion (e.g. รพ. -> โรงพยาบาล, 7-11 -> 7-Eleven)
/// - Multi-token splitting for order-independent matching ("วัด บ้านไผ่", "123 ม.4 เมืองพล")
class SmartSearchHelper {
  SmartSearchHelper._();

  static final GoogleMapsIoService _mapsIo = GoogleMapsIoService();

  static const Map<String, List<String>> _synonymGroups = {
    'รพ': ['โรงพยาบาล', 'รพ.', 'รพ', 'hospital'],
    'รพ.': ['โรงพยาบาล', 'รพ.', 'hospital'],
    'โรงพยาบาล': ['โรงพยาบาล', 'รพ.', 'hospital'],
    'รร': ['โรงเรียน', 'รร.', 'school'],
    'รร.': ['โรงเรียน', 'รร.', 'school'],
    'โรงเรียน': ['โรงเรียน', 'รร.', 'school'],
    'อบต': ['องค์การบริหารส่วนตำบล', 'อบต.', 'อบต'],
    'อบต.': ['องค์การบริหารส่วนตำบล', 'อบต.'],
    'ทต': ['เทศบาลตำบล', 'ทต.'],
    'ทต.': ['เทศบาลตำบล', 'ทต.'],
    'สภ': ['สถานีตำรวจ', 'สภ.', 'สภ', 'police'],
    'สภ.': ['สถานีตำรวจ', 'สภ.', 'police'],
    'สน.': ['สถานีตำรวจ', 'สน.', 'police'],
    'ตำรวจ': ['ตำรวจ', 'สภ.', 'police'],
    '7-11': ['7-eleven', '7-11', 'เซเว่น'],
    '711': ['7-eleven', '7-11', 'เซเว่น'],
    'เซเว่น': ['7-eleven', '7-11', 'เซเว่น'],
    '7-eleven': ['7-eleven', '7-11', 'เซเว่น'],
    'บิ๊กซี': ['บิ๊กซี', 'big c'],
    'bigc': ['บิ๊กซี', 'big c'],
    'โลตัส': ['โลตัส', 'lotus'],
    'lotus': ['โลตัส', 'lotus'],
    'แม็คโคร': ['แม็คโคร', 'makro'],
    'makro': ['แม็คโคร', 'makro'],
    'ซีเจ': ['ซีเจ', 'cj'],
    'cj': ['ซีเจ', 'cj'],
    'ปตท': ['ปตท', 'ptt'],
    'ปตท.': ['ปตท', 'ptt'],
    'ptt': ['ปตท', 'ptt'],
    'ปั๊ม': ['ปั๊ม', 'สถานีบริการ', 'ปตท', 'ptt', 'pt', 'บางจาก', 'เชลล์'],
    'คาเฟ่': ['คาเฟ่', 'cafe', 'กาแฟ', 'coffee', 'อเมซอน', 'amazon'],
    'กาแฟ': ['กาแฟ', 'คาเฟ่', 'cafe', 'coffee', 'อเมซอน', 'amazon'],
    'อเมซอน': ['อเมซอน', 'amazon'],
    'ตึกคอม': ['ตึกคอม', 'tukcom'],
    'เซ็นทรัล': ['เซ็นทรัล', 'central'],
    'แฟรี่': ['แฟรี่', 'fairy'],
    'ดูโฮม': ['ดูโฮม', 'dohome'],
    'โฮมโปร': ['โฮมโปร', 'homepro'],
    'ไทวัสดุ': ['ไทวัสดุ', 'thai watsadu'],
    'โกลบอล': ['โกลบอล', 'global house'],
    'ไปรษณีย์': ['ไปรษณีย์', 'post'],
    'ไฟฟ้า': ['ไฟฟ้า', 'กฟภ', 'pea'],
    'ประปา': ['ประปา', 'กปภ', 'pwa'],
    'ศาล': ['ศาล', 'court'],
    'อัยการ': ['อัยการ', 'prosecutor'],
    'เรือนจำ': ['เรือนจำ', 'prison'],
  };

  /// Detects direct `"lat, lng"`, `"lat lng"`, or a Google Maps link pasted into search.
  static ({double lat, double lng})? parseDirectCoordinates(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Plain "15.8167, 102.5989" or "15.8167 102.5989"
    final plain = RegExp(r'^(-?\d{1,2}\.\d+)\s*[,\s]\s*(-?\d{1,3}\.\d+)$').firstMatch(trimmed);
    if (plain != null) {
      final lat = double.tryParse(plain.group(1)!);
      final lng = double.tryParse(plain.group(2)!);
      if (lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180) {
        return (lat: lat, lng: lng);
      }
    }

    // Google Maps URL
    if (trimmed.contains('http') || trimmed.contains('maps') || trimmed.contains('@')) {
      final parsed = _mapsIo.parseCoordsFromUrl(trimmed);
      if (parsed != null) {
        return (lat: parsed.$1, lng: parsed.$2);
      }
    }
    return null;
  }

  /// Detects hands-free in-app voice control commands such as
  /// `"หยุดนำทาง"`, `"ปิดเสียง"`, `"โหมดกลางคืน"`, `"ปักหมุดตรงนี้"`.
  static VoiceControlAction parseVoiceControlAction(String raw) {
    final t = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (t.isEmpty) return VoiceControlAction.none;
    if (t.contains('หยุดนำทาง') ||
        t.contains('ยกเลิกนำทาง') ||
        t.contains('ปิดนำทาง') ||
        t.contains('เลิกนำทาง')) {
      return VoiceControlAction.stopNavigation;
    }
    if (t.contains('ปิดเสียง') || t == 'เงียบ') {
      return VoiceControlAction.muteVoice;
    }
    if (t.contains('เปิดเสียง')) {
      return VoiceControlAction.unmuteVoice;
    }
    if (t.contains('โหมดกลางคืน') || t.contains('แผนที่กลางคืน')) {
      return VoiceControlAction.darkMode;
    }
    if (t.contains('โหมดกลางวัน') || t.contains('โหมดปกติ') || t.contains('แผนที่ปกติ')) {
      return VoiceControlAction.normalMode;
    }
    if (t.contains('โหมดดาวเทียม') || t.contains('ภาพดาวเทียม')) {
      return VoiceControlAction.satelliteMode;
    }
    if (t.contains('ปักหมุดตรงนี้') || t.contains('ปักหมุดที่นี่') || t.contains('ปักหมุดปัจจุบัน')) {
      return VoiceControlAction.pinHere;
    }
    if (t.contains('เยี่ยมแล้ว') || t.contains('เช็กอินเยี่ยม') || t.contains('บันทึกเยี่ยม')) {
      return VoiceControlAction.missionVisited;
    }
    if (t.contains('ไม่พบตัว') || t.contains('ไม่อยู่บ้าน') || t.contains('ไม่พบผู้พัก')) {
      return VoiceControlAction.missionNotHome;
    }
    if (t.contains('หลังถัดไป') || t.contains('ข้ามหลังนี้') || t.contains('จุดถัดไป')) {
      return VoiceControlAction.missionNext;
    }
    if (t.contains('อยู่ไหน') ||
        t.contains('อยู่ที่ไหน') ||
        t.contains('ที่นี่ที่ไหน') ||
        t.contains('ตอนนี้ถึงไหน') ||
        t.contains('อยู่ตำบลอะไร')) {
      return VoiceControlAction.whereAmI;
    }
    if (t.contains('เหลืออีกกี่') ||
        t.contains('อีกกี่กิโล') ||
        t.contains('อีกกี่นาที') ||
        t.contains('เหลือระยะทาง') ||
        t.contains('ใกล้ถึงหรือยัง')) {
      return VoiceControlAction.remainingEta;
    }
    if (t.contains('หยุดบันทึกเส้นทาง') ||
        t.contains('หยุดบันทึกทาง') ||
        t.contains('เลิกบันทึกเส้นทาง')) {
      return VoiceControlAction.stopTripLog;
    }
    if (t.contains('เริ่มบันทึกเส้นทาง') ||
        t.contains('เริ่มบันทึกทาง') ||
        t.contains('บันทึกเส้นทาง')) {
      return VoiceControlAction.startTripLog;
    }
    if (t.contains('ตำแหน่งของฉัน') ||
        t.contains('ตำแหน่งปัจจุบัน') ||
        t.contains('กลับไปตำแหน่ง')) {
      return VoiceControlAction.goToMyLocation;
    }
    if (t.contains('กลับศาล') ||
        t.contains('กลับสำนักงาน') ||
        t.contains('กลับฐาน') ||
        t.contains('กลับออฟฟิศ')) {
      return VoiceControlAction.goHomeBase;
    }
    return VoiceControlAction.none;
  }

  /// Parses a Thai voice utterance into a structured command:
  /// - `"นำทางไป ปั๊มน้ำมัน ใกล้สุด"` -> `isNav: true, category: 'fuel', wantNearest: true`
  /// - `"พาไป ร้านอาหาร ใกล้ฉัน"` -> `isNav: true, query: 'ร้านอาหาร', wantNearest: true`
  /// - `"นำทางไป ศาลจังหวัดพล"` -> `isNav: true, query: 'ศาลจังหวัดพล'`
  static ({bool isNav, String query, String? category, bool wantNearest}) parseVoiceCommand(
    String raw,
  ) {
    var text = raw.trim();
    if (text.isEmpty) {
      return (isNav: false, query: '', category: null, wantNearest: false);
    }

    var isNav = false;
    final navPrefix = RegExp(r'^(?:ช่วย)?(?:นำทางไปยัง|นำทางไป|พาไปที่|พาไปยัง|พาไป|ไปที่|ไปยัง|ไป)\s*');
    final navMatch = navPrefix.firstMatch(text);
    if (navMatch != null && navMatch.end < text.length) {
      isNav = true;
      text = text.substring(navMatch.end).trim();
    }

    var wantNearest = false;
    final nearRegex = RegExp(r'(?:ที่ใกล้ที่สุด|ใกล้ที่สุด|ใกล้สุด|ใกล้ฉัน|แถวนี้)');
    if (nearRegex.hasMatch(text)) {
      wantNearest = true;
      text = text.replaceAll(nearRegex, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    // Match pure category voice intents so nearest-POI SQLite query finds the exact closest one
    const exactCategoryMap = <String, String>{
      'ปั๊มน้ำมัน': 'fuel',
      'ปั๊มนำมัน': 'fuel',
      'ปั๊ม': 'fuel',
      'สถานีบริการน้ำมัน': 'fuel',
      'โรงพยาบาล': 'hospital',
      'รพ': 'hospital',
      'รพ.': 'hospital',
      'คลินิก': 'hospital',
      'วัด': 'temple',
      'โรงเรียน': 'school',
      'รร': 'school',
      'รร.': 'school',
      'คาเฟ่': 'cafe',
      'ร้านกาแฟ': 'cafe',
      'กาแฟ': 'cafe',
      'ร้านอาหาร': 'restaurant',
      'อาหาร': 'restaurant',
      'ของกิน': 'restaurant',
      'ฟาสต์ฟู้ด': 'restaurant',
      'โรงแรม': 'lodging',
      'ที่พัก': 'lodging',
      'รีสอร์ท': 'lodging',
      'อู่ซ่อมรถ': 'auto',
      'ซ่อมรถ': 'auto',
      'ศูนย์บริการ': 'auto',
      'สถานีชาร์จ': 'auto',
      'ชาร์จรถ': 'auto',
      'ev': 'auto',
      'ที่เที่ยว': 'tourism',
      'ท่องเที่ยว': 'tourism',
      'สวนสาธารณะ': 'tourism',
      'ตลาด': 'market',
      'ตลาดสด': 'market',
      'ห้าง': 'market',
      'ห้างสรรพสินค้า': 'market',
      'ร้านสะดวกซื้อ': 'market',
      'ศาล': 'justice',
      'หน่วยงานยุติธรรม': 'justice',
      'สถานที่ราชการ': 'government',
      'ราชการ': 'government',
    };

    final matchedCat = exactCategoryMap[text.toLowerCase()];
    if (matchedCat != null) {
      return (isNav: isNav, query: '', category: matchedCat, wantNearest: wantNearest || isNav);
    }

    return (isNav: isNav, query: text, category: null, wantNearest: wantNearest);
  }

  static const Map<String, String> _thaiSpokenNumbers = {
    'หนึ่ง': '1',
    'สอง': '2',
    'สาม': '3',
    'สี่': '4',
    'ห้า': '5',
    'หก': '6',
    'เจ็ด': '7',
    'แปด': '8',
    'เก้า': '9',
    'สิบ': '10',
  };

  static const Set<String> _standaloneAdminFillers = {
    'ตำบล',
    'ต.',
    'อำเภอ',
    'อ.',
    'จังหวัด',
    'จ.',
    'หมู่',
    'หมู่ที่',
    'ซอย',
    'ซ.',
    'ถนน',
    'ถ.',
  };

  static const List<String> knownRecipientRoles = [
    'เจ้าบ้าน',
    'จำเลย',
    'โจทก์',
    'พยาน',
    'ผู้รับมอบอำนาจ',
    'ผู้ใหญ่บ้าน',
    'กำนัน',
    'คู่สมรส',
    'บิดา',
    'มารดา',
    'บุตร',
    'ญาติ',
    'ผู้อยู่อาศัย',
    'ผู้ประกัน',
    'ทนายความ',
    'พนักงาน',
  ];

  /// Intelligently parses natural Thai voice dictation into structured pin form fields.
  /// Example:
  /// `"บ้านเลขที่ 45/2 หมู่ 2 ซอย 5 ถนนมิตรภาพ ตำบลโสกนกเต็น อำเภอพล ชื่อ สมชาย ใจดี ฐานะ จำเลย หมายเหตุ บ้านสีขาว"`
  static ({
    String houseNo,
    String moo,
    String soi,
    String road,
    String subdistrict,
    String district,
    String recipientName,
    String recipientRole,
    String note,
  }) parseVoicePinForm(String raw) {
    var text = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (text.isEmpty) {
      return (
        houseNo: '',
        moo: '',
        soi: '',
        road: '',
        subdistrict: '',
        district: '',
        recipientName: '',
        recipientRole: '',
        note: '',
      );
    }

    // Normalize spoken Thai numerals after หมู่/หมู่ที่
    text = text.replaceAllMapped(
      RegExp(r'(?:หมู่ที่|หมู่)\s*(สิบ|หนึ่ง|สอง|สาม|สี่|ห้า|หก|เจ็ด|แปด|เก้า)(?=\s|$)'),
      (m) => 'หมู่ ${_thaiSpokenNumbers[m.group(1)] ?? m.group(1)}',
    );
    // Normalize Thai "ทับ" inside house number e.g. "45 ทับ 2" -> "45/2"
    text = text.replaceAllMapped(
      RegExp(r'(\d+)\s*ทับ\s*(\d+)'),
      (m) => '${m.group(1)}/${m.group(2)}',
    );

    const stopLookahead =
        r'(?=\s+(?:บ้านเลขที่|หมู่ที่|หมู่|ม\.|ซอย|ซ\.|ถนน|ถ\.|ตำบล|ต\.|อำเภอ|อ\.|จังหวัด|จ\.|ชื่อผู้รับ|ผู้รับ|ชื่อ|ฐานะที่เกี่ยวข้อง|ฐานะ|เกี่ยวข้องเป็น|เกี่ยวข้อง|เป็น|หมายเหตุ|บันทึก)|$)';

    String extract(RegExp pattern) {
      final m = pattern.firstMatch(text);
      return m?.group(1)?.trim() ?? '';
    }

    // 1. House number (explicit "บ้านเลขที่ ..." or leading number like "45/2 หมู่ 2")
    var houseNo = extract(RegExp(r'บ้านเลขที่\s*([0-9]+(?:/[0-9]+)?)'));
    if (houseNo.isEmpty) {
      houseNo = extract(RegExp(r'^([0-9]+(?:/[0-9]+)?)(?=\s|$)'));
    }

    // 2. Moo
    final moo = extract(RegExp(r'(?:หมู่ที่|หมู่|ม\.)\s*(\d+)'));

    // 3. Soi & Road
    final soi = extract(RegExp('(?:ซอย|ซ\\.)\\s*(.+?)$stopLookahead'));
    final road = extract(RegExp('(?:ถนน|ถ\\.)\\s*(.+?)$stopLookahead'));

    // 4. Subdistrict & District
    final subdistrict = extract(RegExp('(?:ตำบล|ต\\.)\\s*([^\\s]+?)\\s*$stopLookahead'));
    final district = extract(RegExp('(?:อำเภอ|อ\\.)\\s*([^\\s]+?)\\s*$stopLookahead'));

    // 5. Recipient Name
    final recipientName =
        extract(RegExp('(?:ชื่อผู้รับ|ผู้รับ|ชื่อ)\\s*(.+?)$stopLookahead'));

    // 6. Recipient Role (explicit keyword OR known role fallback)
    var recipientRole = extract(
      RegExp('(?:ฐานะที่เกี่ยวข้อง|ฐานะ|เกี่ยวข้องเป็น|เกี่ยวข้อง|เป็น)\\s*(.+?)$stopLookahead'),
    );
    if (recipientRole.isEmpty) {
      for (final role in knownRecipientRoles) {
        if (text.contains(role)) {
          recipientRole = role;
          break;
        }
      }
    }

    // 7. Note
    final note = extract(RegExp(r'(?:หมายเหตุ|บันทึก)\s*(.+)$'));

    return (
      houseNo: houseNo,
      moo: moo,
      soi: soi,
      road: road,
      subdistrict: subdistrict,
      district: district,
      recipientName: recipientName,
      recipientRole: recipientRole,
      note: note,
    );
  }

  /// Splits [raw] into search token groups, where each group is a list of
  /// alternative Thai/English forms (OR within a group, AND across groups).
  static List<List<String>> expandTokenGroups(String raw) {
    var normalized = raw.trim().replaceAll(RegExp(r'บ้านเลขที่\s*'), '');

    // Collapse spaced Thai admin prefixes produced by speech-to-text,
    // e.g. "ตำบล โสกนกเต็น" -> "ตำบลโสกนกเต็น", "อำเภอ พล" -> "อำเภอพล".
    normalized = normalized.replaceAllMapped(
      RegExp(r'(ตำบล|ต\.|อำเภอ|อ\.|จังหวัด|จ\.|ซอย|ซ\.|ถนน|ถ\.)\s+(\S+)'),
      (m) => '${m.group(1)}${m.group(2)}',
    );

    // Convert spoken Thai numerals after หมู่/หมู่ที่, e.g. "หมู่สอง" -> "ม.2".
    normalized = normalized.replaceAllMapped(
      RegExp(r'(?:หมู่ที่|หมู่)\s*(สิบ|หนึ่ง|สอง|สาม|สี่|ห้า|หก|เจ็ด|แปด|เก้า)(?=\s|$)'),
      (m) => 'ม.${_thaiSpokenNumbers[m.group(1)] ?? m.group(1)}',
    );

    normalized = normalized
        .replaceAllMapped(RegExp(r'หมู่ที่\s*(\d+)'), (m) => 'ม.${m.group(1)}')
        .replaceAllMapped(RegExp(r'หมู่\s*(\d+)'), (m) => 'ม.${m.group(1)}');

    final tokens = normalized
        .split(RegExp(r'\s+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    final groups = <List<String>>[];
    for (final token in tokens) {
      if (_standaloneAdminFillers.contains(token)) continue;
      final low = token.toLowerCase();
      final alts = <String>{token};

      // Direct synonym map lookup
      final mapped = _synonymGroups[low];
      if (mapped != null) {
        alts.addAll(mapped);
      } else {
        // Prefix abbreviation expansion (e.g. "รพ.พล" -> ["รพ.พล", "โรงพยาบาลพล"])
        for (final entry in const [
          ('รพ.', 'โรงพยาบาล'),
          ('รร.', 'โรงเรียน'),
          ('อบต.', 'องค์การบริหารส่วนตำบล'),
          ('สภ.', 'สถานีตำรวจ'),
          ('ทต.', 'เทศบาลตำบล'),
        ]) {
          if (token.startsWith(entry.$1) && token.length > entry.$1.length) {
            alts.add('${entry.$2}${token.substring(entry.$1.length)}');
          }
        }
      }

      // Strip Thai admin prefixes so "ต.เมืองพล" also matches "เมืองพล"
      final adminMatch = RegExp(r'^(ต\.|ตำบล|อ\.|อำเภอ|จ\.|จังหวัด|ซ\.|ซอย|ถ\.|ถนน)(.+)$')
          .firstMatch(token);
      if (adminMatch != null && adminMatch.group(2)!.trim().isNotEmpty) {
        alts.add(adminMatch.group(2)!.trim());
      }

      // Normalize "ม.4" to also match plain "4" (helpful for house_pins.moo)
      final mooMatch = RegExp(r'^ม\.(\d+)$').firstMatch(token);
      if (mooMatch != null) {
        alts.add('ม.${mooMatch.group(1)}');
        alts.add('หมู่ ${mooMatch.group(1)}');
      }

      groups.add(alts.toList(growable: false));
    }
    return groups;
  }
}
