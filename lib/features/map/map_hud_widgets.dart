import 'dart:math' as math;

import 'package:flutter/material.dart';

/// High-contrast outdoor-readable North compass button.
/// Rotates with the map camera bearing and resets to North (0°) on tap.
class MapNorthCompassButton extends StatelessWidget {
  const MapNorthCompassButton({
    super.key,
    required this.bearingDegrees,
    required this.onResetNorth,
  });

  final double bearingDegrees;
  final VoidCallback onResetNorth;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rotated = bearingDegrees.abs() > 1.0 && (360.0 - bearingDegrees.abs()) > 1.0;

    return Tooltip(
      message: rotated ? 'แตะเพื่อหันแผนที่กลับทิศเหนือ (N)' : 'ทิศเหนือ (N)',
      child: Material(
        elevation: 4,
        shape: const CircleBorder(),
        color: isDark
            ? const Color(0xFF1E293B).withValues(alpha: 0.94)
            : Colors.white.withValues(alpha: 0.96),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onResetNorth,
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: rotated
                    ? const Color(0xFFD32F2F)
                    : (isDark ? Colors.white24 : Colors.black26),
                width: rotated ? 1.8 : 1.1,
              ),
            ),
            child: Transform.rotate(
              angle: -bearingDegrees * math.pi / 180.0,
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'N',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.0,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFD32F2F),
                    ),
                  ),
                  Icon(
                    Icons.navigation_rounded,
                    size: 18,
                    color: Color(0xFFD32F2F),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// High-contrast dynamic metric scale bar (e.g. `50 ม.`, `200 ม.`, `1 กม.`)
/// computed directly from MapLibre camera zoom and latitude.
class MapScaleBar extends StatelessWidget {
  const MapScaleBar({
    super.key,
    required this.zoom,
    required this.latitude,
  });

  final double zoom;
  final double latitude;

  static const List<double> _niceMeters = [
    10,
    20,
    50,
    100,
    200,
    500,
    1000,
    2000,
    5000,
    10000,
    20000,
    50000,
    100000,
    200000,
  ];

  /// Computes a clean metric scale bar width (in logical px) and Thai label.
  static ({double widthPx, String label}) computeScale(double zoom, double latitude) {
    final safeZoom = zoom.clamp(4.0, 22.0);
    final cosLat = math.cos(latitude.clamp(-85.0, 85.0) * math.pi / 180.0).abs().clamp(0.1, 1.0);
    // MapLibre uses 512px world tile scale at zoom 0 -> 78271.51696 m/px at equator
    final metersPerPx = 78271.51696 * cosLat / math.pow(2.0, safeZoom);
    const maxWidthPx = 96.0;
    final maxMeters = metersPerPx * maxWidthPx;

    double chosen = _niceMeters.first;
    for (final step in _niceMeters) {
      if (step <= maxMeters) {
        chosen = step;
      } else {
        break;
      }
    }
    final widthPx = (chosen / metersPerPx).clamp(36.0, maxWidthPx);
    final label = chosen >= 1000
        ? '${(chosen / 1000).round()} กม.'
        : '${chosen.round()} ม.';
    return (widthPx: widthPx, label: label);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scale = computeScale(zoom, latitude);
    final barColor = isDark ? Colors.white : const Color(0xFF0F172A);

    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: (isDark ? const Color(0xFF0F172A) : Colors.white).withValues(alpha: 0.88),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isDark ? Colors.white24 : Colors.black26,
            width: 0.8,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              scale.label,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.1,
                fontWeight: FontWeight.w800,
                color: barColor,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: scale.widthPx,
              height: 5,
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: barColor, width: 1.8),
                  right: BorderSide(color: barColor, width: 1.8),
                  bottom: BorderSide(color: barColor, width: 1.8),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
