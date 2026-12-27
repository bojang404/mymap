import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';

/// Generates native Thai A4 PDF field reports via Android `PdfDocument`
/// (native Thai typography + embedded watermarked photo thumbnails, zero font bloat).
class PdfReportService {
  const PdfReportService();

  static const MethodChannel channel = MethodChannel('org.phnc.mymap/pdf_report');

  static String formatThaiBuddhistDate(DateTime dt) {
    final local = dt.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final yyyy = local.year + 543;
    return '$dd/$mm/$yyyy';
  }

  /// Generates a PDF report file on disk and returns its absolute path.
  Future<String?> generateFieldReportPdf({
    required List<HousePin> pins,
    required String title,
    String assigneeFilter = '',
  }) async {
    final now = DateTime.now();
    final total = pins.length;
    final visited = pins.where((p) => p.visitStatus == 'VISITED').length;
    final pending = total - visited;
    final pct = total == 0 ? 0 : ((visited / total) * 100).round();

    final rows = pins.map((p) {
      final address = [
        'บ้านเลขที่ ${p.houseNo}',
        if (p.moo.isNotEmpty) 'ม.${p.moo}',
        if (p.roadOrSoi.isNotEmpty) p.roadOrSoi,
        if (p.subdistrict.isNotEmpty) 'ต.${p.subdistrict}',
        if (p.district.isNotEmpty) 'อ.${p.district}',
      ].join(' ');
      final recipientInfo = [
        if (p.recipientName.isNotEmpty) 'ผู้รับ: ${p.recipientName}',
        if (p.recipientRole.isNotEmpty) '(${p.recipientRole})',
      ].join(' ');
      final combinedNote = [
        if (recipientInfo.isNotEmpty) recipientInfo,
        if (p.note.isNotEmpty) p.note,
      ].join(' • ');
      return <String, dynamic>{
        'address': address,
        'coords': '${p.lat.toStringAsFixed(5)}, ${p.lng.toStringAsFixed(5)}',
        'status': p.visitStatus == 'VISITED' ? 'เยี่ยมแล้ว' : 'รอเยี่ยม',
        'assignee': p.assignee.isEmpty ? '-' : p.assignee,
        'note': combinedNote,
        'date': formatThaiBuddhistDate(p.updatedAt),
        'photoPath': p.photoPath ?? '',
      };
    }).toList();

    final path = await channel.invokeMethod<String>('generateFieldReportPdf', {
      'title': title,
      'dateText': formatThaiBuddhistDate(now),
      'summaryText':
          'ทั้งหมด $total หลัง  •  เยี่ยมแล้ว $visited หลัง ($pct%)  •  รอเยี่ยม $pending หลัง'
          '${assigneeFilter.isNotEmpty ? '  •  ผู้รับผิดชอบ: $assigneeFilter' : ''}',
      'rows': rows,
    });
    return path;
  }

  Future<bool> generateAndShare({
    required List<HousePin> pins,
    String title = 'รายงานผลการลงพื้นที่ — MyMap',
    String assigneeFilter = '',
  }) async {
    final path = await generateFieldReportPdf(
      pins: pins,
      title: title,
      assigneeFilter: assigneeFilter,
    );
    if (path == null || path.isEmpty) return false;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(path, mimeType: 'application/pdf')],
        text: '$title (${pins.length} รายการ)',
      ),
    );
    return true;
  }
}
