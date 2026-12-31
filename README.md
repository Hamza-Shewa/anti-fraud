# anti_fraud

Detects VPNs, proxies, mock locations, virtual cameras, emulators, rooted or jailbroken devices, hooking tools and other tampered environments in Flutter apps, and covers your app when something else could read it. Every finding comes with its evidence, and a signed report lets your server make the final decision.

<p>
  <img src="doc/images/blocked.png" width="250" alt="The built-in blocking screen: a network proxy is configured, with a Try again button">
  <img src="doc/images/overlay-prompt.png" width="250" alt="The overlay prompt with the app's icon while another app's red window covers the app, with an Open settings button">
  <img src="doc/images/recents-cover.png" width="250" alt="The recent apps list showing the app's icon on a dark cover instead of its content">
</p>

## Setup

```sh
flutter pub add anti_fraud
```

```dart
MaterialApp(
  builder: (context, child) => AntiFraudGuard(
    detectOverlays: true,
    coverInRecents: true,
    child: child!,
  ),
  home: const HomePage(),
)
```

That's it. The app is shown once the first scan is clean, and covered again when a VPN, proxy, mock location, virtual camera or changed signature turns up. Android needs API 24, iOS needs 15. [What each platform supports](doc/details.md#platform-support).

## Features

Each one is a flag of `AntiFraudGuard`. None of them asks the user for a permission.

| Feature | Flag | What it does | &nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; |
|---|---|---|---|
| **Block unsafe devices** | `blockOn` | Covers the app while one of the signals you pick is detected, and scans again when the network changes or the app returns. Your own screen: `blockedBuilder`. | <img src="doc/images/features/blocked.png" width="180" alt="The built-in blocking screen"> |
| **Overlay prompt** | `detectOverlays` | Android: tells the user that another app's window covers yours, with a button to the settings that turn it off. Your own dialog: `overlayBuilder`. | <img src="doc/images/features/overlay-prompt.png" width="180" alt="The overlay prompt"> |
| **Recent apps cover** | `coverInRecents` | Shows your app's icon (a lock on iOS) instead of its content in the task manager. Your own view: `privacyCoverBuilder`. | <img src="doc/images/features/recents-cover.png" width="180" alt="The covered app in the recent apps list"> |
| **Panel cover** | `coverUnderSystemPanel` | Also covers the app while the notification or settings panel is open. The same builder is told which case it is. | <img src="doc/images/features/panel-cover.png" width="180" alt="A custom cover under the notification panel"> |
| **Screen protection** | `protectScreen` | Android: blocks screenshots and recording, drops touches that pass through an overlay and hides overlays on Android 12+. iOS: blurs the app while it is recorded, mirrored or in the app switcher. | <img src="doc/images/features/protected.png" width="180" alt="An empty card in the recent apps list, because the window is secure"> |
| **Scan report** | `onReport` | Every finished scan with its evidence. Or call `scan()` yourself, without the widget. | <img src="doc/images/features/scan-report.png" width="180" alt="A scan report listing the detected signals with their evidence"> |

All but `blockOn` and `onReport` are off until you turn them on. [Every option](doc/details.md#options).

## Without the guard

| You want | Use |
|---|---|
| One answer, right before a payment | `AntiFraud.instance.scan()` or `check(signal)` |
| The guard's logic without its widget | `AntiFraudMonitor` |
| Only the overlay prompt, or only the cover, around any widget | `OverlayGuard`, `PrivacyCover` |
| Screen protection for one page | `protectScreen()` and `unprotectScreen()` |
| Proof for your server | `verify(nonce: …)`: signed on the device, with key attestation, Play Integrity or App Attest |

```dart
final report = await AntiFraud.instance.scan();
if (report.hasAny({AntiFraudSignal.vpn, AntiFraudSignal.mockLocation})) {
  print(report.toJson()); // block, warn, or send it to your server
}
```

## Moving from flutter_anti_virtuals

`anti_fraud` is the new name of `flutter_anti_virtuals`, starting with 0.6.0.

1. In `pubspec.yaml`, replace `flutter_anti_virtuals` with `anti_fraud: ^0.6.0`.
2. Change the import to `package:anti_fraud/anti_fraud.dart`. The other two libraries are now `anti_fraud_platform_interface.dart` and `anti_fraud_method_channel.dart`.
3. Rename the classes. The old names still work, marked as deprecated, until 1.0.0.

| Old name | New name |
|---|---|
| `FlutterAntiVirtuals` | `AntiFraud` |
| `AntiVirtualGuard` | `AntiFraudGuard` |
| `AntiVirtualBlockedBuilder` | `AntiFraudBlockedBuilder` |
| `AntiVirtualMessages` | `AntiFraudMessages` |
| `AntiVirtualMonitor` | `AntiFraudMonitor` |
| `AntiVirtualReport` | `AntiFraudReport` |
| `AntiVirtualSignal` | `AntiFraudSignal` |
| `FlutterAntiVirtualsPlatform` | `AntiFraudPlatform` |
| `MethodChannelFlutterAntiVirtuals` | `MethodChannelAntiFraud` |

Every other Dart name stays the same, signals such as `vpn` and `clonedApp` included. The platform channels and the `library` label of reported errors are now `anti_fraud`, which matters if your tests mock the channel or your crash reports filter on the label. Reports signed by either package verify on the same server code.

What the package keeps on the device is stored under new names, so an app that switches starts fresh once, at its first scan:

- **`appDataMigrated`** binds the app's data to the device again, so that scan is clean. Data that was copied from another device before it is not noticed, also when the old package reported it and you had not called `rebindDevice()` yet.
- **App Attest (iOS)** enrolls a new key, so the first `verify()` that asks for it sends an attestation instead of an assertion. Your server has to accept a new key from a known user.

## Good to know

- **Checks on the device can be defeated.** For anything that matters use `verify()` and decide on your server.
- **Emulators and rooted phones do not block by default.** Add `AntiFraudSignal.emulator` and `rooted` to `blockOn` if your app must refuse them.
- **An overlay is noticed at the next touch**, not when it appears, and Android does not tell your app which app it belongs to.
- **Android 7.0 and 7.1** show an empty card in the recent apps list instead of your cover, and block screenshots while `coverInRecents` is on.
- **The covers are tested on Android 7.0 to 17**, on emulators. On iOS they have not been tried on a device yet.
- **iPhone Mirroring is not detected.** Apple offers no supported way.

All 23 signals and how they are detected, every option and the known limits: [doc/details.md](doc/details.md). For your server: [doc/server-verification.md](doc/server-verification.md). To make an attack harder: [doc/hardening.md](doc/hardening.md).

## Try it

`example/` has a runnable file for each way of using the plugin: `scan_example.dart`, `guard_example.dart`, `monitor_example.dart`, and `main.dart`, which shows everything at once.

```sh
cd example && flutter run -t lib/guard_example.dart
```

## License

MIT, see [LICENSE](LICENSE).
