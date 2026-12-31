import 'dart:ui' show Locale, PlatformDispatcher, TextDirection;

import '../signal.dart';

/// User-facing text for the default blocking screen and the default overlay
/// prompt. Pass your own instance to [AntiFraudGuard.messages] or
/// [OverlayGuard.messages] to replace or translate any string.
class AntiFraudMessages {
  const AntiFraudMessages({
    required this.title,
    required this.subtitle,
    required this.scanFailed,
    required this.closingIn,
    required this.signals,
    this.retry = 'Try again',
    this.overlayTitle = 'Another app is covering this one',
    this.overlayMessage =
        'To continue, close that app or stop it from displaying over other apps. '
        'Swipe down from the top of the screen: the notifications usually show its name.',
    this.overlaySettings = 'Open settings',
    this.textDirection = TextDirection.ltr,
  });

  /// Languages shipped with the package.
  static List<String> get supportedLanguages =>
      List<String>.unmodifiable(_byLanguage.keys);

  final String title;
  final String subtitle;

  /// Shown instead of the list when the guard blocks because a scan failed
  /// (`AntiFraudGuard.failClosed`).
  final String scanFailed;

  /// Label of the button that scans again
  /// (`AntiFraudGuard.showRetry`).
  final String retry;

  /// Title of the overlay prompt (`AntiFraudGuard.detectOverlays`,
  /// `OverlayGuard`).
  final String overlayTitle;

  /// Tells the user what to do about the overlay.
  final String overlayMessage;

  /// Label of the button that opens the overlay settings.
  final String overlaySettings;

  /// Builds the "the app will close in N seconds" line. A function so each
  /// language can apply its own plural rules.
  final String Function(int seconds) closingIn;

  /// Layout direction of the language these messages are written in.
  final TextDirection textDirection;

  /// One message per signal. A missing signal falls back to its enum name.
  final Map<AntiFraudSignal, String> signals;

  String messageFor(AntiFraudSignal signal) => signals[signal] ?? signal.name;

  String closingMessage(int seconds) => closingIn(seconds);

  /// Messages for [locale], falling back to English.
  static AntiFraudMessages forLocale(Locale? locale) =>
      _byLanguage[locale?.languageCode] ?? english;

  /// Messages for the first of the device's languages the package ships,
  /// falling back to English.
  static AntiFraudMessages forDevice(PlatformDispatcher device) {
    for (final locale in device.locales) {
      final messages = _byLanguage[locale.languageCode];
      if (messages != null) return messages;
    }
    return english;
  }

  AntiFraudMessages copyWith({
    String? title,
    String? subtitle,
    String? scanFailed,
    String? retry,
    String? overlayTitle,
    String? overlayMessage,
    String? overlaySettings,
    String Function(int seconds)? closingIn,
    Map<AntiFraudSignal, String>? signals,
    TextDirection? textDirection,
  }) => AntiFraudMessages(
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    scanFailed: scanFailed ?? this.scanFailed,
    retry: retry ?? this.retry,
    overlayTitle: overlayTitle ?? this.overlayTitle,
    overlayMessage: overlayMessage ?? this.overlayMessage,
    overlaySettings: overlaySettings ?? this.overlaySettings,
    closingIn: closingIn ?? this.closingIn,
    textDirection: textDirection ?? this.textDirection,
    signals: <AntiFraudSignal, String>{...this.signals, ...?signals},
  );

  static const AntiFraudMessages english = AntiFraudMessages(
    title: 'This device can\'t be verified',
    subtitle: 'Please resolve the following and try again:',
    scanFailed: 'We couldn\'t verify this device. Please try again.',
    closingIn: _closingEnglish,
    signals: <AntiFraudSignal, String>{
      AntiFraudSignal.vpn: 'A VPN is active. Turn it off to continue.',
      AntiFraudSignal.proxy:
          'A network proxy is configured. Remove it to continue.',
      AntiFraudSignal.mockLocation:
          'Fake GPS or a mock-location app was detected. Turn it off to continue.',
      AntiFraudSignal.virtualCamera:
          'A virtual or external camera was detected. Disable it to continue.',
      AntiFraudSignal.emulator:
          'This app is running on an emulator or simulator. Use a real device to continue.',
      AntiFraudSignal.rooted:
          'This device is rooted or jailbroken. Use an unmodified device to continue.',
      AntiFraudSignal.hooked:
          'A hooking or instrumentation tool was detected in this app. Remove it to continue.',
      AntiFraudSignal.debugger:
          'A debugger is attached to this app. Detach it to continue.',
      AntiFraudSignal.screenCapture:
          'The screen is being recorded or mirrored. Stop it to continue.',
      AntiFraudSignal.developerOptions: 'Developer options are turned on.',
      AntiFraudSignal.adb: 'USB or wireless debugging is turned on.',
      AntiFraudSignal.clockTampering:
          'The device date, time or time zone looks incorrect. Enable automatic date & time.',
      AntiFraudSignal.untrustedInstaller:
          'This app was not installed from a trusted store. Install it from the official store.',
      AntiFraudSignal.signatureMismatch:
          'This app has been modified or re-signed. Install the official version.',
      AntiFraudSignal.accessibilityAbuse:
          'An accessibility service that can read your screen is active.',
      AntiFraudSignal.remoteControlApp:
          'A remote-control app is installed. Remove it to continue.',
      AntiFraudSignal.clonedApp:
          'The app is running in a cloned or parallel space.',
      AntiFraudSignal.userCertificates:
          'A user-installed security certificate was detected.',
      AntiFraudSignal.sideloaded:
          'This app was installed outside the App Store.',
      AntiFraudSignal.automation:
          'This app is being controlled by an automation tool.',
      AntiFraudSignal.activeCall:
          'A phone call is in progress. End the call to continue.',
      AntiFraudSignal.noScreenLock:
          'This device has no screen lock. Set a PIN, pattern or password to continue.',
      AntiFraudSignal.appDataMigrated:
          'This app\'s data came from another device or a backup. Sign in again to continue.',
    },
  );

  static const AntiFraudMessages arabic = AntiFraudMessages(
    title: 'لا يمكن التحقق من هذا الجهاز',
    subtitle: 'يرجى معالجة ما يلي ثم المحاولة مرة أخرى:',
    scanFailed: 'تعذّر التحقق من هذا الجهاز. يرجى المحاولة مرة أخرى.',
    retry: 'إعادة المحاولة',
    overlayTitle: 'هناك تطبيق آخر يغطي هذا التطبيق',
    overlayMessage:
        'للمتابعة، أغلق ذلك التطبيق أو أوقف السماح له بالظهور فوق التطبيقات الأخرى. '
        'اسحب من أعلى الشاشة إلى الأسفل، فغالبًا ما يظهر اسمه في الإشعارات.',
    overlaySettings: 'فتح الإعدادات',
    closingIn: _closingArabic,
    textDirection: TextDirection.rtl,
    signals: <AntiFraudSignal, String>{
      AntiFraudSignal.vpn: 'شبكة VPN نشطة. أوقفها للمتابعة.',
      AntiFraudSignal.proxy: 'تم إعداد وكيل (Proxy) للشبكة. أزله للمتابعة.',
      AntiFraudSignal.mockLocation:
          'تم اكتشاف موقع وهمي أو تطبيق لتزييف الموقع. أوقفه للمتابعة.',
      AntiFraudSignal.virtualCamera:
          'تم اكتشاف كاميرا افتراضية أو خارجية. عطّلها للمتابعة.',
      AntiFraudSignal.emulator:
          'التطبيق يعمل على محاكي. استخدم جهازًا حقيقيًا للمتابعة.',
      AntiFraudSignal.rooted:
          'تم اكتشاف روت أو جلبريك على هذا الجهاز. استخدم جهازًا غير معدَّل للمتابعة.',
      AntiFraudSignal.hooked:
          'تم اكتشاف أداة حقن أو تتبّع في هذا التطبيق. أزلها للمتابعة.',
      AntiFraudSignal.debugger:
          'يوجد مصحّح أخطاء متصل بهذا التطبيق. افصله للمتابعة.',
      AntiFraudSignal.screenCapture:
          'يتم تسجيل الشاشة أو عرضها على شاشة أخرى. أوقف ذلك للمتابعة.',
      AntiFraudSignal.developerOptions: 'خيارات المطوّر مفعّلة.',
      AntiFraudSignal.adb: 'تصحيح أخطاء USB أو اللاسلكي مفعّل.',
      AntiFraudSignal.clockTampering:
          'تاريخ الجهاز أو وقته أو منطقته الزمنية غير صحيحة. فعّل التاريخ والوقت التلقائيين.',
      AntiFraudSignal.untrustedInstaller:
          'لم يتم تثبيت هذا التطبيق من متجر موثوق. ثبّته من المتجر الرسمي.',
      AntiFraudSignal.signatureMismatch:
          'تم تعديل هذا التطبيق أو إعادة توقيعه. ثبّت النسخة الرسمية.',
      AntiFraudSignal.accessibilityAbuse:
          'خدمة وصول نشطة قادرة على قراءة شاشتك.',
      AntiFraudSignal.remoteControlApp:
          'تم تثبيت تطبيق تحكم عن بُعد. أزله للمتابعة.',
      AntiFraudSignal.clonedApp: 'التطبيق يعمل داخل مساحة مستنسخة أو موازية.',
      AntiFraudSignal.userCertificates:
          'تم اكتشاف شهادة أمان مثبّتة من المستخدم.',
      AntiFraudSignal.sideloaded: 'تم تثبيت هذا التطبيق من خارج App Store.',
      AntiFraudSignal.automation:
          'يتم التحكم في هذا التطبيق بواسطة أداة أتمتة.',
      AntiFraudSignal.activeCall:
          'هناك مكالمة هاتفية جارية. أنهِ المكالمة للمتابعة.',
      AntiFraudSignal.noScreenLock:
          'لا يوجد قفل شاشة على هذا الجهاز. اضبط رمز PIN أو نمطاً أو كلمة مرور للمتابعة.',
      AntiFraudSignal.appDataMigrated:
          'بيانات هذا التطبيق منقولة من جهاز آخر أو من نسخة احتياطية. سجّل الدخول مرة أخرى للمتابعة.',
    },
  );

  static const AntiFraudMessages french = AntiFraudMessages(
    title: 'Cet appareil ne peut pas être vérifié',
    subtitle: 'Veuillez corriger les points suivants puis réessayer :',
    scanFailed:
        'Nous n\'avons pas pu vérifier cet appareil. Veuillez réessayer.',
    retry: 'Réessayer',
    overlayTitle: 'Une autre application recouvre celle-ci',
    overlayMessage:
        "Pour continuer, fermez cette application ou empêchez-la de s'afficher par-dessus les autres. "
        "Balayez l'écran du haut vers le bas : les notifications indiquent en général son nom.",
    overlaySettings: 'Ouvrir les paramètres',
    closingIn: _closingFrench,
    signals: <AntiFraudSignal, String>{
      AntiFraudSignal.vpn: 'Un VPN est actif. Désactivez-le pour continuer.',
      AntiFraudSignal.proxy:
          'Un proxy réseau est configuré. Supprimez-le pour continuer.',
      AntiFraudSignal.mockLocation:
          'Une fausse position GPS ou une application de simulation a été détectée. Désactivez-la pour continuer.',
      AntiFraudSignal.virtualCamera:
          'Une caméra virtuelle ou externe a été détectée. Désactivez-la pour continuer.',
      AntiFraudSignal.emulator:
          "L'application s'exécute sur un émulateur ou un simulateur. Utilisez un appareil réel pour continuer.",
      AntiFraudSignal.rooted:
          "Cet appareil est rooté ou jailbreaké. Utilisez un appareil non modifié pour continuer.",
      AntiFraudSignal.hooked:
          "Un outil d'instrumentation ou de hooking a été détecté dans cette application. Supprimez-le pour continuer.",
      AntiFraudSignal.debugger:
          "Un débogueur est attaché à cette application. Détachez-le pour continuer.",
      AntiFraudSignal.screenCapture:
          "L'écran est enregistré ou diffusé. Arrêtez-le pour continuer.",
      AntiFraudSignal.developerOptions:
          'Les options pour les développeurs sont activées.',
      AntiFraudSignal.adb: 'Le débogage USB ou sans fil est activé.',
      AntiFraudSignal.clockTampering:
          'La date, l\'heure ou le fuseau horaire de l\'appareil semble incorrect. Activez la date et l\'heure automatiques.',
      AntiFraudSignal.untrustedInstaller:
          'Cette application n\'a pas été installée depuis une boutique de confiance. Installez-la depuis la boutique officielle.',
      AntiFraudSignal.signatureMismatch:
          'Cette application a été modifiée ou re-signée. Installez la version officielle.',
      AntiFraudSignal.accessibilityAbuse:
          'Un service d\'accessibilité capable de lire votre écran est actif.',
      AntiFraudSignal.remoteControlApp:
          'Une application de contrôle à distance est installée. Désinstallez-la pour continuer.',
      AntiFraudSignal.clonedApp:
          'L\'application s\'exécute dans un espace cloné ou parallèle.',
      AntiFraudSignal.userCertificates:
          'Un certificat de sécurité installé par l\'utilisateur a été détecté.',
      AntiFraudSignal.sideloaded:
          'Cette application a été installée en dehors de l\'App Store.',
      AntiFraudSignal.automation:
          "Cette application est contrôlée par un outil d'automatisation.",
      AntiFraudSignal.activeCall:
          'Un appel téléphonique est en cours. Raccrochez pour continuer.',
      AntiFraudSignal.noScreenLock:
          "Cet appareil n'a pas de verrouillage d'écran. Définissez un code, un schéma ou un mot de passe pour continuer.",
      AntiFraudSignal.appDataMigrated:
          "Les données de cette application viennent d'un autre appareil ou d'une sauvegarde. Reconnectez-vous pour continuer.",
    },
  );

  static const AntiFraudMessages spanish = AntiFraudMessages(
    title: 'No se puede verificar este dispositivo',
    subtitle: 'Soluciona lo siguiente e inténtalo de nuevo:',
    scanFailed: 'No pudimos verificar este dispositivo. Inténtalo de nuevo.',
    retry: 'Reintentar',
    overlayTitle: 'Otra aplicación está cubriendo esta',
    overlayMessage:
        'Para continuar, cierra esa aplicación o impide que se muestre sobre otras aplicaciones. '
        'Desliza hacia abajo desde la parte superior: las notificaciones suelen mostrar su nombre.',
    overlaySettings: 'Abrir ajustes',
    closingIn: _closingSpanish,
    signals: <AntiFraudSignal, String>{
      AntiFraudSignal.vpn: 'Hay una VPN activa. Desactívala para continuar.',
      AntiFraudSignal.proxy:
          'Hay un proxy de red configurado. Elimínalo para continuar.',
      AntiFraudSignal.mockLocation:
          'Se detectó una ubicación GPS falsa o una aplicación de simulación. Desactívala para continuar.',
      AntiFraudSignal.virtualCamera:
          'Se detectó una cámara virtual o externa. Desactívala para continuar.',
      AntiFraudSignal.emulator:
          'La aplicación se ejecuta en un emulador o simulador. Usa un dispositivo real para continuar.',
      AntiFraudSignal.rooted:
          'Este dispositivo tiene root o jailbreak. Usa un dispositivo sin modificar para continuar.',
      AntiFraudSignal.hooked:
          'Se detectó una herramienta de hooking o instrumentación en esta aplicación. Elimínala para continuar.',
      AntiFraudSignal.debugger:
          'Hay un depurador conectado a esta aplicación. Desconéctalo para continuar.',
      AntiFraudSignal.screenCapture:
          'La pantalla se está grabando o duplicando. Detenlo para continuar.',
      AntiFraudSignal.developerOptions:
          'Las opciones de desarrollador están activadas.',
      AntiFraudSignal.adb: 'La depuración USB o inalámbrica está activada.',
      AntiFraudSignal.clockTampering:
          'La fecha, la hora o la zona horaria del dispositivo parece incorrecta. Activa la fecha y hora automáticas.',
      AntiFraudSignal.untrustedInstaller:
          'Esta aplicación no se instaló desde una tienda de confianza. Instálala desde la tienda oficial.',
      AntiFraudSignal.signatureMismatch:
          'Esta aplicación fue modificada o firmada de nuevo. Instala la versión oficial.',
      AntiFraudSignal.accessibilityAbuse:
          'Hay un servicio de accesibilidad activo que puede leer tu pantalla.',
      AntiFraudSignal.remoteControlApp:
          'Hay una aplicación de control remoto instalada. Desinstálala para continuar.',
      AntiFraudSignal.clonedApp:
          'La aplicación se ejecuta en un espacio clonado o paralelo.',
      AntiFraudSignal.userCertificates:
          'Se detectó un certificado de seguridad instalado por el usuario.',
      AntiFraudSignal.sideloaded:
          'Esta aplicación se instaló fuera de la App Store.',
      AntiFraudSignal.automation:
          'Esta aplicación está siendo controlada por una herramienta de automatización.',
      AntiFraudSignal.activeCall:
          'Hay una llamada telefónica en curso. Cuelga para continuar.',
      AntiFraudSignal.noScreenLock:
          'Este dispositivo no tiene bloqueo de pantalla. Configura un PIN, patrón o contraseña para continuar.',
      AntiFraudSignal.appDataMigrated:
          'Los datos de esta aplicación vienen de otro dispositivo o de una copia de seguridad. Vuelve a iniciar sesión para continuar.',
    },
  );

  static const Map<String, AntiFraudMessages> _byLanguage =
      <String, AntiFraudMessages>{
        'en': english,
        'ar': arabic,
        'fr': french,
        'es': spanish,
      };
}

String _closingEnglish(int n) => n == 1
    ? 'The app will close in 1 second.'
    : 'The app will close in $n seconds.';

// French treats 0 and 1 as singular.
String _closingFrench(int n) => n <= 1
    ? "L'application se fermera dans $n seconde."
    : "L'application se fermera dans $n secondes.";

String _closingSpanish(int n) => n == 1
    ? 'La aplicación se cerrará en 1 segundo.'
    : 'La aplicación se cerrará en $n segundos.';

// Arabic has distinct forms for 1, 2, 3-10 and 11+ (0 and 100+ ignored here).
String _closingArabic(int n) {
  final unit = switch (n) {
    1 => 'ثانية واحدة',
    2 => 'ثانيتين',
    >= 3 && <= 10 => '$n ثوانٍ',
    _ => '$n ثانية',
  };
  return 'سيُغلق التطبيق خلال $unit.';
}
