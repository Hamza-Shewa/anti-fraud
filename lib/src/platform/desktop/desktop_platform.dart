import '../../../anti_fraud_platform_interface.dart';
import '../../report.dart';
import '../../scan_options.dart';
import '../checks/clock_check.dart';
import '../checks/signal_check.dart';
import '../unsupported_platform.dart';
import 'desktop_checks.dart';
import 'desktop_environment.dart';
import 'io_desktop_environment.dart';

/// The macOS, Windows and Linux implementation. The checks are written in
/// Dart: `vpn`, `proxy`, `debugger`, `emulator` (a virtual machine) and
/// `clockTampering` against a trusted time. Every other signal is
/// unsupported, and signing, attestation and screen protection behave as in
/// [AntiFraudUnsupported].
class AntiFraudDesktop extends AntiFraudUnsupported {
  AntiFraudDesktop({DesktopEnvironment? system})
    : _runner = CheckRunner([
        ...desktopChecks(system ?? IoDesktopEnvironment()),
        ClockCheck(),
      ]);

  /// Registers this implementation. Called by Flutter's plugin registrant.
  static void registerWith() {
    AntiFraudPlatform.instance = AntiFraudDesktop();
  }

  final CheckRunner _runner;

  @override
  Future<AntiFraudReport> scan(ScanOptions options) => _runner.scan(options);
}
