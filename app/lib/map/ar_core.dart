import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Google ARCore on Android (Google Play Services for AR). Runs entirely on the phone.
class ArCore {
  static const _method = MethodChannel('solvio/ar');
  static const _events = EventChannel('solvio/ar/frames');
  static Stream<ArEvent>? _stream;

  static bool get platformHasIt => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// "supported", "needs_install" or "unsupported".
  static Future<String> availability() async {
    if (!platformHasIt) return 'unsupported';
    try {
      return await _method.invokeMethod<String>('availability') ?? 'unsupported';
    } catch (_) {
      return 'unsupported';
    }
  }

  /// "installed", "requested" (Play Store opened), "declined", "unsupported" or "error".
  static Future<String> install() async {
    try {
      return await _method.invokeMethod<String>('install') ?? 'error';
    } catch (_) {
      return 'error';
    }
  }

  static Future<bool> cameraPermission() async {
    try {
      return await _method.invokeMethod<bool>('camera') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Stream<ArEvent> get events => _stream ??= _events.receiveBroadcastStream().map((e) => ArEvent.from((e as Map).cast<String, dynamic>())).asBroadcastStream();
}

sealed class ArEvent {
  const ArEvent();
  factory ArEvent.from(Map<String, dynamic> j) => switch (j['type']) {
        'frame' => ArFrame.from(j),
        'qr' => ArQr.from(j),
        _ => ArError(j['message'] as String? ?? 'Camera navigation stopped.'),
      };
}

class ArFrame extends ArEvent {
  final bool tracking;
  final String reason; // none, bad_state, insufficient_light, excessive_motion, insufficient_features, camera_unavailable
  final List<double> view, proj, pos;
  final Offset forward; // horizontal (x, z)
  final double? floorY;
  final double width, height; // physical pixels of the camera view

  const ArFrame(this.tracking, this.reason, this.view, this.proj, this.pos, this.forward, this.floorY, this.width, this.height);

  factory ArFrame.from(Map<String, dynamic> j) {
    List<double> l(String k) => (j[k] as List).map((e) => (e as num).toDouble()).toList();
    final f = l('forward');
    return ArFrame(j['tracking'] == 'tracking', j['reason'] as String? ?? 'none', l('view'), l('proj'), l('pos'), Offset(f[0], f[1]),
        (j['floorY'] as num?)?.toDouble(), (j['width'] as num).toDouble(), (j['height'] as num).toDouble());
  }

  String? get problem => tracking
      ? null
      : switch (reason) {
          'insufficient_light' => 'Too dark for the camera. Turn on a light or move somewhere brighter.',
          'excessive_motion' => 'Moving too fast. Hold the phone steadier.',
          'insufficient_features' => 'Point the camera at the floor or walls with some detail (not a blank wall).',
          'camera_unavailable' => 'Another app is using the camera.',
          _ => 'Getting started: move the phone slowly from side to side.',
        };
}

class ArQr extends ArEvent {
  final String raw;
  final List<double> position; // sign centre in AR (x, y, z)
  final Offset normal; // horizontal (x, z) direction its face points
  final String quality; // edge (best), surface, camera (estimate)
  const ArQr(this.raw, this.position, this.normal, this.quality);

  factory ArQr.from(Map<String, dynamic> j) {
    final p = (j['position'] as List).map((e) => (e as num).toDouble()).toList();
    final n = (j['normal'] as List).map((e) => (e as num).toDouble()).toList();
    return ArQr(j['raw'] as String, p, Offset(n[0], n[1]), j['quality'] as String? ?? 'camera');
  }
}

class ArError extends ArEvent {
  final String message;
  const ArError(this.message);
}

/// The ARCore camera feed (hybrid composition, so Flutter can draw on top of it).
class ArCoreCameraView extends StatelessWidget {
  const ArCoreCameraView({super.key});

  @override
  Widget build(BuildContext context) {
    const type = 'solvio/ar-view';
    return PlatformViewLink(
      viewType: type,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      ),
      onCreatePlatformView: (params) => PlatformViewsService.initExpensiveAndroidView(
        id: params.id,
        viewType: type,
        layoutDirection: TextDirection.ltr,
        creationParamsCodec: const StandardMessageCodec(),
        onFocus: () => params.onFocusChanged(true),
      )
        ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
        ..create(),
    );
  }
}
