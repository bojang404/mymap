import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/config/app_preferences.dart';
import '../../core/court/court_allowance_calculator.dart';
import '../../core/court/village_leader_store.dart';
import '../../core/io/camera_photo_service.dart';
import '../../core/routing/mission_queue_service.dart';

class CourtDeliveryCheckInResult {
  const CourtDeliveryCheckInResult({
    required this.deliveryStatus,
    required this.visitStatus,
    required this.note,
    this.photoPath,
    this.photo2Path,
    this.updateGps = false,
    this.lat,
    this.lng,
  });

  /// Exact Court Pin Map `delivery_status` string:
  /// `'ปิดหมาย'`, `'ส่งได้ (รับหมายไว้)'`, `'ส่งไม่ได้ (ไม่พบบ้านเลขที่)'`,
  /// `'ส่งไม่ได้ (ย้ายออก)'`, or `'รอส่งหมาย (นำเข้า)'`.
  final String deliveryStatus;

  /// Mapped MyMap `visit_status`: `'VISITED'`, `'NOT_FOUND'`, or `'PENDING_VISIT'`.
  final String visitStatus;

  final String note;
  final String? photoPath;
  final String? photo2Path;
  final bool updateGps;
  final double? lat;
  final double? lng;
}

/// Interactive Court Delivery Result sheet matching Court Pin Map's exact
/// 5 legal delivery statuses, optional GPS pin update, dual 640px@68% watermarked
/// photos (`image_url` + `image_url_2`), live official rate badge, due-date alert,
/// and 1-tap village leader phone call.
class CourtDeliveryCheckInSheet extends StatefulWidget {
  const CourtDeliveryCheckInSheet({
    super.key,
    required this.stop,
    this.initialGps,
    this.leaders = const [],
  });

  final MissionStop stop;
  final Position? initialGps;
  final List<VillageLeaderContact> leaders;

  static Future<CourtDeliveryCheckInResult?> show(
    BuildContext context, {
    required MissionStop stop,
    Position? initialGps,
    List<VillageLeaderContact> leaders = const [],
  }) {
    return showModalBottomSheet<CourtDeliveryCheckInResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => CourtDeliveryCheckInSheet(
        stop: stop,
        initialGps: initialGps,
        leaders: leaders,
      ),
    );
  }

  @override
  State<CourtDeliveryCheckInSheet> createState() => _CourtDeliveryCheckInSheetState();
}

class _CourtDeliveryCheckInSheetState extends State<CourtDeliveryCheckInSheet> {
  static const List<String> _quickCourtNotes = [
    'ปิดหมายไว้หน้าบ้าน',
    'รั้วล็อกเข้าไม่ได้',
    'เจ้าตัวรับหมายไว้เอง',
    'ถามผู้ใหญ่บ้านแล้วไม่พบ',
    'รื้อถอน/บ้านร้าง',
    'บ้านไม้ยกสูง',
  ];

  final _photoService = const CameraPhotoService();
  final _noteCtrl = TextEditingController();

  String _deliveryStatus = 'ปิดหมาย';
  String _visitStatus = 'VISITED';
  bool _updateGps = true;
  bool _takingPhoto = false;
  bool _takingPhoto2 = false;
  String? _photoPath;
  String? _photo2Path;
  Position? _gps;

  @override
  void initState() {
    super.initState();
    _gps = widget.initialGps;
    _refreshGpsQuietly();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshGpsQuietly() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return;
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always && perm != LocationPermission.whileInUse) return;
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 6),
        ),
      );
      if (mounted) setState(() => _gps = pos);
    } catch (_) {}
  }

  void _selectStatus(String deliveryStatus, String visitStatus) {
    HapticFeedback.selectionClick();
    setState(() {
      _deliveryStatus = deliveryStatus;
      _visitStatus = visitStatus;
    });
  }

  void _appendNote(String chip) {
    final cur = _noteCtrl.text.trim();
    if (cur.contains(chip)) return;
    _noteCtrl.text = cur.isEmpty ? chip : '$cur, $chip';
  }

  Future<void> _takePhoto({bool second = false}) async {
    setState(() {
      if (second) {
        _takingPhoto2 = true;
      } else {
        _takingPhoto = true;
      }
    });
    try {
      final res = await _photoService.takePhoto();
      if (res == null || !mounted) return;
      if (AppPreferences.photoWatermarkEnabled) {
        final lines = CameraPhotoService.formatWatermarkLines(
          houseNo: widget.stop.houseNo.isNotEmpty ? widget.stop.houseNo : widget.stop.label,
          moo: widget.stop.moo,
          subdistrict: widget.stop.subdistrict,
          lat: res.lat ?? _gps?.latitude ?? widget.stop.lat,
          lng: res.lng ?? _gps?.longitude ?? widget.stop.lng,
        );
        await _photoService.stampWatermark(res.savedPath, lines);
      }
      if (!mounted) return;
      setState(() {
        if (second) {
          _photo2Path = res.savedPath;
        } else {
          _photoPath = res.savedPath;
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          if (second) {
            _takingPhoto2 = false;
          } else {
            _takingPhoto = false;
          }
        });
      }
    }
  }

  void _submit() {
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(
      CourtDeliveryCheckInResult(
        deliveryStatus: _deliveryStatus,
        visitStatus: _visitStatus,
        note: _noteCtrl.text.trim(),
        photoPath: _photoPath,
        photo2Path: _photo2Path,
        updateGps: _updateGps && _gps != null,
        lat: _gps?.latitude,
        lng: _gps?.longitude,
      ),
    );
  }

  Widget _statusCard({
    required String title,
    required String subtitle,
    required String deliveryStatus,
    required String visitStatus,
    required Color color,
  }) {
    final selected = _deliveryStatus == deliveryStatus;
    return Material(
      color: selected ? color.withValues(alpha: 0.16) : Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _selectStatus(deliveryStatus, visitStatus),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? color : Theme.of(context).colorScheme.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                  color: selected ? color : null,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.stop.dispatchSummaryLine;
    final dueInfo = CourtPinMetaStore.evaluateDueDate(widget.stop.dueDate);
    final officialRate = CourtAllowanceCalculator.getOfficialCourtRate(
      district: widget.stop.district,
      subdistrict: widget.stop.subdistrict,
      moo: widget.stop.moo,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.90),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.of(context).viewInsets.bottom + 14,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'บันทึกผลการส่งหมาย',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                if (officialRate != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '💰 ${officialRate.rate} บ.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1B5E20),
                      ),
                    ),
                  ),
              ],
            ),
            Text(
              widget.stop.label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (detail.isNotEmpty)
              Text(
                detail,
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            if (dueInfo != null || widget.leaders.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (dueInfo != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: dueInfo.badgeColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: dueInfo.badgeColor.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        '⏰ ${dueInfo.badgeLabel}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: dueInfo.badgeColor,
                        ),
                      ),
                    ),
                  ...widget.leaders.where((l) => l.phone.isNotEmpty).take(2).map(
                        (leader) => ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.phone, size: 14, color: Color(0xFF1B5E20)),
                          label: Text(
                            'โทร${leader.role}: ${leader.name.isNotEmpty ? leader.name : leader.phone}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () => CourtPinMetaStore.dialPhone(leader.phone),
                        ),
                      ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _statusCard(
                            title: '📌 ปิดหมาย',
                            subtitle: 'ไม่มีผู้รับ / ปฏิเสธรับ',
                            deliveryStatus: 'ปิดหมาย',
                            visitStatus: 'VISITED',
                            color: Colors.orange.shade800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _statusCard(
                            title: '✅ ส่งได้',
                            subtitle: 'มีผู้รับหมายไว้แล้ว',
                            deliveryStatus: 'ส่งได้ (รับหมายไว้)',
                            visitStatus: 'VISITED',
                            color: Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _statusCard(
                            title: '❌ ไม่พบบ้านเลขที่',
                            subtitle: 'ส่งไม่ได้ (หาบ้านไม่พบ)',
                            deliveryStatus: 'ส่งไม่ได้ (ไม่พบบ้านเลขที่)',
                            visitStatus: 'NOT_FOUND',
                            color: Colors.red.shade700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _statusCard(
                            title: '❌ ย้ายออก',
                            subtitle: 'ส่งไม่ได้ (ย้ายภูมิลำเนา)',
                            deliveryStatus: 'ส่งไม่ได้ (ย้ายออก)',
                            visitStatus: 'NOT_FOUND',
                            color: Colors.red.shade700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _statusCard(
                      title: '🔵 พักไว้ก่อน (รอส่งวันหลัง)',
                      subtitle: 'คงสถานะรอเยี่ยม + เก็บประวัติว่ามาตรวจแล้ว',
                      deliveryStatus: 'รอส่งหมาย (นำเข้า)',
                      visitStatus: 'PENDING_VISIT',
                      color: Colors.blue.shade700,
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      secondary: const Icon(Icons.my_location, color: Color(0xFF1565C0)),
                      title: const Text('อัปเดตพิกัดบ้านเป็น GPS ปัจจุบัน'),
                      subtitle: Text(
                        _gps != null
                            ? '${_gps!.latitude.toStringAsFixed(5)}, ${_gps!.longitude.toStringAsFixed(5)} (±${_gps!.accuracy.toStringAsFixed(0)} ม.)'
                            : 'กำลังจับสัญญาณ GPS...',
                      ),
                      value: _updateGps,
                      onChanged: (v) => setState(() => _updateGps = v),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _takingPhoto ? null : () => _takePhoto(second: false),
                            icon: _takingPhoto
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.camera_alt_outlined, size: 17),
                            label: Text(
                              _photoPath == null ? 'รูปที่ 1: หน้าบ้าน' : 'เปลี่ยนรูปที่ 1',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _takingPhoto2 ? null : () => _takePhoto(second: true),
                            icon: _takingPhoto2
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.add_a_photo_outlined, size: 17),
                            label: Text(
                              _photo2Path == null ? 'รูปที่ 2: ปิดหมาย' : 'เปลี่ยนรูปที่ 2',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if ((_photoPath != null && File(_photoPath!).existsSync()) ||
                        (_photo2Path != null && File(_photo2Path!).existsSync())) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (_photoPath != null && File(_photoPath!).existsSync())
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.file(
                                  File(_photoPath!),
                                  height: 96,
                                  fit: BoxFit.cover,
                                  cacheWidth: 640,
                                ),
                              ),
                            ),
                          if (_photoPath != null &&
                              File(_photoPath!).existsSync() &&
                              _photo2Path != null &&
                              File(_photo2Path!).existsSync())
                            const SizedBox(width: 8),
                          if (_photo2Path != null && File(_photo2Path!).existsSync())
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.file(
                                  File(_photo2Path!),
                                  height: 96,
                                  fit: BoxFit.cover,
                                  cacheWidth: 640,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _noteCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'หมายเหตุหน้างาน (ถ้ามี)',
                        hintText: 'เช่น ปิดหมายไว้ที่รั้วหน้าบ้าน / ภรรยารับไว้แทน',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: _quickCourtNotes
                          .map(
                            (tag) => ActionChip(
                              label: Text(tag, style: const TextStyle(fontSize: 11.5)),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _appendNote(tag),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(null),
                    child: const Text('ยกเลิก'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _submit,
                    icon: const Icon(Icons.check, size: 18),
                    label: const Text('บันทึกผล & ไปหลังถัดไป'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
