import FanControlCore
import Foundation

/// Client for the root service's loopback JSON API (types in FanControlCore/API.swift).
enum ServiceAPI {
    static var baseURL: URL {
        if let p = ProcessInfo.processInfo.environment["FANCONTROL_URL"], let u = URL(string: p) { return u }  // testing
        let web = (try? Config.load(Paths.config))?.web ?? WebConfig()
        let host = (web.host == "0.0.0.0" || web.host == "*") ? "127.0.0.1" : web.host
        return URL(string: "http://\(host):\(web.port)/")!
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static func get<T: Decodable>(_ path: String, _ type: T.Type) async throws -> T {
        let (data, resp) = try await session.data(from: baseURL.appendingPathComponent(path))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func status() async throws -> ServiceStatus { try await get("api/status", ServiceStatus.self) }
    static func config() async throws -> ConfigView { try await get("api/config", ConfigView.self) }

    static func history(minutes: Int) async throws -> [Sample] {
        var c = URLComponents(url: baseURL.appendingPathComponent("api/history"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "minutes", value: String(minutes))]
        let (data, _) = try await session.data(from: c.url!)
        return try JSONDecoder().decode([Sample].self, from: data)
    }

    static func save(_ config: Config, dryRun: Bool) async -> SaveResult {
        var c = URLComponents(url: baseURL.appendingPathComponent("api/config"), resolvingAgainstBaseURL: false)!
        if dryRun { c.queryItems = [URLQueryItem(name: "dryRun", value: "1")] }
        var req = URLRequest(url: c.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "X-FanControl-Request")
        do {
            req.httpBody = try JSONEncoder().encode(config)
            let (data, _) = try await session.data(for: req)
            return try JSONDecoder().decode(SaveResult.self, from: data)
        } catch {
            return SaveResult(ok: false, error: error.localizedDescription)
        }
    }
}
