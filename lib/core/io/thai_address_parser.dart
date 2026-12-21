/// Helpers for Thai soi/road address strings shared by pin editing, import,
/// export, and search-prefill flows.
///
/// `HousePins.roadOrSoi` keeps a single combined string for backward
/// compatibility (`ซอย 5 ถนน มิตรภาพ`), while map-pack JSON and
/// `PlaceLandmarks` store full names (`ซอย populated`, `ถนนมิตรภาพ`,
/// `ทางหลวงแผ่นดินหมายเลข 2440`). These helpers accept both shorthand and
/// full names.
library;

final RegExp _soiPrefix = RegExp(r'^(?:ซอย|ซ\.)\s*');
final RegExp _roadPrefix = RegExp(r'^(?:ถนน|ถ\.)\s*');
final RegExp _otherRoadPrefix = RegExp(r'^(?:ทางหลวง|วงเวียน|ซอย|ซ\.)');

String _parseRoadPart(String part) {
  final p = part.trim();
  if (p.isEmpty) return '';
  final roadPrefix = _roadPrefix.firstMatch(p);
  if (roadPrefix != null) return p.substring(roadPrefix.end).trim();
  if (_otherRoadPrefix.hasMatch(p) && !p.startsWith('ซอย') && !p.startsWith('ซ.')) {
    return p;
  }
  return p;
}

/// Parses a stored `roadOrSoi` string into separate `(soi, road)` fields.
///
/// Examples:
/// * `ซอย 5 ถนน มิตรภาพ` -> soi `5`, road `มิตรภาพ`
/// * `ซอย ประชาคมร่วมใจ 1` -> soi `ประชาคมร่วมใจ 1`, road `''`
/// * `ถนนมิตรภาพ` -> soi `''`, road `มิตรภาพ`
/// * `ทางหลวงแผ่นดินหมายเลข 2440` -> soi `''`, road `ทางหลวงแผ่นดินหมายเลข 2440`
/// * `วงเวียน` -> soi `''`, road `วงเวียน`
({String soi, String road}) parseRoadAndSoi(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return (soi: '', road: '');

  final soiMatch = RegExp(r'(?:^|\s)(?:ซอย|ซ\.)\s*').firstMatch(text);
  if (soiMatch == null) {
    return (soi: '', road: _parseRoadPart(text));
  }

  final before = text.substring(0, soiMatch.start).trim();
  final after = text.substring(soiMatch.end);
  final nextRoad = RegExp(r'\s+(?=(?:ถนน|ถ\.|ทางหลวง|วงเวียน))').firstMatch(after);
  if (nextRoad != null) {
    return (
      soi: after.substring(0, nextRoad.start).trim(),
      road: _parseRoadPart(after.substring(nextRoad.end)),
    );
  }
  return (soi: after.trim(), road: _parseRoadPart(before));
}

/// Combines separate `soi` and `road` inputs back into the canonical
/// `roadOrSoi` string while preserving full-name roads (highways, circles).
String combineRoadAndSoi(String soi, String road) {
  final s = soi.trim().replaceFirst(_soiPrefix, '').trim();
  final r = road.trim().replaceFirst(_roadPrefix, '').trim();
  final soiText = s.isEmpty
      ? ''
      : (s.toLowerCase().contains('ซอย') || s.toLowerCase().startsWith('soi') ? s : 'ซอย $s');
  final parts = <String>[
    if (soiText.isNotEmpty) soiText,
    if (r.isNotEmpty) _otherRoadPrefix.hasMatch(r) ? r : 'ถนน $r',
  ];
  return parts.join(' ');
}

({String soi, String road}) _extractRoadAndSoiFromAddress(String raw) {
  var t = raw.trim();
  if (t.isEmpty) return (soi: '', road: '');

  // Drop leading house number (e.g. `332 ` or `12/3 `).
  t = t.replaceFirst(RegExp(r'^\s*\d+(?:/\d+)?\s*'), '');

  // Stop before administrative area, moo, or postcode tokens.
  final cut = RegExp(
    r'(?:^|\s)(?:(?:ม\.|หมู่ที่|หมู่)\s*\d+|(?:ต\.|ตำบล|แขวง)\s*|'
    r'(?:อ\.|อำเภอ|เขต)\s*|(?:จ\.|จังหวัด)\s*|\d{5}\b)',
  ).firstMatch(t);
  if (cut != null) t = t.substring(0, cut.start).trim();
  final comma = t.indexOf(',');
  if (comma >= 0) t = t.substring(0, comma).trim();

  return parseRoadAndSoi(t);
}

/// Parses a Thai place name & address string (e.g. from Longdo Map Search API)
/// into structured prefill fields for [PinEditorSheet].
({
  String houseNo,
  String moo,
  String soi,
  String road,
  String subdistrict,
  String district,
  String note,
}) parseThaiAddressPrefill(String name, String address) {
  final combined = '${name.trim()} ${address.trim()}'.trim();
  final moo = RegExp(r'(?:ม\.|หมู่ที่|หมู่)\s*(\d+)').firstMatch(combined)?.group(1)?.trim() ?? '';
  final subdistrict =
      RegExp(r'(?:ต\.|ตำบล)\s*([^\s,()]+)').firstMatch(combined)?.group(1)?.trim() ?? '';
  final district =
      RegExp(r'(?:อ\.|อำเภอ)\s*([^\s,()]+)').firstMatch(combined)?.group(1)?.trim() ?? '';
  final roadSoi = _extractRoadAndSoiFromAddress(
    address.trim().isNotEmpty ? address : name,
  );
  final soi = roadSoi.soi;
  final road = roadSoi.road;

  // Try extracting an explicit house number like "บ้านเลขที่ 99/1" or leading "332 ถนน..."
  String houseNo = '';
  final explicitNo = RegExp(r'บ้านเลขที่\s*(\d+(?:/\d+)?)').firstMatch(combined);
  final leadingNo = RegExp(r'^(\d+(?:/\d+)?)(?:\s|$)').firstMatch(address.trim()) ??
      RegExp(r'^(\d+(?:/\d+)?)(?:\s|$)').firstMatch(name.trim());
  if (explicitNo != null) {
    houseNo = explicitNo.group(1)!.trim();
  } else if (leadingNo != null) {
    houseNo = leadingNo.group(1)!.trim();
  } else {
    houseNo = name.trim();
  }

  final noteParts = <String>[
    if (name.trim().isNotEmpty && name.trim() != houseNo) name.trim(),
    if (address.trim().isNotEmpty) address.trim(),
  ];

  return (
    houseNo: houseNo,
    moo: moo,
    soi: soi,
    road: road,
    subdistrict: subdistrict,
    district: district,
    note: noteParts.join(' · '),
  );
}
