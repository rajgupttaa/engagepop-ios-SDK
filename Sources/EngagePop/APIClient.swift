import Foundation

/// Thin URLSession wrapper for the two delivery-plane endpoints the SDK talks to.
/// Completion-based (no async/await) so the package stays compatible with older
/// deployment targets.
final class APIClient {
    private let config: EngagePopConfig
    private let session: URLSession
    private let encoder: JSONEncoder

    init(config: EngagePopConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
        self.encoder = JSONEncoder()
    }

    func register(_ body: RegisterRequest, completion: ((Result<Void, Error>) -> Void)? = nil) {
        post(path: "/v1/mobile/register", body: body, completion: completion)
    }

    func sendEvents(_ body: MobileEventsRequest, completion: ((Result<Void, Error>) -> Void)? = nil) {
        post(path: "/v1/mobile/events", body: body, completion: completion)
    }

    /// Fetches the in-app campaign config for the site.
    func fetchConfig(siteKey: String, completion: @escaping (Result<MobileConfigResponse, Error>) -> Void) {
        let url = config.apiBaseURL.appendingPathComponent("/v1/mobile/config/\(siteKey)")
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status), let data = data else {
                completion(.failure(EngagePopError.http(status)))
                return
            }
            do {
                let decoded = try JSONDecoder().decode(MobileConfigResponse.self, from: data)
                completion(.success(decoded))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }

    // MARK: - Internals

    private func post<T: Encodable>(
        path: String,
        body: T,
        completion: ((Result<Void, Error>) -> Void)?
    ) {
        let url = config.apiBaseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            request.httpBody = try encoder.encode(body)
        } catch {
            EPLog.error("encode \(path) failed: \(error)")
            completion?(.failure(error))
            return
        }

        EPLog.debug("POST \(path)")
        let task = session.dataTask(with: request) { _, response, error in
            if let error = error {
                EPLog.error("\(path) failed: \(error.localizedDescription)")
                completion?(.failure(error))
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                EPLog.error("\(path) returned HTTP \(status)")
                completion?(.failure(EngagePopError.http(status)))
                return
            }
            EPLog.debug("\(path) → \(status)")
            completion?(.success(()))
        }
        task.resume()
    }
}

/// Errors surfaced by the SDK.
public enum EngagePopError: Error, Equatable {
    /// The SDK was used before ``EngagePop/configure(_:)`` was called.
    case notConfigured
    /// A request completed with a non-2xx status.
    case http(Int)
}
