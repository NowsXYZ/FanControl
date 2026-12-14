import Foundation

// MARK: - Config model

/// A condition tree. JSON forms:
///   {"sensor": "cpu", "above": 80, "until": 65}
///   {"any": [ ...conditions ]}   (OR)
///   {"all": [ ...conditions ]}   (AND)
///
/// A rule turns on when its tree is true using each leaf's `above` threshold, and stays on
/// while the same tree is still true using each leaf's `until` threshold (hysteresis).
public indirect enum Condition: Codable, Equatable {
    case leaf(sensor: String, above: Double, until: Double)
    case any([Condition])
    case all([Condition])

    enum Keys: String, CodingKey { case sensor, above, until, any, all }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let xs = try c.decodeIfPresent([Condition].self, forKey: .any) {
            guard !xs.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .any, in: c, debugDescription: "\"any\" must not be empty") }
            self = .any(xs)
        } else if let xs = try c.decodeIfPresent([Condition].self, forKey: .all) {
            guard !xs.isEmpty else { throw DecodingError.dataCorruptedError(forKey: .all, in: c, debugDescription: "\"all\" must not be empty") }
            self = .all(xs)
        } else {
            let sensor = try c.decode(String.self, forKey: .sensor)
            let above = try c.decode(Double.self, forKey: .above)
            let until = try c.decodeIfPresent(Double.self, forKey: .until) ?? above
            guard until <= above else {
                throw DecodingError.dataCorruptedError(forKey: .until, in: c, debugDescription: "\(sensor): \"until\" (\(until)) must be <= \"above\" (\(above))")
            }
            self = .leaf(sensor: sensor, above: above, until: until)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .leaf(s, a, u): try c.encode(s, forKey: .sensor); try c.encode(a, forKey: .above); try c.encode(u, forKey: .until)
        case let .any(xs): try c.encode(xs, forKey: .any)
        case let .all(xs): try c.encode(xs, forKey: .all)
        }
    }

    /// Evaluate against sensor values. `holding` selects the `until` thresholds.
    /// A leaf whose sensor has no value is false.
    public func evaluate(_ values: [String: Double], holding: Bool) -> Bool {
        switch self {
        case let .leaf(s, above, until):
            guard let v = values[s] else { return false }
            return v > (holding ? until : above)
        case let .any(xs): return xs.contains { $0.evaluate(values, holding: holding) }
        case let .all(xs): return xs.allSatisfy { $0.evaluate(values, holding: holding) }
        }
    }

    public var sensors: Set<String> {
        switch self {
        case let .leaf(s, _, _): return [s]
        case let .any(xs), let .all(xs): return xs.reduce(into: []) { $0.formUnion($1.sensors) }
        }
    }

    /// Human readable form, e.g. "(cpu > 80 [65] OR gpu > 75 [60])".
    public var text: String {
        switch self {
        case let .leaf(s, a, u): return a == u ? "\(s) > \(fmt(a))" : "\(s) > \(fmt(a)) (until \(fmt(u)))"
        case let .any(xs): return "(" + xs.map(\.text).joined(separator: " OR ") + ")"
        case let .all(xs): return "(" + xs.map(\.text).joined(separator: " AND ") + ")"
        }
    }
}

private func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }

/// Fan speed: {"rpm": 3000} or {"percent": 60} (percent of the fan's min..max range).
public enum FanTarget: Codable, Equatable {
    case rpm(Double)
    case percent(Double)

    enum Keys: String, CodingKey { case rpm, percent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let r = try c.decodeIfPresent(Double.self, forKey: .rpm) { self = .rpm(r) }
        else if let p = try c.decodeIfPresent(Double.self, forKey: .percent) {
            guard (0...100).contains(p) else { throw DecodingError.dataCorruptedError(forKey: .percent, in: c, debugDescription: "percent must be 0...100") }
            self = .percent(p)
        } else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "fan target needs \"rpm\" or \"percent\""))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .rpm(r): try c.encode(r, forKey: .rpm)
        case let .percent(p): try c.encode(p, forKey: .percent)
        }
    }

    public var text: String {
        switch self { case let .rpm(r): return "\(Int(r)) rpm"; case let .percent(p): return "\(fmt(p))%" }
    }
}

public struct Rule: Codable, Equatable {
    public var name: String
    public var enabled: Bool
    public var when: Condition
    public var fan: FanTarget
    /// Fan indices this rule drives; nil = all fans.
    public var fans: [Int]?

    enum Keys: String, CodingKey { case name, enabled, when, fan, fans }
    public init(name: String, enabled: Bool = true, when: Condition, fan: FanTarget, fans: [Int]? = nil) {
        self.name = name; self.enabled = enabled; self.when = when; self.fan = fan; self.fans = fans
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        when = try c.decode(Condition.self, forKey: .when)
        fan = try c.decode(FanTarget.self, forKey: .fan)
        fans = try c.decodeIfPresent([Int].self, forKey: .fans)
    }
}

public struct WebConfig: Codable, Equatable {
    public var enabled: Bool = true
    public var host: String = "127.0.0.1"
    public var port: UInt16 = 9876
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? "127.0.0.1"
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? 9876
    }
}

public struct Config: Codable, Equatable {
    /// Sampling / control interval in seconds.
    public var interval: Double = 10
    /// How many hours of samples to keep for the chart.
    public var historyHours: Double = 24
    /// Fan speed when no rule is active: nil = hand back to macOS ("auto").
    public var idle: FanTarget?
    /// Fixed-speed mode: when set, rules are paused and every fan runs at this speed.
    public var fixed: FanTarget?
    public var web = WebConfig()
    /// Extra raw sensor ids (e.g. "smc:Tp01") recorded for the chart, besides the groups.
    public var chartSensors: [String] = []
    public var rules: [Rule] = []

    enum Keys: String, CodingKey { case interval, historyHours, idle, fixed, web, chartSensors, rules }
    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        interval = try c.decodeIfPresent(Double.self, forKey: .interval) ?? 10
        historyHours = try c.decodeIfPresent(Double.self, forKey: .historyHours) ?? 24
        if (try? c.decode(String.self, forKey: .idle)) == "auto" { idle = nil }
        else { idle = try c.decodeIfPresent(FanTarget.self, forKey: .idle) }
        fixed = try c.decodeIfPresent(FanTarget.self, forKey: .fixed)
        web = try c.decodeIfPresent(WebConfig.self, forKey: .web) ?? WebConfig()
        chartSensors = try c.decodeIfPresent([String].self, forKey: .chartSensors) ?? []
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        if let blank = rules.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }) {
            throw DecodingError.dataCorruptedError(forKey: .rules, in: c, debugDescription: "rule #\(blank + 1) needs a name")
        }
        guard interval >= 1 else { throw DecodingError.dataCorruptedError(forKey: .interval, in: c, debugDescription: "interval must be >= 1") }
        let names = rules.map(\.name)
        if let dup = names.first(where: { n in names.filter { $0 == n }.count > 1 }) {
            throw DecodingError.dataCorruptedError(forKey: .rules, in: c, debugDescription: "duplicate rule name \"\(dup)\"")
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(interval, forKey: .interval)
        try c.encode(historyHours, forKey: .historyHours)
        if let idle { try c.encode(idle, forKey: .idle) } else { try c.encode("auto", forKey: .idle) }
        if let fixed { try c.encode(fixed, forKey: .fixed) }
        try c.encode(web, forKey: .web)
        if !chartSensors.isEmpty { try c.encode(chartSensors, forKey: .chartSensors) }
        try c.encode(rules, forKey: .rules)
    }

    public static func load(_ path: String) throws -> Config {
        try decode(Data(contentsOf: URL(fileURLWithPath: path)), path: path)
    }

    public static func decode(_ data: Data, path: String = "request") throws -> Config {
        do { return try JSONDecoder().decode(Config.self, from: data) }
        catch let e as DecodingError { throw ConfigError(path: path, detail: e.readable) }
        catch { throw ConfigError(path: path, detail: "invalid JSON: \(error.localizedDescription)") }
    }

    /// Pretty JSON as written to disk (keys in a human-friendly order, UTF-8 unescaped).
    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        // Sorted keys: JSONEncoder does not keep declaration order, and a stable order keeps diffs readable.
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var d = try enc.encode(self)
        d.append(0x0a)
        return d
    }

    /// Sensor names referenced by enabled rules that are missing from `values`.
    public func unknownSensors(in values: [String: Double]) -> [String] {
        rules.filter(\.enabled).flatMap(\.when.sensors).filter { values[$0] == nil }.uniqued()
    }
}

public struct ConfigError: Error, CustomStringConvertible {
    public let path: String
    public let detail: String
    public var description: String { "config \(path): \(detail)" }
}

extension DecodingError {
    var readable: String {
        func path(_ c: DecodingError.Context) -> String {
            let p = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return p.isEmpty ? "" : "\(p): "
        }
        switch self {
        case let .dataCorrupted(c): return path(c) + c.debugDescription
        case let .keyNotFound(k, c): return path(c) + "missing \"\(k.stringValue)\""
        case let .typeMismatch(_, c), let .valueNotFound(_, c): return path(c) + c.debugDescription
        @unknown default: return "\(self)"
        }
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

// MARK: - Engine

/// Stateful evaluation of rules with hysteresis.
public final class RuleEngine {
    public private(set) var rules: [Rule]
    public private(set) var active: Set<String> = []

    public init(rules: [Rule]) { self.rules = rules.filter(\.enabled) }

    /// Replace rules, keeping the active state of rules that still exist.
    /// Turn every rule off (used while fixed-speed mode pauses the rules).
    public func reset() { active.removeAll() }

    public func update(rules: [Rule]) {
        self.rules = rules.filter(\.enabled)
        active.formIntersection(self.rules.map(\.name))
    }

    /// Advance one step. Returns the rules that are active after this step, in config order.
    @discardableResult
    public func step(_ values: [String: Double]) -> [Rule] {
        for r in rules {
            let on = active.contains(r.name)
            if r.when.evaluate(values, holding: on) { active.insert(r.name) } else { active.remove(r.name) }
        }
        return rules.filter { active.contains($0.name) }
    }

    /// Per-fan RPM demanded by the active rules (highest wins). Fans absent from the result go idle.
    public static func targets(for activeRules: [Rule], fanCount: Int, toRPM: (FanTarget, Int) -> Double?) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for r in activeRules {
            for i in r.fans ?? Array(0..<fanCount) where i < fanCount {
                if let rpm = toRPM(r.fan, i) { out[i] = max(out[i] ?? 0, rpm) }
            }
        }
        return out
    }
}
