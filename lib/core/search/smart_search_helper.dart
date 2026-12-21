import '../io/google_maps_io_service.dart';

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

  /// Splits [raw] into search token groups, where each group is a list of
  /// alternative Thai/English forms (OR within a group, AND across groups).
  static List<List<String>> expandTokenGroups(String raw) {
    final normalized = raw
        .trim()
        .replaceAll(RegExp(r'บ้านเลขที่\s*'), '')
        .replaceAllMapped(RegExp(r'หมู่ที่\s*(\d+)'), (m) => 'ม.${m.group(1)}')
        .replaceAllMapped(RegExp(r'หมู่\s*(\d+)'), (m) => 'ม.${m.group(1)}');

    final tokens = normalized
        .split(RegExp(r'\s+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    final groups = <List<String>>[];
    for (final token in tokens) {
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
