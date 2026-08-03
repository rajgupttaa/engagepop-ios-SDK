import Foundation
#if canImport(DeviceCheck)
import DeviceCheck
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

/// App Attest integration: proves to the EngagePop edge that requests come from
/// the genuine, unmodified app on real hardware (not a script holding extracted
/// keys). Flow: fetch a one-time challenge → have the Secure Enclave attest it
/// (a one-time key attestation on first run, cheap assertions after) → exchange
/// the proof for a short-lived session token the outbox attaches to writes.
///
/// Fail-open by design: when App Attest is unavailable (simulator, iOS < 14) or
/// the server's attestation mode is `off`, requests are sent without a session.
/// Whether unattested traffic is *accepted* is the server-side per-app policy.
final class Attestation {
    private let config: EngagePopConfig
    private let session: URLSession
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.engagepop.attest")

    private let keyIDStoreKey = "engagepop.attest.keyid"
    private let modeStoreKey = "engagepop.attest.mode" // ["mode": .., "at": epoch]
    private let modeCacheTTL: TimeInterval = 6 * 3600

    // In-memory session (short-lived; re-minted after expiry or a server 403).
    private var sessionToken: String?
    private var sessionExpiry = Date.distantPast
    private var pending: [(String?) -> Void] = []
    private var running = false

    init(config: EngagePopConfig, session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.config = config
        self.session = session
        self.defaults = defaults
    }

    /// Yields a valid attest session token, minting one if needed — or nil when
    /// attestation is unsupported, disabled server-side, or failing (fail-open).
    /// Callbacks may fire on the internal queue.
    func sessionToken(_ completion: @escaping (String?) -> Void) {
        queue.async {
            if let token = self.sessionToken, self.sessionExpiry > Date() {
                completion(token)
                return
            }
            guard self.supported, !self.modeCachedOff else {
                completion(nil)
                return
            }
            self.pending.append(completion)
            guard !self.running else { return }
            self.running = true
            self.mint { token in
                self.queue.async {
                    self.running = false
                    let waiters = self.pending
                    self.pending = []
                    waiters.forEach { $0(token) }
                }
            }
        }
    }

    /// Drop the cached session (the server rejected it — expired or revoked).
    func invalidateSession() {
        queue.async {
            self.sessionToken = nil
            self.sessionExpiry = .distantPast
        }
    }

    // MARK: - Attest flow (any thread; hops back to `queue` to mutate state)

    private var supported: Bool {
        #if canImport(DeviceCheck)
        if #available(iOS 14.0, macOS 11.0, tvOS 15.0, *) {
            return DCAppAttestService.shared.isSupported
        }
        #endif
        return false
    }

    private var modeCachedOff: Bool {
        guard let cached = defaults.dictionary(forKey: modeStoreKey),
              let mode = cached["mode"] as? String,
              let at = cached["at"] as? TimeInterval else { return false }
        return mode == "off" && Date().timeIntervalSince1970 - at < modeCacheTTL
    }

    private func mint(_ completion: @escaping (String?) -> Void) {
        fetchChallenge { result in
            guard let (mode, challenge) = result else {
                completion(nil)
                return
            }
            self.defaults.set(["mode": mode, "at": Date().timeIntervalSince1970], forKey: self.modeStoreKey)
            guard mode != "off", let challenge = challenge else {
                completion(nil)
                return
            }
            self.prove(challenge: challenge, allowKeyReset: true, completion: completion)
        }
    }

    /// Attest (no stored key) or assert (stored key) the challenge, then verify.
    /// On an "unknown key" style rejection the stored key id is cleared and the
    /// whole flow retried once with a FRESH challenge (challenges are single-use).
    private func prove(challenge: String, allowKeyReset: Bool, completion: @escaping (String?) -> Void) {
        #if canImport(DeviceCheck)
        guard #available(iOS 14.0, macOS 11.0, tvOS 15.0, *) else {
            completion(nil)
            return
        }
        let service = DCAppAttestService.shared
        let hash = Data(SHA256.hash(data: Data(challenge.utf8)))

        if let keyID = defaults.string(forKey: keyIDStoreKey) {
            service.generateAssertion(keyID, clientDataHash: hash) { assertion, error in
                guard let assertion = assertion, error == nil else {
                    // Enclave lost the key (e.g. restore to new device) — start over.
                    EPLog.debug("attest assertion failed: \(error?.localizedDescription ?? "?")")
                    self.resetKeyAndRetry(allowed: allowKeyReset, completion: completion)
                    return
                }
                self.verify(body: [
                    "kind": "assert", "key_id": keyID,
                    "assertion": assertion.base64EncodedString(), "challenge": challenge,
                ]) { token, rejected in
                    if token == nil && rejected {
                        // Server no longer knows this key — re-attest from scratch.
                        self.resetKeyAndRetry(allowed: allowKeyReset, completion: completion)
                    } else {
                        completion(token)
                    }
                }
            }
        } else {
            service.generateKey { keyID, error in
                guard let keyID = keyID, error == nil else {
                    EPLog.debug("attest key generation failed: \(error?.localizedDescription ?? "?")")
                    completion(nil)
                    return
                }
                service.attestKey(keyID, clientDataHash: hash) { attestation, error in
                    guard let attestation = attestation, error == nil else {
                        EPLog.debug("attest attestation failed: \(error?.localizedDescription ?? "?")")
                        completion(nil)
                        return
                    }
                    self.verify(body: [
                        "kind": "attest", "key_id": keyID,
                        "attestation": attestation.base64EncodedString(), "challenge": challenge,
                    ]) { token, _ in
                        if token != nil { self.defaults.set(keyID, forKey: self.keyIDStoreKey) }
                        completion(token)
                    }
                }
            }
        }
        #else
        completion(nil)
        #endif
    }

    private func resetKeyAndRetry(allowed: Bool, completion: @escaping (String?) -> Void) {
        defaults.removeObject(forKey: keyIDStoreKey)
        guard allowed else {
            completion(nil)
            return
        }
        fetchChallenge { result in
            guard let (mode, challenge) = result, mode != "off", let challenge = challenge else {
                completion(nil)
                return
            }
            self.prove(challenge: challenge, allowKeyReset: false, completion: completion)
        }
    }

    // MARK: - Edge endpoints

    /// POST /v1/mobile/attest/challenge → (mode, challenge?) or nil on failure.
    private func fetchChallenge(_ completion: @escaping ((String, String?)?) -> Void) {
        post(path: "/v1/mobile/attest/challenge", body: [
            "site_key": config.siteKey, "app_key": config.appKey,
        ]) { json in
            guard let json = json, let mode = json["mode"] as? String else {
                completion(nil)
                return
            }
            completion((mode, json["challenge"] as? String))
        }
    }

    /// POST /v1/mobile/attest/verify → (token?, rejected). `rejected` is true on
    /// a definitive 4xx (bad/unknown proof) as opposed to a transport failure.
    private func verify(body: [String: Any], completion: @escaping (String?, Bool) -> Void) {
        var full = body
        full["site_key"] = config.siteKey
        full["app_key"] = config.appKey
        post(path: "/v1/mobile/attest/verify", body: full, statusOut: { status, json in
            guard let json = json, let token = json["attest_session"] as? String else {
                completion(nil, (400..<500).contains(status))
                return
            }
            let ttl = (json["expires_in"] as? Double) ?? 3600
            self.queue.async {
                self.sessionToken = token
                self.sessionExpiry = Date().addingTimeInterval(max(60, ttl - 60))
            }
            completion(token, false)
        })
    }

    // MARK: - Tiny JSON POST helpers

    private func post(path: String, body: [String: Any], completion: @escaping ([String: Any]?) -> Void) {
        post(path: path, body: body, statusOut: { _, json in completion(json) })
    }

    private func post(path: String, body: [String: Any], statusOut: @escaping (Int, [String: Any]?) -> Void) {
        let url = config.apiBaseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        session.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error == nil, (200..<300).contains(status), let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                EPLog.debug("attest \(path) failed (status \(status))")
                statusOut(status, nil)
                return
            }
            statusOut(status, json)
        }.resume()
    }
}
