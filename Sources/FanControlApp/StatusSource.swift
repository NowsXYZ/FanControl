import FanControlCore
import Foundation

/// What the menu bar shows. Comes from the root daemon's API, or from local sensor reads
/// when the daemon is not running (temperatures still work; rules do not).
struct LiveStatus {
    var temps: [String: Double] = [:]
    var fans: [FanInfo] = []
    var active: [String] = []
    var rules: [RuleState] = []
    var daemonRunning = false
    var dryRun = false
    var problem: String?

    struct RuleState: Decodable { let name: String; let active: Bool }
}

final class StatusSource {
    static let configPath = "/Library/Application Support/FanControl/config.json"

    private struct API: Decodable {
        let temps: [String: Double]
        let fans: [FanInfo]
        let active: [String]
        let rules: [LiveStatus.RuleState]
        let dryRun: Bool
        let lastError: String?
        let configError: String?
        let unknownSensors: [String]?
    }

    private lazy var smc: SMC? = try? SMC()
    private lazy var reader: SensorReader? = smc.map(SensorReader.init)
    private lazy var fanController: FanController? = smc.map(FanController.init)
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 3
        return URLSession(configuration: c)
    }()

    /// Dashboard URL, using the port from the installed config if present.
    var dashboardURL: URL {
        let web = (try? Config.load(Self.configPath))?.web ?? WebConfig()
        let host = (web.host == "0.0.0.0" || web.host == "*") ? "127.0.0.1" : web.host
        return URL(string: "http://\(host):\(web.port)/")!
    }

    func fetch(_ done: @escaping (LiveStatus) -> Void) {
        let url = dashboardURL.appendingPathComponent("api/status")
        session.dataTask(with: url) { [weak self] data, _, _ in
            guard let self else { return }
            var s = LiveStatus()
            if let data, let api = try? JSONDecoder().decode(API.self, from: data) {
                s.temps = api.temps
                s.fans = api.fans
                s.active = api.active
                s.rules = api.rules
                s.dryRun = api.dryRun
                s.daemonRunning = true
                s.problem = api.configError.map { tr("配置错误: ", "Config error: ") + $0 } ?? api.lastError.map { tr("风扇写入失败: ", "Fan write failed: ") + $0 }
                if s.problem == nil, let u = api.unknownSensors, !u.isEmpty { s.problem = tr("未知传感器: ", "Unknown sensors: ") + u.joined(separator: ", ") }
            } else {
                // Daemon down: read sensors ourselves so the menu bar still shows temperatures.
                s.temps = self.reader?.read().groups ?? [:]
                s.fans = self.fanController?.all() ?? []
                s.problem = tr("后台服务未运行，规则不会生效", "Background service not running; rules are not applied")
            }
            DispatchQueue.main.async { done(s) }
        }.resume()
    }
}
