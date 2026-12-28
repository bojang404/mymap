import 'dart:async';

import 'package:flutter/services.dart';

import 'google_maps_io_service.dart';

enum SharePayloadKind { coordinates, importFile, rawText, setupConfig }

class IncomingSharePayload {
  const IncomingSharePayload({
    required this.kind,
    this.lat,
    this.lng,
    this.rawText,
    this.filePath,
    this.setupUrl,
    this.setupKey,
    this.setupOfficer,
  });

  final SharePayloadKind kind;
  final double? lat;
  final double? lng;
  final String? rawText;
  final String? filePath;
  final String? setupUrl;
  final String? setupKey;
  final String? setupOfficer;
}

/// Bridges Android Share Sheet (`ACTION_SEND` / `ACTION_VIEW`) intents from
/// `MainActivity.kt` into Dart.
class ShareIntentService {
  ShareIntentService({GoogleMapsIoService? mapsIo})
      : _mapsIo = mapsIo ?? GoogleMapsIoService();

  static const _channel = MethodChannel('org.phnc.mymap/share_intent');

  final GoogleMapsIoService _mapsIo;
  final _controller = StreamController<IncomingSharePayload>.broadcast();
  bool _initialized = false;

  Stream<IncomingSharePayload> get stream => _controller.stream;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareReceived' && call.arguments is Map) {
        final parsed = await _parseRawPayload(Map<dynamic, dynamic>.from(call.arguments as Map));
        if (parsed != null) _controller.add(parsed);
      }
    });

    try {
      final initial = await _channel.invokeMethod<Map<dynamic, dynamic>>('getInitialShare');
      if (initial != null) {
        final parsed = await _parseRawPayload(initial);
        if (parsed != null) _controller.add(parsed);
      }
    } on MissingPluginException {
      // Running on a platform without the Android share channel (e.g. unit tests).
    }
  }

  static IncomingSharePayload? parseSetupUri(String rawUri) {
    final trimmed = rawUri.trim();
    if (!trimmed.toLowerCase().startsWith('mymap://setup')) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final url = (uri.queryParameters['url'] ?? '').trim();
    final key = (uri.queryParameters['key'] ?? '').trim();
    final officer = (uri.queryParameters['officer'] ?? '').trim();
    if (url.isEmpty && key.isEmpty && officer.isEmpty) return null;
    return IncomingSharePayload(
      kind: SharePayloadKind.setupConfig,
      rawText: trimmed,
      setupUrl: url.isNotEmpty ? url : null,
      setupKey: key.isNotEmpty ? key : null,
      setupOfficer: officer.isNotEmpty ? officer : null,
    );
  }

  Future<IncomingSharePayload?> _parseRawPayload(Map<dynamic, dynamic> raw) async {
    final type = raw['type']?.toString();
    if (type == 'setup') {
      final uriText = raw['uri']?.toString() ?? '';
      return parseSetupUri(uriText);
    }
    if (type == 'file') {
      final path = raw['path']?.toString();
      if (path != null && path.isNotEmpty) {
        return IncomingSharePayload(kind: SharePayloadKind.importFile, filePath: path);
      }
    } else if (type == 'text') {
      final text = raw['text']?.toString().trim() ?? '';
      if (text.isEmpty) return null;
      final setup = parseSetupUri(text);
      if (setup != null) return setup;
      final coords = await _mapsIo.resolveCoordsFromSharedText(text);
      if (coords != null) {
        return IncomingSharePayload(
          kind: SharePayloadKind.coordinates,
          lat: coords.$1,
          lng: coords.$2,
          rawText: text,
        );
      }
      return IncomingSharePayload(kind: SharePayloadKind.rawText, rawText: text);
    }
    return null;
  }

  void dispose() {
    _controller.close();
  }
}
