import FanControlCore
import Foundation

/// JSON API of the root service (fanctl run) on localhost.
struct ServiceStatus: Decodable {
    var time: Double
    var temps: [String: Double]
    var fans: [FanInfo]
    var active: [String]
    var interval: Double
    var dryRun: Bool
    var lastError: String?
    var configError: String?
    var unknownSensors: [String]?
    var sensors: [SensorReading]
    var version: String?
}

struct ServiceConfig: Decodable {
    var config: Config
    var path: String
    var writable: Bool
    var groups: [String]
    var sensors: [SensorReading]
    var fans: [FanInfo]
}

struct SaveResult: Decodable {
    var ok: Bool
    var error: String?
    var unknownSensors: [String]?
    var wouldTrigger: [String]?
}

enum ServiceAPI {
    static let configPath = "/Library/Application Support/FanControl/config.json"

    static var baseURL: URL {
        if let p = ProcessInfo.processInfo.environment["FANCONTROL_URL"], let u = URL(string: p) { return u }  // testing
        let web = (try? Config.load(configPath))?.web ?? WebConfig()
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
    static func config() async throws -> ServiceConfig { try await get("api/config", ServiceConfig.self) }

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
