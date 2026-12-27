import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../db/app_database.dart';
import '../../features/pins/pin_editor_sheet.dart';

enum PinExportFormat { kml, csv, geojson }

/// Exports filtered [HousePin] records into rich KML (with status-colored pins
/// and ExtendedData), Thai-Excel UTF-8 BOM CSV (with clickable Google Maps URLs),
/// or standard RFC 7946 GeoJSON.
class PinExportService {
  const PinExportService();

  static List<HousePin> filterPins(
    List<HousePin> pins, {
    String? visitStatus,
    String? district,
    String? subdistrict,
    String? zoneCode,
  }) {
    return pins.where((pin) {
      if (visitStatus != null && visitStatus.isNotEmpty && pin.visitStatus != visitStatus) {
        return false;
      }
      if (district != null && district.isNotEmpty && pin.district.trim() != district.trim()) {
        return false;
      }
      if (subdistrict != null &&
          subdistrict.isNotEmpty &&
          pin.subdistrict.trim() != subdistrict.trim()) {
        return false;
      }
      if (zoneCode != null && zoneCode.isNotEmpty && (pin.zoneCode ?? '') != zoneCode) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  static String dateStamp([DateTime? now]) {
    final d = now ?? DateTime.now();
    return '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
  }

  static String googleMapsUrl(double lat, double lng) =>
      'https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';

  /// Builds KML 2.2 with status-colored icons (green=visited, blue=pending)
  /// and complete `<ExtendedData>` for lossless round-trip import into MyMap.
  static String buildKml(List<HousePin> pins) {
    final placemarks = pins.map((pin) {
      final title = 'บ้านเลขที่ ${pin.houseNo}${pin.moo.isNotEmpty ? ' ม.${pin.moo}' : ''}';
      final statusTh = pin.visitStatus == 'VISITED'
          ? 'เยี่ยมแล้ว'
          : pin.visitStatus == 'NOT_FOUND'
              ? 'ไม่พบผู้พัก'
              : 'รอเยี่ยม';
      final styleRef = pin.visitStatus == 'VISITED' ? '#visited' : '#pending';
      final descLines = <String>[
        if (pin.roadOrSoi.isNotEmpty) pin.roadOrSoi,
        if (pin.subdistrict.isNotEmpty || pin.district.isNotEmpty)
          'ต.${pin.subdistrict} อ.${pin.district} จ.${pin.province}',
        if (pin.zoneCode != null && pin.zoneCode!.isNotEmpty) 'โซน: ${pin.zoneCode}',
        'สถานะ: $statusTh',
        if (pin.recipientName.isNotEmpty || pin.recipientRole.isNotEmpty)
          'ผู้รับ: ${pin.recipientName}${pin.recipientRole.isNotEmpty ? ' (${pin.recipientRole})' : ''}',
        if (pin.assignee.isNotEmpty) 'ผู้รับผิดชอบ: ${pin.assignee}',
        if (pin.refCode != null && pin.refCode!.isNotEmpty) 'รหัสอ้างอิง: ${pin.refCode}',
        if (pin.note.isNotEmpty) 'หมายเหตุ: ${pin.note}',
      ];

      String dataTag(String key, String value) =>
          '        <Data name="$key"><value>${_escapeXml(value)}</value></Data>';

      return '''
    <Placemark>
      <name>${_escapeXml(title)}</name>
      <styleUrl>$styleRef</styleUrl>
      <description>${_escapeXml(descLines.join('\n'))}</description>
      <ExtendedData>
${dataTag('id', pin.id)}
${dataTag('house_no', pin.houseNo)}
${dataTag('moo', pin.moo)}
${dataTag('road_or_soi', pin.roadOrSoi)}
${dataTag('subdistrict', pin.subdistrict)}
${dataTag('district', pin.district)}
${dataTag('province', pin.province)}
${dataTag('zone_code', pin.zoneCode ?? '')}
${dataTag('visit_status', pin.visitStatus)}
${dataTag('recipient_name', pin.recipientName)}
${dataTag('recipient_role', pin.recipientRole)}
${dataTag('assignee', pin.assignee)}
${dataTag('ref_code', pin.refCode ?? '')}
${dataTag('note', pin.note)}
      </ExtendedData>
      <Point>
        <coordinates>${pin.lng.toStringAsFixed(6)},${pin.lat.toStringAsFixed(6)},0</coordinates>
      </Point>
    </Placemark>''';
    }).join('\n');

    return '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document>
    <name>MyMap House Pins</name>
    <Style id="visited">
      <IconStyle>
        <color>ff327d2e</color>
        <scale>1.1</scale>
        <Icon><href>http://maps.google.com/mapfiles/kml/paddle/grn-circle.png</href></Icon>
      </IconStyle>
    </Style>
    <Style id="pending">
      <IconStyle>
        <color>ffbd7702</color>
        <scale>1.1</scale>
        <Icon><href>http://maps.google.com/mapfiles/kml/paddle/blu-circle.png</href></Icon>
      </IconStyle>
    </Style>
$placemarks
  </Document>
</kml>''';
  }

  /// Builds UTF-8 BOM CSV bytes for Thai Excel compatibility, including split
  /// `soi`/`road`, clickable `google_maps_url`, and ISO `updated_at`.
  static List<int> buildCsvBytes(List<HousePin> pins) {
    String esc(String? v) => '"${(v ?? '').replaceAll('"', '""')}"';

    final buf = StringBuffer()
      ..writeln(
        'house_no,moo,soi,road,road_or_soi,subdistrict,district,province,'
        'zone_code,visit_status,recipient_name,recipient_role,assignee,ref_code,note,lat,lng,google_maps_url,sync_status,updated_at',
      );

    for (final pin in pins) {
      final split = parseRoadAndSoi(pin.roadOrSoi);
      buf.writeln([
        esc(pin.houseNo),
        esc(pin.moo),
        esc(split.soi),
        esc(split.road),
        esc(pin.roadOrSoi),
        esc(pin.subdistrict),
        esc(pin.district),
        esc(pin.province),
        esc(pin.zoneCode),
        esc(pin.visitStatus),
        esc(pin.recipientName),
        esc(pin.recipientRole),
        esc(pin.assignee),
        esc(pin.refCode),
        esc(pin.note),
        pin.lat.toStringAsFixed(6),
        pin.lng.toStringAsFixed(6),
        esc(googleMapsUrl(pin.lat, pin.lng)),
        esc(pin.syncStatus),
        esc(pin.updatedAt.toUtc().toIso8601String()),
      ].join(','));
    }

    return <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(buf.toString())];
  }

  /// Builds RFC 7946 GeoJSON FeatureCollection for QGIS / GIS workflows.
  static String buildGeoJson(List<HousePin> pins) {
    final fc = {
      'type': 'FeatureCollection',
      'features': pins.map((pin) {
        final split = parseRoadAndSoi(pin.roadOrSoi);
        return {
          'type': 'Feature',
          'id': pin.id,
          'geometry': {
            'type': 'Point',
            'coordinates': [
              double.parse(pin.lng.toStringAsFixed(6)),
              double.parse(pin.lat.toStringAsFixed(6)),
            ],
          },
          'properties': {
            'id': pin.id,
            'house_no': pin.houseNo,
            'moo': pin.moo,
            'soi': split.soi,
            'road': split.road,
            'road_or_soi': pin.roadOrSoi,
            'subdistrict': pin.subdistrict,
            'district': pin.district,
            'province': pin.province,
            'zone_code': pin.zoneCode ?? '',
            'visit_status': pin.visitStatus,
            'recipient_name': pin.recipientName,
            'recipient_role': pin.recipientRole,
            'assignee': pin.assignee,
            'ref_code': pin.refCode ?? '',
            'note': pin.note,
            'google_maps_url': googleMapsUrl(pin.lat, pin.lng),
            'sync_status': pin.syncStatus,
            'updated_at': pin.updatedAt.toUtc().toIso8601String(),
          },
        };
      }).toList(growable: false),
    };
    return const JsonEncoder.withIndent('  ').convert(fc);
  }

  Future<File> exportAndShare(
    List<HousePin> pins, {
    required PinExportFormat format,
    String? tagSuffix,
  }) async {
    final stamp = dateStamp();
    final suffix = (tagSuffix != null && tagSuffix.isNotEmpty) ? '_$tagSuffix' : '';
    final ext = switch (format) {
      PinExportFormat.kml => 'kml',
      PinExportFormat.csv => 'csv',
      PinExportFormat.geojson => 'geojson',
    };
    final dir = await getTemporaryDirectory();
    final file = File(p.join(dir.path, 'mymap_pins_$stamp$suffix.$ext'));

    switch (format) {
      case PinExportFormat.kml:
        await file.writeAsString(buildKml(pins), encoding: utf8, flush: true);
      case PinExportFormat.csv:
        await file.writeAsBytes(buildCsvBytes(pins), flush: true);
      case PinExportFormat.geojson:
        await file.writeAsString(buildGeoJson(pins), encoding: utf8, flush: true);
    }

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'ส่งออกหมุด MyMap (${pins.length} หลัง · ${ext.toUpperCase()})',
      ),
    );
    return file;
  }

  static String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
