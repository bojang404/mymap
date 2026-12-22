import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/config/app_preferences.dart';
import '../../core/routing/route_service.dart';

typedef NavSpeechCallback = Future<void> Function(String text);
typedef NavPositionCallback = void Function(double lat, double lng, double heading);
typedef NavOffRouteCallback = Future<void> Function(double lat, double lng);

/// Lightweight in-app Turn-by-Turn navigation controller using OSRM/Offline steps,
/// real-time GPS stream, automatic off-route rerouting, and Android offline Thai TTS.
class InAppNavController extends ChangeNotifier {
  InAppNavController({
    required RouteEstimate route,
    required this.destinationLabel,
    this.onPositionUpdated,
    this.onOffRoute,
    this.offRouteThresholdMeters = 55.0,
    NavSpeechCallback? speechOverride,
    bool enableTts = true,
  })  : _route = route,
        _speechOverride = speechOverride,
        _tts = enableTts && speechOverride == null ? FlutterTts() : null {
    _steps = route.steps;
    _remainingDistanceKm = route.distanceKm;
    _remainingMinutes = route.durationMinutes;
    if (_steps.length > 1) {
      _currentStepIndex = 1; // index 0 is depart; target the first upcoming maneuver
    }
  }

  RouteEstimate _route;
  RouteEstimate get route => _route;
  final String destinationLabel;
  final NavPositionCallback? onPositionUpdated;
  final NavOffRouteCallback? onOffRoute;
  final double offRouteThresholdMeters;
  final NavSpeechCallback? _speechOverride;
  final FlutterTts? _tts;

  late List<RouteStep> _steps;
  final Set<String> _spokenKeys = {};
  StreamSubscription<Position>? _gpsSub;

  static const MethodChannel _screenChannel = MethodChannel('org.phnc.mymap/screen');

  int _currentStepIndex = 0;
  double _distanceToNextManeuverMeters = 0;
  double _remainingDistanceKm = 0;
  int _remainingMinutes = 1;
  double _speedKmh = 0;
  bool _voiceEnabled = true;
  bool _arrived = false;
  bool _started = false;
  int _consecutiveOffRouteCount = 0;
  bool _rerouting = false;
  DateTime? _lastRerouteAt;

  bool get isRerouting => _rerouting;
  double get speedKmh => _speedKmh;
  double get progressFraction {
    if (_arrived) return 1.0;
    final total = _route.distanceKm;
    if (total <= 0.001) return 0.0;
    return (1.0 - (_remainingDistanceKm / total)).clamp(0.0, 1.0);
  }

  int get currentStepIndex => _currentStepIndex;
  RouteStep? get currentStep =>
      (_steps.isNotEmpty && _currentStepIndex < _steps.length) ? _steps[_currentStepIndex] : null;
  RouteStep? get nextStep =>
      (_steps.isNotEmpty && _currentStepIndex + 1 < _steps.length)
          ? _steps[_currentStepIndex + 1]
          : null;

  String get formattedArrivalTime {
    final eta = DateTime.now().add(Duration(minutes: _remainingMinutes));
    final hh = eta.hour.toString().padLeft(2, '0');
    final mm = eta.minute.toString().padLeft(2, '0');
    return 'ถึง $hh:$mm น.';
  }
  double get distanceToNextManeuverMeters => _distanceToNextManeuverMeters;
  double get remainingDistanceKm => _remainingDistanceKm;
  int get remainingMinutes => _remainingMinutes;
  bool get voiceEnabled => _voiceEnabled;
  bool get arrived => _arrived;

  String get formattedDistanceToNext {
    if (_distanceToNextManeuverMeters < 1000) {
      final rounded = (_distanceToNextManeuverMeters / 10).round() * 10;
      return '${max(10, rounded)} ม.';
    }
    return '${(_distanceToNextManeuverMeters / 1000).toStringAsFixed(1)} กม.';
  }

  String get formattedRemainingDistance => _remainingDistanceKm < 1.0
      ? '${(_remainingDistanceKm * 1000).round()} ม.'
      : '${_remainingDistanceKm.toStringAsFixed(1)} กม.';

  String get formattedRemainingDuration {
    if (_remainingMinutes < 60) return '$_remainingMinutes นาที';
    final h = _remainingMinutes ~/ 60;
    final m = _remainingMinutes % 60;
    return m == 0 ? '$h ชม.' : '$h ชม. $m นาที';
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    unawaited(_setKeepScreenOn(true));

    if (_tts != null) {
      try {
        await _tts.setLanguage('th-TH');
        await _tts.setSpeechRate(AppPreferences.ttsSpeechRate);
      } catch (_) {}
    }

    await _speakOnce(
      'start',
      'เริ่มนำทางไปยัง $destinationLabel ระยะทาง ${route.formattedDistance} ใช้เวลาประมาณ ${route.formattedDuration}',
    );

    _gpsSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen((pos) {
      final kmh = pos.speed > 0.5 ? (pos.speed * 3.6).clamp(0.0, 220.0) : 0.0;
      updatePosition(pos.latitude, pos.longitude, heading: pos.heading, speedKmh: kmh);
    });
  }

  Future<void> _setKeepScreenOn(bool enabled) async {
    try {
      await _screenChannel.invokeMethod<bool>('setKeepScreenOn', {'enabled': enabled});
    } catch (_) {
      // Ignore on unit-test / non-Android platforms.
    }
  }

  void toggleVoice() {
    _voiceEnabled = !_voiceEnabled;
    if (!_voiceEnabled) {
      _tts?.stop();
    }
    notifyListeners();
  }

  /// Hot-swaps the active route after Auto-Reroute without interrupting the GPS stream.
  void updateRoute(RouteEstimate newRoute) {
    _route = newRoute;
    _steps = newRoute.steps;
    _spokenKeys.clear();
    _currentStepIndex = _steps.length > 1 ? 1 : 0;
    _remainingDistanceKm = newRoute.distanceKm;
    _remainingMinutes = newRoute.durationMinutes;
    _consecutiveOffRouteCount = 0;
    _rerouting = false;
    notifyListeners();
  }

  /// Minimum distance in meters from `(lat, lng)` to the polyline segments.
  static double distanceToPolylineMeters(
    double lat,
    double lng,
    List<(double lat, double lng)> polyline,
  ) {
    if (polyline.isEmpty) return 0;
    if (polyline.length == 1) {
      return RouteService.haversineKm(lat, lng, polyline.first.$1, polyline.first.$2) * 1000.0;
    }
    double best = double.infinity;
    final cosLat = cos(lat * pi / 180.0);
    for (var i = 0; i < polyline.length - 1; i++) {
      final a = polyline[i];
      final b = polyline[i + 1];
      final ax = a.$2 * cosLat;
      final ay = a.$1;
      final bx = b.$2 * cosLat;
      final by = b.$1;
      final px = lng * cosLat;
      final py = lat;
      final dx = bx - ax;
      final dy = by - ay;
      final lenSq = dx * dx + dy * dy;
      final t = lenSq <= 1e-12 ? 0.0 : (((px - ax) * dx + (py - ay) * dy) / lenSq).clamp(0.0, 1.0);
      final projLat = a.$1 + (b.$1 - a.$1) * t;
      final projLng = a.$2 + (b.$2 - a.$2) * t;
      final d = RouteService.haversineKm(lat, lng, projLat, projLng) * 1000.0;
      if (d < best) best = d;
    }
    return best;
  }

  /// Pure state update driven by GPS stream (directly unit-testable).
  void updatePosition(double lat, double lng, {double heading = 0, double? speedKmh}) {
    if (speedKmh != null) _speedKmh = speedKmh;
    if (_arrived || _steps.isEmpty) return;

    final dest = _steps.last;
    final distToDestMeters = RouteService.haversineKm(lat, lng, dest.lat, dest.lng) * 1000.0;

    if (distToDestMeters <= 30.0) {
      _arrived = true;
      _currentStepIndex = _steps.length - 1;
      _distanceToNextManeuverMeters = 0;
      _remainingDistanceKm = 0;
      _remainingMinutes = 0;
      unawaited(_speakOnce('arrived', 'ถึงปลายทาง $destinationLabel แล้ว'));
      onPositionUpdated?.call(lat, lng, heading);
      notifyListeners();
      return;
    }

    // Advance step when within 35 meters of the current target maneuver point.
    while (_currentStepIndex < _steps.length - 1) {
      final step = _steps[_currentStepIndex];
      final d = RouteService.haversineKm(lat, lng, step.lat, step.lng) * 1000.0;
      if (d <= 35.0) {
        _currentStepIndex++;
      } else {
        break;
      }
    }

    final activeStep = _steps[_currentStepIndex];
    _distanceToNextManeuverMeters =
        RouteService.haversineKm(lat, lng, activeStep.lat, activeStep.lng) * 1000.0;

    // Estimate remaining distance & ETA from current position through remaining steps.
    double remMeters = _distanceToNextManeuverMeters;
    for (var i = _currentStepIndex; i < _steps.length - 1; i++) {
      remMeters += _steps[i].distanceMeters;
    }
    // Clamp so straight-line doesn't exceed realistic road distance.
    if (remMeters < distToDestMeters) remMeters = distToDestMeters * 1.2;
    _remainingDistanceKm = remMeters / 1000.0;
    final avgSpeedKmh = _remainingDistanceKm < 3.0 ? 32.0 : 45.0;
    _remainingMinutes = max(1, ((_remainingDistanceKm / avgSpeedKmh) * 60.0).round());

    // Trigger Thai voice prompts at ~250m approach and ~45m turn execution.
    if (_distanceToNextManeuverMeters <= 250 && _distanceToNextManeuverMeters > 60) {
      unawaited(
        _speakOnce(
          'approach_$_currentStepIndex',
          'อีก $formattedDistanceToNext ${activeStep.instructionTh}',
        ),
      );
    } else if (_distanceToNextManeuverMeters <= 60) {
      unawaited(
        _speakOnce(
          'now_$_currentStepIndex',
          activeStep.instructionTh,
        ),
      );
    }

    // Detect off-route deviation (> threshold for 2 consecutive GPS updates, 15s cooldown).
    if (onOffRoute != null && !_rerouting && _route.polyline.length >= 2) {
      final distFromRoute = distanceToPolylineMeters(lat, lng, _route.polyline);
      if (distFromRoute > offRouteThresholdMeters) {
        _consecutiveOffRouteCount++;
        final now = DateTime.now();
        final cooldownOk =
            _lastRerouteAt == null || now.difference(_lastRerouteAt!).inSeconds >= 15;
        if (_consecutiveOffRouteCount >= 2 && cooldownOk) {
          _rerouting = true;
          _lastRerouteAt = now;
          _consecutiveOffRouteCount = 0;
          notifyListeners();
          unawaited(_triggerReroute(lat, lng));
        }
      } else {
        _consecutiveOffRouteCount = 0;
      }
    }

    onPositionUpdated?.call(lat, lng, heading);
    notifyListeners();
  }

  Future<void> _triggerReroute(double lat, double lng) async {
    await _speakOnce('reroute_${_lastRerouteAt?.millisecondsSinceEpoch}', 'กำลังคำนวณเส้นทางใหม่');
    try {
      await onOffRoute?.call(lat, lng);
    } finally {
      _rerouting = false;
      notifyListeners();
    }
  }

  Future<void> _speakOnce(String key, String text) async {
    if (!_voiceEnabled || _spokenKeys.contains(key)) return;
    _spokenKeys.add(key);
    try {
      if (_speechOverride != null) {
        await _speechOverride(text);
      } else {
        await _tts?.speak(text);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(_setKeepScreenOn(false));
    _gpsSub?.cancel();
    _tts?.stop();
    super.dispose();
  }
}
