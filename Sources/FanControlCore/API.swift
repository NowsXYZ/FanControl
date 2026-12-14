import Foundation

/// Where things live on disk.
public enum Paths {
    public static let dataDir = "/Library/Application Support/FanControl"
    public static let config = dataDir + "/config.json"
    public static let log = "/Library/Logs/FanControl.log"
}

// JSON types of the service's loopback API, shared by the service (encodes) and the app (decodes).

/// GET /api/status
public struct ServiceStatus: Codable {
    public var time: Double = 0
    /// Group values (cpu, gpu, ssd...) plus any raw sensor a rule or the chart uses.
    public var temps: [String: Double] = [:]
    public var fans: [FanInfo] = []
    /// Names of the rules currently driving the fans.
    public var active: [String] = []
    public var interval: Double = 10
    public var dryRun = false
    /// Fixed-speed mode, e.g. "60%"; nil when following rules.
    public var fixed: String?
    public var configError: String?
    public var lastError: String?
    public var unknownSensors: [String] = []
    /// Every raw sensor, for the sensor picker.
    public var sensors: [SensorReading] = []
    public var version = fanControlVersion

    public init() {}
}

/// GET /api/config
public struct ConfigView: Codable {
    public var config: Config
    public var writable: Bool

    public init(config: Config, writable: Bool) { self.config = config; self.writable = writable }
}

/// POST /api/config[?dryRun=1]
public struct SaveResult: Codable {
    public var ok: Bool
    public var error: String?
    public var unknownSensors: [String] = []
    /// Rules that would be active right away with the posted config.
    public var wouldTrigger: [String] = []

    public init(ok: Bool, error: String? = nil) { self.ok = ok; self.error = error }
}
