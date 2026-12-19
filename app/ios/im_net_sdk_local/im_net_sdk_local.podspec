Pod::Spec.new do |s|
  s.name             = 'im_net_sdk_local'
  s.version          = '1.1.5'
  s.summary          = 'Local XCFramework bridge for Astro im_net_sdk'
  s.homepage         = 'https://github.com/AstroTalk2026/im_net_sdk'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Agent-Pocket' => 'dev@agent-pocket.local' }
  s.source           = { :path => '.' }
  s.platform         = :ios, '15.0'
  s.source_files     = 'im_net_sdk_keep.c'
  s.vendored_frameworks = 'im_net_sdk.xcframework'
  s.libraries        = 'c++', 'sqlite3', 'z'
  s.frameworks       = 'Foundation', 'Security', 'SystemConfiguration', 'CFNetwork'
  s.pod_target_xcconfig = {
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386 x86_64'
  }
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -Wl,-u,_agent_pocket_keep_im_sdk_symbols'
  }
end
