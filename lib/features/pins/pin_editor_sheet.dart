import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';

/// 8 core districts in Khon Kaen from docs/HANDOFF.md.
const List<String> kKhonKaenCoreDistricts = [
  'พล',
  'บ้านไผ่',
  'แวงน้อย',
  'แวงใหญ่',
  'ชนบท',
  'หนองสองห้อง',
  'เปือยน้อย',
  'โนนศิลา',
];

final List<String> kZoneCodes = List<String>.generate(
  23,
  (i) => 'Z${(i + 1).toString().padLeft(2, '0')}',
);

/// Parses stored `roadOrSoi` string (e.g. `ซอย 5 ถนนมิตรภาพ`) into separate
/// `(soi, road)` fields while keeping full compatibility with Google Sheets.
({String soi, String road}) parseRoadAndSoi(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return (soi: '', road: '');
  final soiMatch = RegExp(r'(?:ซอย|ซ\.)\s*([^\s]+(?:\s+[^\s]+)*?)(?=\s+(?:ถนน|ถ\.)|$)').firstMatch(text);
  final roadMatch = RegExp(r'(?:ถนน|ถ\.)\s*(.+)$').firstMatch(text);
  if (soiMatch != null || roadMatch != null) {
    return (
      soi: soiMatch?.group(1)?.trim() ?? '',
      road: roadMatch?.group(1)?.trim() ?? '',
    );
  }
  return (soi: '', road: text);
}

/// Combines separate `soi` and `road` inputs back into `roadOrSoi`.
String combineRoadAndSoi(String soi, String road) {
  final s = soi.trim().replaceFirst(RegExp(r'^(?:ซอย|ซ\.)\s*'), '');
  final r = road.trim().replaceFirst(RegExp(r'^(?:ถนน|ถ\.)\s*'), '');
  final parts = <String>[
    if (s.isNotEmpty) 'ซอย $s',
    if (r.isNotEmpty) 'ถนน $r',
  ];
  return parts.join(' ');
}

/// Modal bottom sheet for creating or editing a [HousePin] with GPS capture
/// and offline reverse-geocoding prefill from Khon Kaen village coordinates.
class PinEditorSheet extends StatefulWidget {
  const PinEditorSheet({
    super.key,
    required this.db,
    this.existingPin,
    this.initialLat,
    this.initialLng,
    this.initialAccuracy,
  });

  final AppDatabase db;
  final HousePin? existingPin;
  final double? initialLat;
  final double? initialLng;
  final double? initialAccuracy;

  static Future<bool?> show(
    BuildContext context, {
    required AppDatabase db,
    HousePin? existingPin,
    double? initialLat,
    double? initialLng,
    double? initialAccuracy,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PinEditorSheet(
        db: db,
        existingPin: existingPin,
        initialLat: initialLat,
        initialLng: initialLng,
        initialAccuracy: initialAccuracy,
      ),
    );
  }

  @override
  State<PinEditorSheet> createState() => _PinEditorSheetState();
}

class _PinEditorSheetState extends State<PinEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _houseNoCtrl;
  late final TextEditingController _mooCtrl;
  late final TextEditingController _soiCtrl;
  late final TextEditingController _roadCtrl;
  late final TextEditingController _subdistrictCtrl;
  late final TextEditingController _districtCtrl;
  late final TextEditingController _refCodeCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _latCtrl;
  late final TextEditingController _lngCtrl;

  String? _zoneCode;
  String _visitStatus = 'PENDING_VISIT';
  double? _gpsAccuracy;
  String? _guessedHint;
  bool _locating = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.existingPin;
    final splitRoadSoi = parseRoadAndSoi(p?.roadOrSoi ?? '');
    _houseNoCtrl = TextEditingController(text: p?.houseNo ?? '');
    _mooCtrl = TextEditingController(text: p?.moo ?? '');
    _soiCtrl = TextEditingController(text: splitRoadSoi.soi);
    _roadCtrl = TextEditingController(text: splitRoadSoi.road);
    _subdistrictCtrl = TextEditingController(text: p?.subdistrict ?? '');
    _districtCtrl = TextEditingController(text: p?.district ?? '');
    _refCodeCtrl = TextEditingController(text: p?.refCode ?? '');
    _noteCtrl = TextEditingController(text: p?.note ?? '');

    final lat = p?.lat ?? widget.initialLat;
    final lng = p?.lng ?? widget.initialLng;
    _latCtrl = TextEditingController(text: lat != null ? lat.toStringAsFixed(6) : '');
    _lngCtrl = TextEditingController(text: lng != null ? lng.toStringAsFixed(6) : '');

    _zoneCode = (p?.zoneCode != null && p!.zoneCode!.isNotEmpty) ? p.zoneCode : null;
    _visitStatus = p?.visitStatus ?? 'PENDING_VISIT';
    _gpsAccuracy = p?.gpsAccuracy ?? widget.initialAccuracy;

    if (p == null && lat != null && lng != null) {
      _autoGuessAddress(lat, lng);
    }
  }

  Future<void> _autoGuessAddress(double lat, double lng, {bool overwriteEmptyOnly = true}) async {
    final guess = await widget.db.findNearestVillageAddress(lat, lng);
    if (guess == null || !mounted) return;
    setState(() {
      if (!overwriteEmptyOnly || _mooCtrl.text.trim().isEmpty) {
        if (guess.moo.isNotEmpty) _mooCtrl.text = guess.moo;
      }
      if (!overwriteEmptyOnly || _subdistrictCtrl.text.trim().isEmpty) {
        if (guess.subdistrict.isNotEmpty) _subdistrictCtrl.text = guess.subdistrict;
      }
      if (!overwriteEmptyOnly || _districtCtrl.text.trim().isEmpty) {
        if (guess.district.isNotEmpty) _districtCtrl.text = guess.district;
      }
      final distStr = guess.distanceMeters < 1000
          ? '${guess.distanceMeters.round()} ม.'
          : '${(guess.distanceMeters / 1000).toStringAsFixed(1)} กม.';
      _guessedHint =
          'เดาจากพิกัดใกล้สุด: ${guess.villageName}'
          '${guess.moo.isNotEmpty ? ' ม.${guess.moo}' : ''}'
          '${guess.subdistrict.isNotEmpty ? ' ต.${guess.subdistrict}' : ''}'
          '${guess.district.isNotEmpty ? ' อ.${guess.district}' : ''}'
          ' (ห่าง ~$distStr)';
    });
  }

  @override
  void dispose() {
    _houseNoCtrl.dispose();
    _mooCtrl.dispose();
    _soiCtrl.dispose();
    _roadCtrl.dispose();
    _subdistrictCtrl.dispose();
    _districtCtrl.dispose();
    _refCodeCtrl.dispose();
    _noteCtrl.dispose();
    _latCtrl.dispose();
    _lngCtrl.dispose();
    super.dispose();
  }

  Future<void> _captureGps() async {
    setState(() => _locating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _showSnack('กรุณาเปิด GPS (Location) บนมือถือ');
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showSnack('ไม่ได้รับสิทธิ์เข้าถึงตำแหน่ง GPS');
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      setState(() {
        _latCtrl.text = pos.latitude.toStringAsFixed(6);
        _lngCtrl.text = pos.longitude.toStringAsFixed(6);
        _gpsAccuracy = pos.accuracy;
      });
      await _autoGuessAddress(pos.latitude, pos.longitude, overwriteEmptyOnly: false);
      _showSnack('จับพิกัด GPS และเดาที่อยู่เบื้องต้นแล้ว (±${pos.accuracy.toStringAsFixed(1)} ม.)');
    } catch (e) {
      _showSnack('จับพิกัด GPS ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final lat = double.tryParse(_latCtrl.text.trim());
    final lng = double.tryParse(_lngCtrl.text.trim());
    if (lat == null || lng == null || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      _showSnack('กรุณากรอกพิกัด lat / lng ให้ถูกต้อง');
      return;
    }

    setState(() => _saving = true);
    try {
      final existing = widget.existingPin;
      final refText = _refCodeCtrl.text.trim();
      await widget.db.upsertPin(
        HousePinsCompanion(
          id: Value(existing?.id ?? const Uuid().v4()),
          version: Value(existing?.version ?? 1),
          houseNo: Value(_houseNoCtrl.text.trim()),
          moo: Value(_mooCtrl.text.trim()),
          roadOrSoi: Value(combineRoadAndSoi(_soiCtrl.text, _roadCtrl.text)),
          subdistrict: Value(_subdistrictCtrl.text.trim()),
          district: Value(_districtCtrl.text.trim()),
          province: Value(existing?.province ?? 'ขอนแก่น'),
          zoneCode: Value(_zoneCode),
          refCode: Value(refText.isEmpty ? null : refText),
          lat: Value(lat),
          lng: Value(lng),
          gpsAccuracy: Value(_gpsAccuracy),
          visitStatus: Value(_visitStatus),
          note: Value(_noteCtrl.text.trim()),
          photoPath: Value(existing?.photoPath),
          photoDriveId: Value(existing?.photoDriveId),
          syncStatus: const Value('PENDING'),
          deletedAt: const Value(null),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _softDelete() async {
    final existing = widget.existingPin;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ลบหมุดนี้?'),
        content: Text('ต้องการลบหมุดบ้านเลขที่ ${existing.houseNo} (จะซิงก์การลบไปยังเซิร์ฟเวอร์)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ลบหมุด')),
        ],
      ),
    );
    if (confirmed != true) return;

    final now = DateTime.now().toUtc();
    await (widget.db.update(widget.db.housePins)..where((t) => t.id.equals(existing.id))).write(
      HousePinsCompanion(
        deletedAt: Value(now),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existingPin != null;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isEdit ? 'แก้ไขหมุดบ้านเลขที่' : 'ปักหมุดบ้านใหม่',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (isEdit)
                    IconButton(
                      tooltip: 'ลบหมุด',
                      onPressed: _softDelete,
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
              if (_guessedHint != null) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _guessedHint!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _houseNoCtrl,
                      decoration: const InputDecoration(
                        labelText: 'บ้านเลขที่ *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'กรุณากรอกบ้านเลขที่' : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _mooCtrl,
                      decoration: const InputDecoration(
                        labelText: 'หมู่',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _soiCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ซอย',
                        hintText: 'เช่น 5 หรือ วัดบ้านไผ่',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _roadCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ถนน',
                        hintText: 'เช่น มิตรภาพ',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _subdistrictCtrl,
                      decoration: const InputDecoration(
                        labelText: 'ตำบล',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _districtCtrl,
                      decoration: const InputDecoration(
                        labelText: 'อำเภอ',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: kKhonKaenCoreDistricts
                    .map(
                      (d) => ChoiceChip(
                        label: Text(d),
                        visualDensity: VisualDensity.compact,
                        selected: _districtCtrl.text.trim() == d,
                        onSelected: (_) => setState(() => _districtCtrl.text = d),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: _zoneCode,
                      decoration: const InputDecoration(
                        labelText: 'โซน (Z01–Z23)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('ไม่ระบุ')),
                        ...kZoneCodes.map(
                          (z) => DropdownMenuItem<String?>(value: z, child: Text(z)),
                        ),
                      ],
                      onChanged: (v) => setState(() => _zoneCode = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _visitStatus,
                      decoration: const InputDecoration(
                        labelText: 'สถานะการเยี่ยม',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'PENDING_VISIT', child: Text('รอเยี่ยม')),
                        DropdownMenuItem(value: 'VISITED', child: Text('เยี่ยมแล้ว')),
                        DropdownMenuItem(value: 'NOT_FOUND', child: Text('ไม่พบผู้พัก')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _visitStatus = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _refCodeCtrl,
                decoration: const InputDecoration(
                  labelText: 'รหัสอ้างอิง (ถ้ามี)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _noteCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'หมายเหตุ',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _latCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      decoration: const InputDecoration(
                        labelText: 'Latitude *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextFormField(
                      controller: _lngCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                      decoration: const InputDecoration(
                        labelText: 'Longitude *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: _locating ? null : _captureGps,
                    icon: _locating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location, size: 18),
                    label: const Text('จับพิกัด GPS ปัจจุบัน'),
                  ),
                  if (_gpsAccuracy != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      'ความแม่นยำ ±${_gpsAccuracy!.toStringAsFixed(1)} ม.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => Navigator.of(context).pop(false),
                      child: const Text('ยกเลิก'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'กำลังบันทึก...' : 'บันทึกหมุด'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
