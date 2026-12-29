Pod::Spec.new do |s|
  s.name = 'LocationSession'
  s.version = '0.2.0'
  s.summary = 'Location device session'
  s.author = 'Location'
  s.homepage = 'https://rozin.jp'
  s.license = { :type => 'Proprietary' }
  s.source = { :path => '.' }
  s.platform = :ios, '15.1'
  s.swift_version = '5.9'
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.source_files = '*.swift'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
