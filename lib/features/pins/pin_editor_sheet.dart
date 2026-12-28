import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_preferences.dart';
import '../../core/db/app_database.dart';
import '../../core/io/camera_photo_service.dart';
import '../../core/io/pdf_report_service.dart';
import '../../core/io/pin_import_service.dart';
import '../../core/io/thai_address_parser.dart';
import '../../core/search/smart_search_helper.dart';
import '../../core/search/voice_search_service.dart';
import 'photo_viewer_dialog.dart';
import 'qr_share_sheet.dart';

export '../../core/io/thai_address_parser.dart'
    show combineRoadAndSoi, parseRoadAndSoi, parseThaiAddressPrefill;

const List<String> kQuickRecipientRoles = [
  'เจ้าบ้าน',
  'จำเลย',
  'โจทก์',
  'พยาน',
  'ผู้รับมอบอำนาจ',
  'ญาติ/คู่สมรส',
  'ผู้ใหญ่บ้าน',
  'ผู้อยู่อาศัย',
];

const List<String> kQuickFieldNotes = [
  'บ้านปิด',
  'ฝากข้างบ้าน',
  'ไม่พบผู้พัก',
  'ซอยแคบ',
  'หมาดุ',
  'นัดใหม่',
];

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
    this.initialHouseNo,
    this.initialMoo,
    this.initialSoi,
    this.initialRoad,
    this.initialSubdistrict,
    this.initialDistrict,
    this.initialRefCode,
    this.initialNote,
  });

  final AppDatabase db;
  final HousePin? existingPin;
  final double? initialLat;
  final double? initialLng;
  final double? initialAccuracy;
  final String? initialHouseNo;
  final String? initialMoo;
  final String? initialSoi;
  final String? initialRoad;
  final String? initialSubdistrict;
  final String? initialDistrict;
  final String? initialRefCode;
  final String? initialNote;

  static Future<bool?> show(
    BuildContext context, {
    required AppDatabase db,
    HousePin? existingPin,
    double? initialLat,
    double? initialLng,
    double? initialAccuracy,
    String? initialHouseNo,
    String? initialMoo,
    String? initialSoi,
    String? initialRoad,
    String? initialSubdistrict,
    String? initialDistrict,
    String? initialRefCode,
    String? initialNote,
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
        initialHouseNo: initialHouseNo,
        initialMoo: initialMoo,
        initialSoi: initialSoi,
        initialRoad: initialRoad,
        initialSubdistrict: initialSubdistrict,
        initialDistrict: initialDistrict,
        initialRefCode: initialRefCode,
        initialNote: initialNote,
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
  late final TextEditingController _assigneeCtrl;
  late final TextEditingController _recipientNameCtrl;
  late final TextEditingController _recipientRoleCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _latCtrl;
  late final TextEditingController _lngCtrl;

  final _photoService = const CameraPhotoService();
  final _voiceService = const VoiceSearchService();
  String? _zoneCode;
  String _visitStatus = 'PENDING_VISIT';
  double? _gpsAccuracy;
  String? _photoPath;
  String? _guessedHint;
  bool _watermarkEnabled = AppPreferences.photoWatermarkEnabled;
  bool _locating = false;
  bool _pickingPhoto = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.existingPin;
    final splitRoadSoi = parseRoadAndSoi(p?.roadOrSoi ?? '');
    _houseNoCtrl = TextEditingController(text: p?.houseNo ?? widget.initialHouseNo ?? '');
    _mooCtrl = TextEditingController(text: p?.moo ?? widget.initialMoo ?? '');
    _soiCtrl = TextEditingController(
      text: p != null ? splitRoadSoi.soi : (widget.initialSoi ?? ''),
    );
    _roadCtrl = TextEditingController(
      text: p != null ? splitRoadSoi.road : (widget.initialRoad ?? ''),
    );
    _subdistrictCtrl = TextEditingController(text: p?.subdistrict ?? widget.initialSubdistrict ?? '');
    _districtCtrl = TextEditingController(text: p?.district ?? widget.initialDistrict ?? '');
    _refCodeCtrl = TextEditingController(text: p?.refCode ?? widget.initialRefCode ?? '');
    _assigneeCtrl = TextEditingController(
      text: p != null ? p.assignee : AppPreferences.defaultAssignee,
    );
    _recipientNameCtrl = TextEditingController(text: p?.recipientName ?? '');
    _recipientRoleCtrl = TextEditingController(text: p?.recipientRole ?? '');
    _noteCtrl = TextEditingController(text: p?.note ?? widget.initialNote ?? '');

    final lat = p?.lat ?? widget.initialLat;
    final lng = p?.lng ?? widget.initialLng;
    _latCtrl = TextEditingController(text: lat != null ? lat.toStringAsFixed(6) : '');
    _lngCtrl = TextEditingController(text: lng != null ? lng.toStringAsFixed(6) : '');

    _zoneCode = (p?.zoneCode != null && p!.zoneCode!.isNotEmpty) ? p.zoneCode : null;
    _visitStatus = p?.visitStatus ?? 'PENDING_VISIT';
    _gpsAccuracy = p?.gpsAccuracy ?? widget.initialAccuracy;
    _photoPath = (p?.photoPath != null && p!.photoPath!.isNotEmpty) ? p.photoPath : null;

    if (p == null && lat != null && lng != null) {
      _autoGuessAddress(lat, lng);
    }
  }

  Future<void> _autoGuessAddress(double lat, double lng, {bool overwriteEmptyOnly = true}) async {
    final guess = await widget.db.findNearestVillageAddress(lat, lng);
    if (guess == null || !mounted) return;
    final guessedRoadSoi = parseRoadAndSoi(
      [if (guess.soi.isNotEmpty) guess.soi, if (guess.road.isNotEmpty) guess.road].join(' '),
    );
    final guessedSoi = guessedRoadSoi.soi;
    final guessedRoad = guessedRoadSoi.road;
    setState(() {
      if (!overwriteEmptyOnly || _mooCtrl.text.trim().isEmpty) {
        if (guess.moo.isNotEmpty) _mooCtrl.text = guess.moo;
      }
      if (!overwriteEmptyOnly || _soiCtrl.text.trim().isEmpty) {
        if (guessedSoi.isNotEmpty) _soiCtrl.text = guessedSoi;
      }
      if (!overwriteEmptyOnly || _roadCtrl.text.trim().isEmpty) {
        if (guessedRoad.isNotEmpty) _roadCtrl.text = guessedRoad;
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
          '${guess.soi.isNotEmpty ? ' ${guess.soi}' : ''}'
          '${guess.road.isNotEmpty ? ' ${guess.road}' : ''}'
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
    _assigneeCtrl.dispose();
    _recipientNameCtrl.dispose();
    _recipientRoleCtrl.dispose();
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

  Future<void> _handlePhotoAction({required bool fromCamera}) async {
    if (_pickingPhoto) return;
    setState(() => _pickingPhoto = true);
    try {
      final result = fromCamera
          ? await _photoService.takePhoto()
          : await _photoService.pickPhotoFromGallery();
      if (result == null || !mounted) return;

      setState(() {
        _photoPath = result.savedPath;
      });

      if (result.hasGps) {
        setState(() {
          _latCtrl.text = result.lat!.toStringAsFixed(6);
          _lngCtrl.text = result.lng!.toStringAsFixed(6);
        });
        await _autoGuessAddress(result.lat!, result.lng!, overwriteEmptyOnly: false);
      }

      if (_watermarkEnabled) {
        final wmLat = result.lat ?? double.tryParse(_latCtrl.text.trim());
        final wmLng = result.lng ?? double.tryParse(_lngCtrl.text.trim());
        final lines = CameraPhotoService.formatWatermarkLines(
          houseNo: _houseNoCtrl.text.trim(),
          moo: _mooCtrl.text.trim(),
          subdistrict: _subdistrictCtrl.text.trim(),
          lat: wmLat,
          lng: wmLng,
        );
        await _photoService.stampWatermark(result.savedPath, lines);
        // Evict image cache so Flutter renders the freshly watermarked JPEG immediately
        await FileImage(File(result.savedPath)).evict();
        if (mounted) setState(() {});
      }

      if (result.hasGps) {
        _showSnack(
          'ดึงพิกัด GPS จากภาพสำเร็จ${_watermarkEnabled ? ' และประทับลายน้ำแล้ว' : ''}',
        );
      } else {
        _showSnack(
          fromCamera
              ? 'บันทึกรูปหน้าบ้าน${_watermarkEnabled ? 'พร้อมลายน้ำ (วัน-พิกัด-บ้านเลขที่)' : ''}แล้ว'
              : 'แนบรูปแล้ว${_watermarkEnabled ? ' (ประทับลายน้ำแล้ว)' : ''}',
        );
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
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
      if (existing == null) {
        final dupWarning = await _findDuplicateWarning(lat, lng);
        if (dupWarning != null && mounted) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('พบหมุดที่อาจซ้ำกัน'),
              content: Text('$dupWarning\n\nต้องการบันทึกเป็นหมุดใหม่เพิ่มหรือไม่?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('ยกเลิก'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('บันทึกเพิ่ม'),
                ),
              ],
            ),
          );
          if (proceed != true) {
            return;
          }
        }
      }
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
          photoPath: Value(_photoPath),
          photoDriveId: Value(
            _photoPath == existing?.photoPath ? existing?.photoDriveId : null,
          ),
          assignee: Value(_assigneeCtrl.text.trim()),
          recipientName: Value(_recipientNameCtrl.text.trim()),
          recipientRole: Value(_recipientRoleCtrl.text.trim()),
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

  Future<String?> _findDuplicateWarning(double lat, double lng) async {
    const delta = 0.0005; // ~55 m
    final nearby = await widget.db.getPinsInBounds(
      south: lat - delta,
      north: lat + delta,
      west: lng - delta,
      east: lng + delta,
      limit: 20,
    );
    for (final p in nearby) {
      final dist = PinImportService.haversineMeters(lat, lng, p.lat, p.lng);
      if (dist <= 15.0) {
        return 'พบหมุดเดิมอยู่ใกล้มาก: บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''} (ห่าง ${dist.round()} ม.)';
      }
    }
    final house = _houseNoCtrl.text.trim().toLowerCase();
    final moo = _mooCtrl.text.trim().toLowerCase();
    final sub = _subdistrictCtrl.text.trim().toLowerCase();
    if (house.isNotEmpty) {
      final all = await widget.db.searchPins(_houseNoCtrl.text.trim(), limit: 20);
      for (final p in all) {
        if (p.houseNo.trim().toLowerCase() == house &&
            p.moo.trim().toLowerCase() == moo &&
            p.subdistrict.trim().toLowerCase() == sub) {
          return 'มีหมุดบ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}${p.subdistrict.isNotEmpty ? ' ต.${p.subdistrict}' : ''} อยู่ในระบบแล้ว';
        }
      }
    }
    return null;
  }

  Future<void> _dictateSingleField(TextEditingController ctrl, String prompt) async {
    FocusScope.of(context).unfocus();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final res = await _voiceService.listen(prompt: prompt);
    if (!mounted) return;
    if (res.errorMessage != null) {
      _showSnack(res.errorMessage!);
      return;
    }
    if (!res.hasText) return;
    setState(() => ctrl.text = res.text!.trim());
  }

  Future<void> _dictateSmartPinForm() async {
    FocusScope.of(context).unfocus();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final res = await _voiceService.listen(
      prompt: 'พูดข้อมูล เช่น บ้านเลขที่ 45 หมู่ 2 ซอย 5 ชื่อ สมชาย ฐานะ จำเลย...',
    );
    if (!mounted) return;
    if (res.errorMessage != null) {
      _showSnack(res.errorMessage!);
      return;
    }
    if (!res.hasText) return;
    final spoken = res.text!;
    final parsed = SmartSearchHelper.parseVoicePinForm(spoken);
    final filled = <String>[];
    setState(() {
      if (parsed.houseNo.isNotEmpty) {
        _houseNoCtrl.text = parsed.houseNo;
        filled.add('บ้านเลขที่');
      }
      if (parsed.moo.isNotEmpty) {
        _mooCtrl.text = parsed.moo;
        filled.add('หมู่');
      }
      if (parsed.soi.isNotEmpty) {
        _soiCtrl.text = parsed.soi;
        filled.add('ซอย');
      }
      if (parsed.road.isNotEmpty) {
        _roadCtrl.text = parsed.road;
        filled.add('ถนน');
      }
      if (parsed.subdistrict.isNotEmpty) {
        _subdistrictCtrl.text = parsed.subdistrict;
        filled.add('ตำบล');
      }
      if (parsed.district.isNotEmpty) {
        _districtCtrl.text = parsed.district;
        filled.add('อำเภอ');
      }
      if (parsed.recipientName.isNotEmpty) {
        _recipientNameCtrl.text = parsed.recipientName;
        filled.add('ชื่อผู้รับ');
      }
      if (parsed.recipientRole.isNotEmpty) {
        _recipientRoleCtrl.text = parsed.recipientRole;
        filled.add('ฐานะ');
      }
      if (parsed.note.isNotEmpty) {
        _noteCtrl.text = parsed.note;
        filled.add('หมายเหตุ');
      }
    });
    if (filled.isEmpty) {
      setState(() {
        _noteCtrl.text = _noteCtrl.text.trim().isEmpty
            ? spoken.trim()
            : '${_noteCtrl.text.trim()}, ${spoken.trim()}';
      });
      _showSnack('บันทึกข้อความลงหมายเหตุแล้ว: "$spoken"');
    } else {
      _showSnack('กรอกอัตโนมัติแล้ว (${filled.join(', ')})');
    }
  }

  void _appendQuickNote(String tag) {
    final cur = _noteCtrl.text.trim();
    if (cur.contains(tag)) return;
    setState(() {
      _noteCtrl.text = cur.isEmpty ? tag : '$cur, $tag';
      _noteCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _noteCtrl.text.length),
      );
    });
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

  Widget _sectionLabel(BuildContext context, IconData icon, String title) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: scheme.primary),
          const SizedBox(width: 6),
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Divider(height: 1, color: scheme.outlineVariant)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existingPin != null;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 6, 16, 12 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    isEdit ? 'แก้ไขหมุดบ้านเลขที่' : 'ปักหมุดบ้านใหม่',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _dictateSmartPinForm,
                  icon: const Icon(Icons.mic, size: 17),
                  label: const Text('กรอกด้วยเสียง', style: TextStyle(fontSize: 12.5)),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                ),
                const SizedBox(width: 4),
                if (isEdit) ...[
                  IconButton(
                    tooltip: 'แชร์ QR ออฟไลน์',
                    icon: const Icon(Icons.qr_code_2, color: Colors.teal),
                    onPressed: () => QrShareSheet.showShare(
                      context,
                      db: widget.db,
                      pins: [widget.existingPin!],
                    ),
                  ),
                ],
                if (isEdit)
                  IconButton(
                    tooltip: 'ลบหมุด',
                    onPressed: _softDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Flexible(
              child: SingleChildScrollView(
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_guessedHint != null) ...[
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 6),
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
                      _sectionLabel(context, Icons.home_outlined, '1. ที่อยู่บ้านเลขที่'),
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
              _sectionLabel(context, Icons.fact_check_outlined, '2. สถานะ โซน และหมายเหตุ'),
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
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: kQuickFieldNotes
                    .map(
                      (tag) => ActionChip(
                        label: Text(tag, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _appendQuickNote(tag),
                      ),
                    )
                    .toList(growable: false),
              ),
              _sectionLabel(context, Icons.person_outline, '3. ข้อมูลผู้รับ / พิกัด / รูปถ่าย'),
              TextFormField(
                controller: _recipientNameCtrl,
                decoration: InputDecoration(
                  labelText: 'ชื่อผู้รับ',
                  hintText: 'เช่น นายสมชาย ใจดี',
                  prefixIcon: const Icon(Icons.person_outline, size: 18),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'พูดชื่อผู้รับ',
                    icon: const Icon(Icons.mic_none, size: 19),
                    onPressed: () => _dictateSingleField(_recipientNameCtrl, 'พูดชื่อผู้รับ...'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _recipientRoleCtrl,
                decoration: InputDecoration(
                  labelText: 'ฐานะที่เกี่ยวข้อง',
                  hintText: 'เช่น เจ้าบ้าน, จำเลย, โจทก์, พยาน, ผู้รับมอบอำนาจ',
                  prefixIcon: const Icon(Icons.assignment_ind_outlined, size: 18),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'พูดฐานะที่เกี่ยวข้อง',
                    icon: const Icon(Icons.mic_none, size: 19),
                    onPressed: () => _dictateSingleField(_recipientRoleCtrl, 'พูดฐานะที่เกี่ยวข้อง...'),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: kQuickRecipientRoles
                    .map(
                      (role) => ChoiceChip(
                        label: Text(role, style: const TextStyle(fontSize: 11.5)),
                        visualDensity: VisualDensity.compact,
                        selected: _recipientRoleCtrl.text.trim() == role,
                        onSelected: (_) => setState(() => _recipientRoleCtrl.text = role),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _assigneeCtrl,
                decoration: const InputDecoration(
                  labelText: 'ผู้รับผิดชอบ / ทีม',
                  hintText: 'เช่น ทีม A, จนท.สมชาย',
                  prefixIcon: Icon(Icons.badge_outlined, size: 18),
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
                    Flexible(
                      child: Builder(
                        builder: (ctx) {
                          final acc = _gpsAccuracy!;
                          final Color bg;
                          final Color fg;
                          final String label;
                          final IconData icon;
                          if (acc <= 10.0) {
                            bg = const Color(0xFFE8F5E9);
                            fg = const Color(0xFF1B5E20);
                            label = '±${acc.toStringAsFixed(1)} ม. · แม่นยำมาก';
                            icon = Icons.gps_fixed;
                          } else if (acc <= 25.0) {
                            bg = const Color(0xFFFFF8E1);
                            fg = const Color(0xFFE65100);
                            label = '±${acc.toStringAsFixed(0)} ม. · พอใช้';
                            icon = Icons.gps_not_fixed;
                          } else {
                            bg = const Color(0xFFFFEBEE);
                            fg = const Color(0xFFB71C1C);
                            label = '±${acc.toStringAsFixed(0)} ม. · คลาดเคลื่อน แนะนำจับใหม่';
                            icon = Icons.warning_amber_rounded;
                          }
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: bg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: fg.withValues(alpha: 0.35)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(icon, size: 14, color: fg),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    label,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: fg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'รูปถ่ายหน้าบ้าน / ลายน้ำวัน-พิกัด-บ้านเลขที่',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  Switch(
                    value: _watermarkEnabled,
                    onChanged: (v) => setState(() => _watermarkEnabled = v),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickingPhoto ? null : () => _handlePhotoAction(fromCamera: true),
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text('ถ่ายรูปหน้าบ้าน'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _pickingPhoto ? null : () => _handlePhotoAction(fromCamera: false),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('เลือกรูป / ดึงพิกัด EXIF'),
                  ),
                ],
              ),
              if (_photoPath != null && File(_photoPath!).existsSync()) ...[
                const SizedBox(height: 8),
                Stack(
                  children: [
                    GestureDetector(
                      onTap: () => PhotoViewerDialog.show(
                        context,
                        photoPath: _photoPath!,
                        title: _houseNoCtrl.text.trim().isNotEmpty
                            ? 'บ้านเลขที่ ${_houseNoCtrl.text.trim()}'
                            : 'รูปถ่ายหน้าบ้าน',
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(_photoPath!),
                          height: 120,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          cacheWidth: 640,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: Colors.black54,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          color: Colors.white,
                          tooltip: 'ลบรูปนี้',
                          onPressed: () => setState(() => _photoPath = null),
                          icon: const Icon(Icons.close),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (isEdit) ...[
                const SizedBox(height: 12),
                _buildVisitTimelineSection(widget.existingPin!),
              ],
              const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 16),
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
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.check, size: 18),
                    label: Text(_saving ? 'กำลังบันทึก...' : 'บันทึกหมุด'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVisitTimelineSection(HousePin pin) {
    return StreamBuilder<List<VisitLog>>(
      stream: widget.db.watchVisitLogsForPin(pin.id),
      builder: (context, snapshot) {
        final logs = snapshot.data ?? const <VisitLog>[];
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.history, size: 18, color: Colors.teal),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'ประวัติการเยี่ยม (${logs.length} ครั้ง)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openAddVisitLogDialog(pin),
                    icon: const Icon(Icons.add_circle_outline, size: 17),
                    label: const Text('บันทึกรอบใหม่', style: TextStyle(fontSize: 12.5)),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
                ],
              ),
              if (logs.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'ยังไม่มีประวัติการเยี่ยมหลายรอบ กด "บันทึกรอบใหม่" เพื่อเก็บประวัติพร้อมรูปถ่ายเพิ่มเติม',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                )
              else
                ...logs.map((log) {
                  final statusLabel = switch (log.visitStatus) {
                    'VISITED' => 'เยี่ยมแล้ว',
                    'NOT_HOME' => 'ไม่พบตัว',
                    _ => 'รอเยี่ยม',
                  };
                  final statusColor = switch (log.visitStatus) {
                    'VISITED' => Colors.green.shade700,
                    'NOT_HOME' => Colors.orange.shade800,
                    _ => Colors.blue.shade700,
                  };
                  final dateStr = PdfReportService.formatThaiBuddhistDate(log.visitedAt);
                  final hasPhoto = log.photoPath != null &&
                      log.photoPath!.isNotEmpty &&
                      File(log.photoPath!).existsSync();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: statusColor.withAlpha(28),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: statusColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'วันที่ $dateStr${log.assignee.isNotEmpty ? ' • ${log.assignee}' : ''}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                              if (log.note.isNotEmpty)
                                Text(log.note, style: const TextStyle(fontSize: 12)),
                            ],
                          ),
                        ),
                        if (hasPhoto)
                          GestureDetector(
                            onTap: () => PhotoViewerDialog.show(
                              context,
                              photoPath: log.photoPath!,
                              title: 'บ้านเลขที่ ${pin.houseNo} · วันที่ $dateStr',
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.file(
                                File(log.photoPath!),
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                                cacheWidth: 160,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openAddVisitLogDialog(HousePin pin) async {
    var status = 'VISITED';
    final noteCtrl = TextEditingController();
    String? logPhotoPath;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('บันทึกการเยี่ยมรอบใหม่'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'VISITED', label: Text('เยี่ยมแล้ว')),
                    ButtonSegment(value: 'NOT_HOME', label: Text('ไม่พบตัว')),
                  ],
                  selected: {status},
                  onSelectionChanged: (s) => setDlgState(() => status = s.first),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'บันทึกเพิ่มเติม',
                    hintText: 'เช่น พบเจ้าบ้าน / ฝากเอกสารไว้',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () async {
                    final res = await _photoService.takePhoto();
                    if (res == null) return;
                    if (_watermarkEnabled) {
                      final lines = CameraPhotoService.formatWatermarkLines(
                        houseNo: _houseNoCtrl.text.trim(),
                        moo: _mooCtrl.text.trim(),
                        subdistrict: _subdistrictCtrl.text.trim(),
                        lat: res.lat ?? double.tryParse(_latCtrl.text.trim()) ?? pin.lat,
                        lng: res.lng ?? double.tryParse(_lngCtrl.text.trim()) ?? pin.lng,
                      );
                      await _photoService.stampWatermark(res.savedPath, lines);
                    }
                    setDlgState(() => logPhotoPath = res.savedPath);
                  },
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: Text(logPhotoPath == null ? 'ถ่ายรูปประกอบรอบนี้' : 'ถ่ายรูปใหม่แล้ว (เปลี่ยนรูป)'),
                ),
                if (logPhotoPath != null && File(logPhotoPath!).existsSync()) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(logPhotoPath!),
                      height: 90,
                      fit: BoxFit.cover,
                      cacheWidth: 400,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('บันทึก')),
          ],
        ),
      ),
    );

    if (saved == true) {
      await widget.db.insertVisitLog(
        VisitLogsCompanion.insert(
          id: const Uuid().v4(),
          pinId: pin.id,
          visitStatus: Value(status),
          note: Value(noteCtrl.text.trim()),
          photoPath: Value(logPhotoPath),
          assignee: Value(_assigneeCtrl.text.trim()),
          visitedAt: DateTime.now().toUtc(),
        ),
      );
      if (status == 'VISITED' && mounted) {
        setState(() => _visitStatus = 'VISITED');
      }
      if (logPhotoPath != null && _photoPath == null && mounted) {
        setState(() => _photoPath = logPhotoPath);
      }
      _showSnack('บันทึกประวัติการเยี่ยมรอบใหม่แล้ว');
    }
    noteCtrl.dispose();
  }
}
