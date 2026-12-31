import 'package:flutter_web_plugins/flutter_web_plugins.dart';

import '../../anti_fraud_platform_interface.dart';
import '../report.dart';
import '../scan_options.dart';
import 'checks/clock_check.dart';
import 'checks/signal_check.dart';
import 'unsupported_platform.dart';
import 'web/browser_checks.dart';
import 'web/js_browser_environment.dart';

/// The web implementation. It checks `automation` (WebDriver or headless
/// Chrome) and `clockTampering` against a trusted time; every other signal is
/// unsupported, and the rest behaves as in [AntiFraudUnsupported].
class AntiFraudWeb extends AntiFraudUnsupported {
  AntiFraudWeb({BrowserEnvironment? browser})
    : _runner = CheckRunner([
        BrowserAutomationCheck(browser ?? const JsBrowserEnvironment()),
        ClockCheck(),
      ]);

  /// Registers this implementation. Called by Flutter's web registrant.
  static void registerWith(Registrar registrar) {
    AntiFraudPlatform.instance = AntiFraudWeb();
  }

  final CheckRunner _runner;

  @override
  Future<AntiFraudReport> scan(ScanOptions options) => _runner.scan(options);
}
