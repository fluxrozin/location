Pod::Spec.new do |s|
  s.name = 'LocationSession'
  s.version = '0.3.0'
  s.summary = 'Location device session'
  s.author = 'Location'
  s.homepage = 'https://rozin.jp'
  s.license = { :type => 'Proprietary' }
  s.source = { :path => '.' }
  s.platform = :ios, '17.4'
  s.swift_version = '5.9'
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.source_files = '*.swift'
  s.vendored_frameworks = 'IDevice.xcframework'
  s.frameworks = 'Security', 'SystemConfiguration'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_INCLUDE_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/IDevice.xcframework/ios-arm64/Headers"'
  }
end
