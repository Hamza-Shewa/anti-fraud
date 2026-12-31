import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState;

import 'flutter_anti_virtuals_platform_interface.dart';
import 'src/attestation.dart';
import 'src/guard/privacy_cover.dart'
    show PrivacyCoverPicture, PrivacyCoverReason;
import 'src/report.dart';
import 'src/scan_options.dart';
import 'src/screen_protection.dart';
import 'src/signed_report.dart';

class MethodChannelFlutterAntiVirtuals extends FlutterAntiVirtualsPlatform {
  @visibleForTesting
  final methodChannel = const MethodChannel('flutter_anti_virtuals');

  /// Name of the event channel the native side streams network changes on.
  @visibleForTesting
  static const changesChannelName = 'flutter_anti_virtuals/changes';

  /// Name of the event channel the native side reports screenshots on.
  @visibleForTesting
  static const screenshotsChannelName = 'flutter_anti_virtuals/screenshots';

  /// Name of the event channel the native side reports overlays on.
  @visibleForTesting
  static const overlaysChannelName = 'flutter_anti_virtuals/overlays';

  /// Name of the event channel the native side reports on when the app leaves
  /// the screen.
  @visibleForTesting
  static const leavingChannelName = 'flutter_anti_virtuals/leaving';

  @override
  Future<AntiVirtualReport> scan(ScanOptions options) async {
    final raw = await methodChannel.invokeMapMethod<Object?, Object?>(
      'scan',
      options.toMap(),
    );
    if (raw == null) {
      // An empty report would read as a clean device.
      throw PlatformException(
        code: 'no_result',
        message: 'The native scan returned no result',
      );
    }
    return AntiVirtualReport.fromMap(raw, requested: options.enabledSignals);
  }

  @override
  Future<bool> setScreenProtection(ScreenProtectionOptions? options) async {
    final applied = await methodChannel.invokeMethod<bool>(
      'setScreenProtection',
      (options ??
              const ScreenProtectionOptions(
                secureWindow: false,
                filterObscuredTouches: false,
                hideOverlayWindows: false,
              ))
          .toMap(),
    );
    return applied ?? false;
  }

  @override
  Future<DeviceSignature> signPayload(String nonce, String payload) async {
    final raw = await methodChannel.invokeMapMethod<Object?, Object?>(
      'signPayload',
      <String, Object?>{'nonce': nonce, 'payload': payload},
    );
    return DeviceSignature.fromMap(raw ?? const <Object?, Object?>{});
  }

  @override
  Future<PlatformAttestation> requestAttestation(
    String payload,
    AttestationOptions options,
  ) async {
    final raw = await methodChannel.invokeMapMethod<Object?, Object?>(
      'attest',
      <String, Object?>{'payload': payload, ...options.toMap()},
    );
    return PlatformAttestation.fromMap(raw ?? const <Object?, Object?>{});
  }

  @override
  Future<bool> preparePlayIntegrity(int cloudProjectNumber) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final prepared = await methodChannel.invokeMethod<bool>(
      'prepareIntegrity',
      <String, Object?>{'cloudProjectNumber': cloudProjectNumber},
    );
    return prepared ?? false;
  }

  @override
  Future<bool> rebindDevice() async {
    final rebound = await methodChannel.invokeMethod<bool>('rebindDevice');
    return rebound ?? false;
  }

  @override
  Future<PlayIntegrityDialogResult> showPlayIntegrityDialog(
    PlayIntegrityDialog dialog,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return PlayIntegrityDialogResult.unavailable;
    }
    final outcome = await methodChannel.invokeMethod<String>(
      'showIntegrityDialog',
      <String, Object?>{'typeCode': dialog.typeCode},
    );
    return PlayIntegrityDialogResult.fromName(outcome);
  }

  @override
  Future<bool> openOverlaySettings() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final opened = await methodChannel.invokeMethod<bool>(
      'openOverlaySettings',
    );
    return opened ?? false;
  }

  @override
  Future<void> setRecentsCover(
    int id, {
    PrivacyCoverPicture? picture,
    Rect? place,
  }) => _recentsCover('setRecentsCover', <String, Object?>{
    'id': id,
    if (picture != null) ...{
      'pixels': picture.pixels,
      'width': picture.width,
      'height': picture.height,
    },
    // Rounded outwards, so that no line of the app is left at an edge.
    if (place != null) ...{
      'left': place.left.floor(),
      'top': place.top.floor(),
      'viewWidth': place.right.ceil() - place.left.floor(),
      'viewHeight': place.bottom.ceil() - place.top.floor(),
    },
  });

  @override
  Future<void> removeRecentsCover(int id) =>
      _recentsCover('removeRecentsCover', id);

  Future<void> _recentsCover(String method, Object arguments) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await methodChannel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // No native side, for example in a host app's widget test. The stream of
      // requests is silent there too.
    }
  }

  @override
  Future<void> holdBackButton(bool hold) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    await methodChannel.invokeMethod<void>('holdBackButton', hold);
  }

  @override
  Future<Uint8List?> appIcon() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    return methodChannel.invokeMethod<Uint8List>('appIcon');
  }

  // One shared stream per event channel: an event channel has a single
  // message handler, so a stream per reader would let the newest listener
  // steal the events and the first one to cancel stop them for everybody.
  // Native starts watching with the first listener and stops with the last.
  @override
  late final Stream<void> environmentChanges = _openEvents(
    changesChannelName,
    (_) {},
  );

  @override
  late final Stream<void> screenshots = _openEvents(
    screenshotsChannelName,
    (_) {},
  );

  // Only Android marks touches that arrive under another app's window.
  @override
  Stream<bool> get overlayChanges =>
      defaultTargetPlatform == TargetPlatform.android
      ? _overlayChanges
      : const Stream<bool>.empty();

  late final Stream<bool> _overlayChanges = _openEvents(
    overlaysChannelName,
    (event) => event == true,
  );

  @override
  Stream<PrivacyCoverReason?> get coverRequests =>
      switch (defaultTargetPlatform) {
        TargetPlatform.android => _leaving,
        TargetPlatform.iOS => _inactive,
        _ => const Stream<PrivacyCoverReason?>.empty(),
      };

  late final Stream<PrivacyCoverReason?> _leaving = _openEvents(
    leavingChannelName,
    (event) => switch (event) {
      'recents' => PrivacyCoverReason.recents,
      'panel' => PrivacyCoverReason.systemPanel,
      _ => null,
    },
  );

  // iOS makes the app inactive for the app switcher and for every system panel,
  // without telling which one it is.
  late final Stream<PrivacyCoverReason?> _inactive = () {
    AppLifecycleListener? lifecycle;
    late final StreamController<PrivacyCoverReason?> controller;
    return (controller = StreamController<PrivacyCoverReason?>.broadcast(
      onListen: () => lifecycle = AppLifecycleListener(
        onStateChange: (state) => controller.add(
          state == AppLifecycleState.resumed
              ? null
              : PrivacyCoverReason.recents,
        ),
      ),
      onCancel: () => lifecycle?.dispose(),
    )).stream;
  }();

  // This is `EventChannel.receiveBroadcastStream` written out, because that
  // reports a failed activation (no native side, for example in a background
  // isolate or a host app's widget test) through `FlutterError.reportError`
  // instead of the stream. Here a missing native side is a stream that never
  // emits, and any other failure is an error event.
  Stream<T> _openEvents<T>(
    String channelName,
    T Function(Object? event) decode,
  ) {
    const codec = StandardMethodCodec();
    final control = MethodChannel(channelName);
    final messenger = ServicesBinding.instance.defaultBinaryMessenger;
    late final StreamController<T> controller;
    controller = StreamController<T>.broadcast(
      onListen: () async {
        messenger.setMessageHandler(channelName, (reply) async {
          if (reply == null) {
            await controller.close();
            return null;
          }
          try {
            controller.add(decode(codec.decodeEnvelope(reply)));
          } on PlatformException catch (error, stackTrace) {
            controller.addError(error, stackTrace);
          }
          return null;
        });
        try {
          await control.invokeMethod<void>('listen');
        } on MissingPluginException {
          // Nothing to watch here.
        } on PlatformException catch (error, stackTrace) {
          controller.addError(error, stackTrace);
        }
      },
      onCancel: () async {
        messenger.setMessageHandler(channelName, null);
        try {
          await control.invokeMethod<void>('cancel');
        } on MissingPluginException {
          // Never started.
        } on PlatformException {
          // Nothing left to stop.
        }
      },
    );
    return controller.stream;
  }
}
