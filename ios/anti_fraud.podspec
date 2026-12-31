#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint anti_fraud.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'anti_fraud'
  s.version          = '0.6.0'
  s.summary          = "Detects VPNs, proxies, mock location, virtual cameras and tampered environments."
  s.description      = <<-DESC
Integrity signal scanner for mobile apps.
                       DESC
  s.homepage         = 'https://github.com/Hamza-Shewa/flutter-anti-virtuals'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Hamza Shewa' => 'shewa.hz98@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files = 'anti_fraud/Sources/anti_fraud/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # Declares the required-reason APIs the plugin uses (UserDefaults).
  s.resource_bundles = {'anti_fraud_privacy' => ['anti_fraud/Sources/anti_fraud/PrivacyInfo.xcprivacy']}
end
