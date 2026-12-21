import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/config/app_preferences.dart';
import '../../core/routing/route_service.dart';

typedef NavSpeechCallback = Future<void> Function(String text);
typedef NavPositionCallback = void Function(double lat, double lng, double heading);

/// Lightweight in-app Turn-by-Turn navigation controller using OSRM steps,
/// real-time GPS stream, and Android offline Thai TTS (`flutter_tts`).
class InAppNavController extends ChangeNotifier {
  InAppNavController({
    required this.route,
    required this.destinationLabel,
    this.onPositionUpdated,
    NavSpeechCallback? speechOverride,
    bool enableTts = true,
  })  : _speechOverride = speechOverride,
        _tts = enableTts && speechOverride == null ? FlutterTts() : null {
    _steps = route.steps;
    _remainingDistanceKm = route.distanceKm;
    _remainingMinutes = route.durationMinutes;
    if (_steps.length > 1) {
      _currentStepIndex = 1; // index 0 is depart; target the first upcoming maneuver
    }
  }

  final RouteEstimate route;
  final String destinationLabel;
  final NavPositionCallback? onPositionUpdated;
  final NavSpeechCallback? _speechOverride;
  final FlutterTts? _tts;

  late final List<RouteStep> _steps;
  final Set<String> _spokenKeys = {};
  StreamSubscription<Position>? _gpsSub;

  int _currentStepIndex = 0;
  double _distanceToNextManeuverMeters = 0;
  double _remainingDistanceKm = 0;
  int _remainingMinutes = 1;
  bool _voiceEnabled = true;
  bool _arrived = false;
  bool _started = false;

  int get currentStepIndex => _currentStepIndex;
  RouteStep? get currentStep =>
      (_steps.isNotEmpty && _currentStepIndex < _steps.length) ? _steps[_currentStepIndex] : null;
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
      updatePosition(pos.latitude, pos.longitude, heading: pos.heading);
    });
  }

  void toggleVoice() {
    _voiceEnabled = !_voiceEnabled;
    if (!_voiceEnabled) {
      _tts?.stop();
    }
    notifyListeners();
  }

  /// Pure state update driven by GPS stream (directly unit-testable).
  void updatePosition(double lat, double lng, {double heading = 0}) {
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

    onPositionUpdated?.call(lat, lng, heading);
    notifyListeners();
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
    _gpsSub?.cancel();
    _tts?.stop();
    super.dispose();
  }
}
