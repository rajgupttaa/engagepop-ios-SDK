Pod::Spec.new do |s|
  s.name             = "EngagePop"
  s.version          = "0.2.3"
  s.summary          = "EngagePop iOS SDK — native push notifications."
  s.description      = <<-DESC
    Add EngagePop native push to your iOS app: request permission, register the
    device with EngagePop, receive and display notifications, track opens, and
    route deep links. Rich-media images via an optional Notification Service
    Extension base class.
  DESC
  s.homepage         = "https://engagepop.com"
  s.license          = { :type => "MIT", :file => "LICENSE" }
  s.author           = { "EngagePop" => "support@engagepop.com" }
  s.source           = { :git => "https://github.com/rajgupttaa/engagepop-ios-SDK.git", :tag => s.version.to_s }

  s.ios.deployment_target = "13.0"
  s.tvos.deployment_target = "13.0"
  s.swift_version    = "5.9"

  s.source_files     = "Sources/EngagePop/**/*.swift"
  s.frameworks       = "Foundation", "UserNotifications"

  # App Store privacy manifest.
  s.resource_bundles = { "EngagePop" => ["Sources/EngagePop/PrivacyInfo.xcprivacy"] }
end
