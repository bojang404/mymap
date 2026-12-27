import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xml/xml.dart';

class GoogleMapsIoService {
  static final _latLngPattern = RegExp(r'(-?\d+\.\d+)\s*,\s*(-?\d+\.\d+)');
  static final _d3d4Pattern = RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)');

  Future<bool> openInGoogleMaps({
    required double lat,
    required double lng,
    String? label,
    bool navigationMode = false,
  }) async {
    final query = label != null && label.isNotEmpty
        ? Uri.encodeComponent('$lat,$lng ($label)')
        : '$lat,$lng';
    final uri = navigationMode
        ? Uri.parse('google.navigation:q=$lat,$lng&mode=d')
        : Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    if (await canLaunchUrl(uri)) {
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }

  /// Opens Google Street View (360° street-level panorama) at the given coordinates.
  Future<bool> openStreetView({
    required double lat,
    required double lng,
  }) async {
    final nativeUri = Uri.parse('google.streetview:cbll=$lat,$lng');
    if (await canLaunchUrl(nativeUri)) {
      return launchUrl(nativeUri, mode: LaunchMode.externalApplication);
    }
    final webUri = Uri.parse(
      'https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=$lat,$lng',
    );
    return launchUrl(webUri, mode: LaunchMode.externalApplication);
  }

  /// Shares a clickable Google Maps location link via Android Share Sheet (e.g. LINE).
  Future<void> shareLocationLink({
    required double lat,
    required double lng,
    String? title,
    String? note,
  }) async {
    final url = 'https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    final lines = <String>[
      if (title != null && title.trim().isNotEmpty) title.trim(),
      if (note != null && note.trim().isNotEmpty) note.trim(),
      'พิกัด: ${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
      url,
    ];
    await SharePlus.instance.share(ShareParams(text: lines.join('\n')));
  }

  /// Builds a Google Maps multi-stop driving URL (supports up to 10 stops).
  Uri buildMultiStopUri({
    required List<(double lat, double lng)> stops,
    double? originLat,
    double? originLng,
  }) {
    if (stops.isEmpty) {
      return Uri.parse('https://www.google.com/maps');
    }
    final capped = stops.length > 10 ? stops.sublist(0, 10) : stops;
    final dest = capped.last;
    final waypoints = capped.length > 1 ? capped.sublist(0, capped.length - 1) : const <(double, double)>[];

    final params = <String, String>{
      'api': '1',
      'destination': '${dest.$1.toStringAsFixed(6)},${dest.$2.toStringAsFixed(6)}',
      'travelmode': 'driving',
    };
    if (originLat != null && originLng != null) {
      params['origin'] = '${originLat.toStringAsFixed(6)},${originLng.toStringAsFixed(6)}';
    }
    if (waypoints.isNotEmpty) {
      params['waypoints'] = waypoints
          .map((pt) => '${pt.$1.toStringAsFixed(6)},${pt.$2.toStringAsFixed(6)}')
          .join('|');
    }
    return Uri.https('www.google.com', '/maps/dir/', params);
  }

  Future<bool> openMultiStopInGoogleMaps({
    required List<(double lat, double lng)> stops,
    double? originLat,
    double? originLng,
  }) async {
    if (stops.isEmpty) return false;
    final uri = buildMultiStopUri(
      stops: stops,
      originLat: originLat,
      originLng: originLng,
    );
    if (await canLaunchUrl(uri)) {
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }

  /// Splits any list of mission stops into Google Maps multi-stop chunks
  /// (max 10 stops per link, chaining each chunk's origin from the previous
  /// chunk's final stop) and formats a clean Thai message ready to share via LINE.
  String buildMultiStopShareText({
    required List<({String label, double lat, double lng})> stops,
    double? originLat,
    double? originLng,
    String title = 'เส้นทางภารกิจ MyMap',
  }) {
    if (stops.isEmpty) return '';
    const chunkSize = 10;
    final totalChunks = (stops.length / chunkSize).ceil();
    final lines = <String>[
      '$title (${stops.length} จุด)',
    ];

    for (var chunk = 0; chunk < totalChunks; chunk++) {
      final start = chunk * chunkSize;
      final end = (start + chunkSize > stops.length) ? stops.length : start + chunkSize;
      final slice = stops.sublist(start, end);
      final double? cOriginLat = chunk == 0 ? originLat : stops[start - 1].lat;
      final double? cOriginLng = chunk == 0 ? originLng : stops[start - 1].lng;
      final uri = buildMultiStopUri(
        stops: slice.map((s) => (s.lat, s.lng)).toList(),
        originLat: cOriginLat,
        originLng: cOriginLng,
      );

      lines.add('');
      if (totalChunks > 1) {
        lines.add('📍 ชุดที่ ${chunk + 1}/$totalChunks (จุด ${start + 1}–$end):');
      }
      for (var i = 0; i < slice.length; i++) {
        lines.add('${start + i + 1}. ${slice[i].label}');
      }
      lines.add(uri.toString());
    }
    return lines.join('\n');
  }

  /// Shares a multi-stop Google Maps route (auto-chunked every 10 stops) via Share Sheet.
  Future<void> shareMultiStopRoute({
    required List<({String label, double lat, double lng})> stops,
    double? originLat,
    double? originLng,
    String title = 'เส้นทางภารกิจ MyMap',
  }) async {
    final text = buildMultiStopShareText(
      stops: stops,
      originLat: originLat,
      originLng: originLng,
      title: title,
    );
    if (text.isEmpty) return;
    await SharePlus.instance.share(ShareParams(text: text));
  }

  (double lat, double lng)? parseCoordsFromUrl(String rawUrl) {
    final decoded = Uri.decodeFull(rawUrl.trim());
    final dMatch = _d3d4Pattern.firstMatch(decoded);
    if (dMatch != null) {
      return (double.parse(dMatch.group(1)!), double.parse(dMatch.group(2)!));
    }
    final uri = Uri.tryParse(decoded);
    for (final key in const ['q', 'query', 'viewpoint', 'cbll', 'll']) {
      final param = uri?.queryParameters[key];
      if (param != null) {
        final qMatch = _latLngPattern.firstMatch(param);
        if (qMatch != null) {
          return (double.parse(qMatch.group(1)!), double.parse(qMatch.group(2)!));
        }
      }
    }
    final atMatch = RegExp(r'@(-?\d+\.\d+),(-?\d+\.\d+)').firstMatch(decoded);
    if (atMatch != null) {
      return (double.parse(atMatch.group(1)!), double.parse(atMatch.group(2)!));
    }
    final svParamMatch = RegExp(r'(?:viewpoint|cbll|ll)=(-?\d+\.\d+),(-?\d+\.\d+)').firstMatch(decoded);
    if (svParamMatch != null) {
      return (double.parse(svParamMatch.group(1)!), double.parse(svParamMatch.group(2)!));
    }
    return null;
  }

  /// Resolves coordinates from shared text or a Google Maps / Street View link,
  /// following HTTP redirects for shortened `maps.app.goo.gl` / `goo.gl/maps` URLs.
  Future<(double lat, double lng)?> resolveCoordsFromSharedText(
    String rawText, {
    Dio? dio,
  }) async {
    final direct = parseCoordsFromUrl(rawText);
    if (direct != null) return direct;

    final urlMatch = RegExp(r'https?://[^\s]+').firstMatch(rawText);
    if (urlMatch == null) return null;
    var currentUrl = urlMatch.group(0)!;
    final low = currentUrl.toLowerCase();
    if (!low.contains('goo.gl') && !low.contains('g.co') && !low.contains('google.com/maps')) {
      return null;
    }

    final client = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
            followRedirects: false,
            validateStatus: (code) => code != null && code < 500,
          ),
        );

    for (var hop = 0; hop < 5; hop++) {
      try {
        final resp = await client.get<dynamic>(
          currentUrl,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (code) => code != null && code < 500,
          ),
        );
        final loc = resp.headers.value('location');
        if (loc != null && loc.isNotEmpty) {
          final resolved = Uri.parse(currentUrl).resolve(loc).toString();
          final coords = parseCoordsFromUrl(resolved);
          if (coords != null) return coords;
          currentUrl = resolved;
          continue;
        }
        // Some Google redirect pages embed the target URL in HTML body
        if (resp.data is String) {
          final bodyCoords = parseCoordsFromUrl(resp.data as String);
          if (bodyCoords != null) return bodyCoords;
        }
        break;
      } catch (_) {
        break;
      }
    }
    return null;
  }

  Future<File> exportKmlAndShare(List<PinRecord> pins, {String fileName = 'house_pins'}) async {
    final placemarks = pins.map((p) {
      final name = _escapeXml('บ้านเลขที่ ${p.houseNo}${p.moo.isNotEmpty ? ' ม.${p.moo}' : ''}');
      final desc = _escapeXml(p.note);
      return '''
    <Placemark>
      <name>$name</name>
      <description>$desc</description>
      <Point><coordinates>${p.lng},${p.lat},0</coordinates></Point>
    </Placemark>''';
    }).join('\n');

    final kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
  <Document><name>$fileName</name>
$placemarks
  </Document>
</kml>''';

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName.kml');
    await file.writeAsString(kml, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], text: 'ส่งออกพิกัดบ้านเลขที่ (KML)'),
    );
    return file;
  }

  List<PinRecord> parseKml(String kmlContent) {
    final doc = XmlDocument.parse(kmlContent);
    final out = <PinRecord>[];
    for (final el in doc.findAllElements('Placemark')) {
      final coordText = el.findAllElements('coordinates').firstOrNull?.innerText.trim() ?? '';
      final parts = coordText.split(',');
      if (parts.length < 2) continue;
      final lng = double.tryParse(parts[0].trim());
      final lat = double.tryParse(parts[1].trim());
      if (lat == null || lng == null) continue;
      final name = el.findAllElements('name').firstOrNull?.innerText.trim() ?? '';
      final desc = el.findAllElements('description').firstOrNull?.innerText.trim() ?? '';
      out.add(PinRecord(
        houseNo: name.replaceFirst(RegExp(r'^บ้านเลขที่\s*'), ''),
        moo: '',
        note: desc,
        lat: lat,
        lng: lng,
      ));
    }
    return out;
  }

  String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

class PinRecord {
  PinRecord({
    required this.houseNo,
    required this.moo,
    required this.note,
    required this.lat,
    required this.lng,
  });
  final String houseNo;
  final String moo;
  final String note;
  final double lat;
  final double lng;
}
