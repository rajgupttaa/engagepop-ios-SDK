#if canImport(UIKit)
import UIKit

/// Fetches the site's in-app campaigns and shows the first eligible popup:
/// resolves the A/B variant, checks targeting + frequency, waits for the trigger,
/// renders natively, and reports the funnel (impression/click/close/submit).
final class InAppCoordinator {
    private let config: EngagePopConfig
    private let api: APIClient
    private let storage: Storage
    private let gate: FrequencyGate

    init(config: EngagePopConfig, api: APIClient, storage: Storage, gate: FrequencyGate = FrequencyGate()) {
        self.config = config
        self.api = api
        self.storage = storage
        self.gate = gate
    }

    /// Records a conversion for stop-after-convert frequency capping.
    func recordConvert(campaignID: Int64) {
        gate.recordConvert(campaignID: campaignID)
    }

    /// Fetches config and shows the first eligible popup (one per refresh, like
    /// the web loader's one-popup-per-page).
    func refresh() {
        api.fetchConfig(siteKey: config.siteKey) { [weak self] result in
            guard let self = self, case let .success(resp) = result else { return }
            self.evaluate(resp.campaigns)
        }
    }

    private func evaluate(_ campaigns: [MobileCampaign]) {
        for campaign in campaigns where campaign.type == "popup" && campaign.campaignID > 0 {
            let ab = ABTest.parse(campaign.config["ab"])
            let variant = ab.flatMap {
                VariantPicker.pick(visitorID: storage.visitorID, campaignID: campaign.campaignID, variants: $0.variants)
            }
            let resolvedConfig = variant?.config ?? campaign.config
            guard let popup = Popup.parse(campaignID: campaign.campaignID, variant: variant?.key, config: resolvedConfig) else {
                continue
            }

            let targeting = Targeting.parse(campaign.targeting)
            guard gate.allows(campaignID: popup.campaignID, frequency: targeting.frequency),
                  Audience.matches(targeting, ruleContext()) else {
                continue
            }

            // Holdout arm: log the exposure at the moment the popup would have
            // shown (mirrors the web loader), count the "show" for frequency
            // parity, and never render.
            if variant?.holdout == true {
                send(type: "impression", popup: popup)
                gate.recordShow(campaignID: popup.campaignID)
                return
            }

            let delay = triggerDelay(campaign.triggers)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.present(popup)
            }
            return // one popup per refresh
        }
    }

    private func ruleContext() -> RuleContext {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "mobile"
        return RuleContext(
            device: device, country: nil, subscribed: storage.subscribed,
            attributes: storage.attributes // identify() store, for attr:<key> conditions
        )
    }

    /// Native-applicable triggers: `load` (0s) and `delay` (seconds). Web-only
    /// triggers (scroll/exit/click/inactivity/pages) fall back to a 1s delay.
    private func triggerDelay(_ triggers: JSONValue?) -> TimeInterval {
        guard let list = triggers?.arrayValue, !list.isEmpty else { return 1 }
        for t in list {
            switch t.string("type", "") {
            case "load": return 0
            case "delay": return t.double("value", 5)
            default: continue
            }
        }
        return 1
    }

    // MARK: - Presentation + funnel

    /// Bridges the renderer's persistence hooks onto Storage.
    private struct StoragePersistence: PopupPersistence {
        let storage: Storage
        func get(_ key: String) -> String? { storage.rendererGet(key) }
        func put(_ key: String, _ value: String) { storage.rendererPut(key, value) }
    }

    private func present(_ popup: Popup) {
        guard let top = InAppCoordinator.topViewController() else { return }
        let vc = PopupViewController(
            popup: popup,
            attributes: storage.attributes,
            storedPrize: storage.spunPrize(campaignID: popup.campaignID),
            persistence: StoragePersistence(storage: storage)
        )

        vc.onImpression = { [weak self] in
            self?.gate.recordShow(campaignID: popup.campaignID)
            self?.send(type: "impression", popup: popup)
        }
        vc.onButton = { [weak self] action, url, label in
            self?.send(type: "click", popup: popup, label: label ?? url)
            if action == "url", let s = url, let link = URL(string: s) {
                if let handler = EngagePop.shared.deepLinkHandler {
                    handler(link)
                } else {
                    UIApplication.shared.open(link)
                }
            }
        }
        vc.onClose = { [weak self] in
            self?.send(type: "close", popup: popup)
        }
        vc.onInteract = { [weak self] label in
            self?.send(type: "click", popup: popup, label: label)
        }
        vc.onSpun = { [weak self] prize in
            self?.storage.recordSpin(campaignID: popup.campaignID, prize: prize)
        }
        vc.onSubmitFields = { [weak self] fields in
            let email = fields["email"].flatMap { $0.isEmpty ? nil : $0 }
            if email != nil { self?.storage.subscribed = true }
            // A form submit IS the conversion for "stop after convert" (matches
            // the web loader) — otherwise the popup reappears next session.
            self?.gate.recordConvert(campaignID: popup.campaignID)
            self?.send(type: "submit", popup: popup, email: email, fields: fields)
        }

        top.present(vc, animated: true)
    }

    private func send(type: String, popup: Popup, label: String? = nil, email: String? = nil, fields: [String: String]? = nil) {
        var event = MobileEvent(type: type, campaignID: popup.campaignID)
        event.variant = popup.variant
        event.label = label
        event.email = email
        if let fields = fields, !fields.isEmpty { event.fields = fields }
        EngagePop.reportEvents([event])
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
#endif
