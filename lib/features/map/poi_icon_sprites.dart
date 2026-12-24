import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

/// Generates and caches crisp 100% offline color-coded category icon badges
/// (colored circle + white border + bundled Material icon) and registers them
/// as MapLibre sprite images so POI markers are instantly recognizable at a glance.
class PoiIconSprites {
  const PoiIconSprites._();

  static const Map<String, ({Color color, IconData icon})> specs = {
    'fuel': (color: Color(0xFFE64A19), icon: Icons.local_gas_station),
    'school': (color: Color(0xFF7B1FA2), icon: Icons.school),
    'hospital': (color: Color(0xFFC62828), icon: Icons.local_hospital),
    'temple': (color: Color(0xFFF9A825), icon: Icons.temple_buddhist),
    'government': (color: Color(0xFF1565C0), icon: Icons.account_balance),
    'justice': (color: Color(0xFF311B92), icon: Icons.gavel),
    'market': (color: Color(0xFF00838F), icon: Icons.storefront),
    'restaurant': (color: Color(0xFFD84315), icon: Icons.restaurant),
    'cafe': (color: Color(0xFF6D4C41), icon: Icons.local_cafe),
    'lodging': (color: Color(0xFF5E35B1), icon: Icons.hotel),
    'auto': (color: Color(0xFF455A64), icon: Icons.car_repair),
    'tourism': (color: Color(0xFF2E7D32), icon: Icons.park),
    'village': (color: Color(0xFF00897B), icon: Icons.home_work),
  };

  static Map<String, Uint8List>? _cachedPngs;

  static Future<Map<String, Uint8List>> _buildAllPngs() async {
    if (_cachedPngs != null) return _cachedPngs!;
    final map = <String, Uint8List>{};
    for (final entry in specs.entries) {
      map['poi_icon_${entry.key}'] = await _renderBadgePng(
        bgColor: entry.value.color,
        icon: entry.value.icon,
      );
    }
    _cachedPngs = map;
    return map;
  }

  static Future<Uint8List> _renderBadgePng({
    required Color bgColor,
    required IconData icon,
    double size = 48.0,
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, size, size));
    final center = Offset(size / 2, size / 2);
    final radius = size / 2 - 3.0;

    // Subtle drop shadow for sunlight/satellite readability
    final shadowPaint = Paint()
      ..color = const Color(0x55000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0);
    canvas.drawCircle(center.translate(0, 1.5), radius, shadowPaint);

    // Colored circle fill
    final fillPaint = Paint()..color = bgColor;
    canvas.drawCircle(center, radius, fillPaint);

    // Crisp white ring border
    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    canvas.drawCircle(center, radius, borderPaint);

    // Centered white Material icon glyph
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontSize: size * 0.52,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          color: Colors.white,
        ),
      ),
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.round(), size.round());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return byteData!.buffer.asUint8List();
  }

  /// Registers all category icon sprites on [controller]. Returns true on success.
  static Future<bool> registerOnController(MapLibreMapController controller) async {
    try {
      final pngs = await _buildAllPngs();
      for (final entry in pngs.entries) {
        await controller.addImage(entry.key, entry.value);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// MapLibre expression mapping `place_type` -> sprite image ID.
  static const List<Object> iconMatchExpression = [
    'match',
    ['get', 'place_type'],
    'fuel',
    'poi_icon_fuel',
    'school',
    'poi_icon_school',
    'hospital',
    'poi_icon_hospital',
    'temple',
    'poi_icon_temple',
    'government',
    'poi_icon_government',
    'justice',
    'poi_icon_justice',
    'market',
    'poi_icon_market',
    'restaurant',
    'poi_icon_restaurant',
    'cafe',
    'poi_icon_cafe',
    'lodging',
    'poi_icon_lodging',
    'auto',
    'poi_icon_auto',
    'tourism',
    'poi_icon_tourism',
    'moo_village',
    'poi_icon_village',
    'community',
    'poi_icon_village',
    'village',
    'poi_icon_village',
    'hamlet',
    'poi_icon_village',
    'town',
    'poi_icon_village',
    'suburb',
    'poi_icon_village',
    'neighbourhood',
    'poi_icon_village',
    'quarter',
    'poi_icon_village',
    'poi_icon_market',
  ];
}
