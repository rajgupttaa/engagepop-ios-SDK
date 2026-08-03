# EngagePop iOS SDK

Native push notifications for your iOS app, powered by [EngagePop](https://engagepop.com).

- Request notification permission and register the device with EngagePop
- Receive and display notifications (foreground + background)
- Track opens and route deep links
- Rich-media (image) notifications via an optional Notification Service Extension

Requires iOS 13+. Swift 5.9+.

## Before you start

In the EngagePop dashboard, open **Mobile Apps → Register app** and create an
iOS app with your bundle id + APNs auth key (`.p8`). You'll get two keys:

- **Site key** — `ep_…` (your account's public key)
- **App key** — `epm_…` (this app)

## Install

### Swift Package Manager

In Xcode: **File → Add Package Dependencies…** and enter:

```
https://github.com/rajgupttaa/engagepop-ios-SDK
```

Or in `Package.swift`:

```swift
.package(url: "https://github.com/rajgupttaa/engagepop-ios-SDK", from: "0.1.0")
```

### CocoaPods

```ruby
pod 'EngagePop', '~> 0.1'
```

## Setup

1. Enable the **Push Notifications** capability on your app target, and add
   **Background Modes → Remote notifications**.

2. Configure the SDK as early as possible and ask for permission:

```swift
import EngagePop

// e.g. in AppDelegate.application(_:didFinishLaunchingWithOptions:)
EngagePop.configure(siteKey: "ep_…", appKey: "epm_…")
EngagePop.requestPushAuthorization()

// Route taps that carry a deep link:
EngagePop.shared.deepLinkHandler = { url in
    // navigate to `url`
}
```

3. Forward the two APNs callbacks from your `UIApplicationDelegate`:

```swift
func application(_ application: UIApplication,
                 didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    EngagePop.setDeviceToken(deviceToken)
}

func application(_ application: UIApplication,
                 didFailToRegisterForRemoteNotificationsWithError error: Error) {
    EngagePop.handleRegistrationError(error)
}
```

That's it — the SDK installs itself as the `UNUserNotificationCenter` delegate
(chaining to any delegate you already set), shows foreground notifications, and
reports opens.

## Know your users (identify / track / convert)

```swift
// After login, tell EngagePop who the user is — powers targeting + {{merge tags}}:
EngagePop.identify(["name": "Sarah", "plan": "Pro"])

// Record custom events (can drive social proof):
EngagePop.track("purchase", properties: ["product": "Blue Sneakers"])

// Attribute revenue on your thank-you screen:
EngagePop.convert(value: 49.99, order: "1234", campaignID: 12)

// On logout:
EngagePop.reset()
```

### What identify() unlocks

The attributes you set drive targeting across EngagePop:

- **Push audience filters** — in the dashboard push composer, add an audience
  filter like `plan is pro`: the notification only reaches devices whose
  identify attributes match every filter.
- **Popup "User attribute" conditions** *(SDK 0.2.4+)* — popup campaigns can
  add an audience condition like `plan is pro`, evaluated on-device against the
  same attributes. Older SDK versions skip the condition (the popup still
  shows), so ship 0.2.4+ before gating exclusive content on it.
- **`{{merge tags}}`** — popups substitute `{{name}}`, `{{plan}}`, etc.

## In-app popups

Once configured, the SDK automatically fetches your published **popup** campaigns
and shows the first eligible one (respecting A/B variants, audience conditions,
and frequency rules). `{{merge tags}}` fill from the identify attributes above.

The popup shows as a modal **over your current screen** (like a website popup) —
the SDK handles presentation, you don't position it.

**Control where/when it appears.** By default a popup can appear on launch on
whatever screen is showing. To control placement, turn off auto-show and trigger
popups only where appropriate:

```swift
EngagePop.configure(EngagePopConfig(siteKey: "ep_…", appKey: "epm_…",
                                    autoShowInAppMessages: false))

// …then, on a screen where a popup is OK:
EngagePop.refreshInAppMessages()
```

The native renderer covers the common blocks (heading, text, image, button,
email capture, divider, spacer); richer blocks (spin wheel, survey, …) render on
web today and are being added natively.

## Notification inbox / bell

The SDK keeps a local history of notifications so you can build an in-app
inbox/bell without storing anything yourself:

```swift
let messages = EngagePop.shared.inbox?.messages ?? []   // newest first
let unread   = EngagePop.shared.inbox?.unreadCount ?? 0  // bind to a badge

EngagePop.shared.inbox?.markRead(message.id)
EngagePop.shared.inbox?.markAllRead()
EngagePop.shared.inbox?.remove(message.id)
EngagePop.shared.inbox?.clear()

// Refresh your badge when it changes:
NotificationCenter.default.addObserver(forName: Inbox.didChangeNotification, object: nil, queue: .main) { _ in
    // reload your bell
}
```

Out of the box the inbox captures notifications **shown in the foreground** and
ones the user **taps**. To also capture notifications delivered while the app is
in the background, share an **App Group** between your app and its Notification
Service Extension:

```swift
// App:
EngagePop.configure(EngagePopConfig(siteKey: "ep_…", appKey: "epm_…",
                                    appGroupIdentifier: "group.com.you.app"))

// NSE subclass:
class NotificationService: EngagePopNotificationService {
    override init() {
        super.init()
        EngagePopNotificationService.appGroupIdentifier = "group.com.you.app"
    }
}
```

## Rich media (optional)

To show images in notifications, add a **Notification Service Extension** target
and make its service class subclass ours:

```swift
import EngagePop

class NotificationService: EngagePopNotificationService {}
```

## Delivery receipts

With the NSE in place, the SDK reports a **delivered** receipt for every push
that reaches the device — the dashboard shows the full funnel
Sent → Delivered → Opened. No extra code when you share an App Group (above):
`configure()` mirrors the credentials there and the NSE picks them up.

Without an App Group, set the credentials in your NSE subclass instead:

```swift
class NotificationService: EngagePopNotificationService {
    override init() {
        super.init()
        EngagePopNotificationService.siteKey = "ep_…"
        EngagePopNotificationService.appKey = "epm_…"
        // EngagePopNotificationService.apiBaseURL = URL(string: "http://localhost:8080")! // non-production edge only
    }
}
```

Receipts are best-effort (the extension is short-lived); treat Delivered as a
rate, not a ledger.

## SwiftUI apps

Use an `@UIApplicationDelegateAdaptor` to reach the APNs callbacks above, or call
`EngagePop.configure(…)` / `requestPushAuthorization()` from your `App.init()`.

## Testing against a local edge

Point the SDK at a non-production delivery plane:

```swift
EngagePop.configure(EngagePopConfig(
    siteKey: "ep_…", appKey: "epm_…",
    apiBaseURL: URL(string: "http://localhost:8080")!,
    debugLogging: true
))
```

Use an **APNs sandbox** app (development build) — register the app in the
dashboard with environment **Sandbox**.

## Notes

- The APNs device token is not a secret (Apple issues it to your app), so it's
  stored in `UserDefaults`. If you prefer, wipe it on logout with your own logic.
- Phase 1 covers push. Analytics identify/track and native in-app messages land
  in later SDK versions.

## Publishing (maintainers)

This package is developed inside the EngagePop monorepo under `sdks/ios`. SPM
requires `Package.swift` at a repository root, so releases are published by
mirroring this directory to the public `engagepop-ios` repo (git subtree) and
tagging there:

```bash
git subtree split --prefix=sdks/ios -b ios-release
git push git@github.com:engagepop/engagepop-ios.git ios-release:main
# then tag vX.Y.Z on that repo for SPM + push the podspec to the CocoaPods trunk
```

## Device attestation (App Attest)

When the app's **attestation mode** is set to `monitor` or `enforce` in the
EngagePop dashboard, the SDK automatically proves app authenticity with
[App Attest](https://developer.apple.com/documentation/devicecheck): a one-time
Secure Enclave key attestation, then cheap assertions that mint short-lived
sessions attached to registrations and events. No code changes — one
prerequisite: add the **App Attest capability** to your app target (Signing &
Capabilities → App Attest). Simulators and iOS < 14 are skipped gracefully;
whether unattested traffic is accepted is your dashboard policy (`monitor`
verifies and logs without blocking, `enforce` rejects).
