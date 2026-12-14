import FanControlCore
import Foundation

/// What the menu bar shows. Comes from the service's API, or from local sensor reads
/// when the service is not running (temperatures still work; rules do not).
struct LiveStatus {
    var temps: [String: Double] = [:]
    var fans: [FanInfo] = []
    var active: [String] = []
    var serviceRunning = false
    var dryRun = false
    var problem: String?
}

final class StatusSource {
    private lazy var smc: SMC? = try? SMC()
    private lazy var reader: SensorReader? = smc.map(SensorReader.init)
    private lazy var fanController: FanController? = smc.map(FanController.init)

    func fetch() async -> LiveStatus {
        var s = LiveStatus()
        if let api = try? await ServiceAPI.status() {
            s.temps = api.temps
            s.fans = api.fans
            s.active = api.active
            s.dryRun = api.dryRun
            s.serviceRunning = true
            if let e = api.configError { s.problem = tr("配置错误: ", "Config error: ") + e }
            else if let e = api.lastError { s.problem = tr("风扇写入失败: ", "Fan write failed: ") + e }
            else if !api.unknownSensors.isEmpty { s.problem = tr("未知传感器: ", "Unknown sensors: ") + api.unknownSensors.joined(separator: ", ") }
        } else {
            // Service down: read sensors ourselves so the menu bar still shows temperatures.
            s.temps = reader?.read().groups ?? [:]
            s.fans = fanController?.all() ?? []
            s.problem = tr("后台服务未运行，规则不会生效", "Background service not running; rules are not applied")
        }
        return s
    }
}
