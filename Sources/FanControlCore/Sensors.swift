import Foundation

/// A single temperature reading from one hardware sensor.
public struct SensorReading: Codable, Equatable {
    public let id: String      // "smc:Tp01" or "hid:NAND CH0 temp"
    public let value: Double
}

/// One sampling of all sensors, plus derived group values (cpu, gpu, ssd, ...).
public struct SensorSnapshot {
    public let readings: [SensorReading]
    /// Group name -> value. Groups: cpu, cpu_avg, gpu, gpu_avg, ssd, battery.
    public let groups: [String: Double]

    /// Value for a group name ("cpu") or a raw sensor id ("smc:Tp01", "hid:NAND CH0 temp").
    public func value(_ name: String) -> Double? {
        if let g = groups[name] { return g }
        return readings.first { $0.id == name }?.value
    }

    /// All names usable in rules, with their current values.
    public var allValues: [String: Double] {
        var d = groups
        for r in readings { d[r.id] = r.value }
        return d
    }
}

/// Reads temperatures from SMC and the HID event system and groups them.
public final class SensorReader {
    public static let groupNames = ["cpu", "cpu_avg", "gpu", "gpu_avg", "ssd", "battery"]

    private let smc: SMC
    private let hid: HIDSensors?
    private let smcKeys: [String]

    public init(smc: SMC) {
        self.smc = smc
        self.hid = HIDSensors()
        // Discover temperature keys once; the key list is large and static.
        self.smcKeys = smc.allKeys().filter { key in
            guard key.hasPrefix("T"), let v = try? smc.read(key) else { return false }
            return ["flt ", "sp78", "fpe2"].contains(v.type)
        }
    }

    static func valid(_ v: Double) -> Bool { v > 5 && v < 130 }

    /// Group membership of a raw sensor id; nil if it belongs to no group.
    static func group(of id: String) -> String? {
        if id.hasPrefix("smc:") {
            let k = String(id.dropFirst(4))
            // Apple Silicon: Tp* P-cores, Te* E-cores, TC* CPU misc. Intel: TC0P/TC0D/TCxC.
            if k.hasPrefix("Tp") || k.hasPrefix("Te") || k.hasPrefix("TC") { return "cpu" }
            if k.hasPrefix("Tg") || k.hasPrefix("TG") { return "gpu" }
            if k.hasPrefix("TB") && k.hasSuffix("T") { return "battery" }
            return nil
        }
        if id.hasPrefix("hid:") {
            let n = id.dropFirst(4).lowercased()
            if n.contains("nand") || n.contains("ssd") { return "ssd" }
            if n.contains("battery") { return "battery" }
        }
        return nil
    }

    public func read() -> SensorSnapshot {
        var readings: [SensorReading] = []
        for k in smcKeys {
            if let v = smc.readDouble(k), Self.valid(v) { readings.append(.init(id: "smc:\(k)", value: v)) }
        }
        for (name, v) in hid?.read() ?? [:] where Self.valid(v) {
            readings.append(.init(id: "hid:\(name)", value: v))
        }
        readings.sort { $0.id < $1.id }

        var buckets: [String: [Double]] = [:]
        for r in readings { if let g = Self.group(of: r.id) { buckets[g, default: []].append(r.value) } }
        // Intel / older models: fall back to SMC TH0* (drive proximity) when no NAND sensor exists.
        if buckets["ssd"] == nil {
            let th = readings.filter { $0.id.hasPrefix("smc:TH0") }.map(\.value)
            if !th.isEmpty { buckets["ssd"] = th }
        }

        var groups: [String: Double] = [:]
        for (g, vs) in buckets where !vs.isEmpty {
            groups[g] = vs.max()!
            if g == "cpu" || g == "gpu" { groups["\(g)_avg"] = vs.reduce(0, +) / Double(vs.count) }
        }
        return SensorSnapshot(readings: readings, groups: groups.mapValues { ($0 * 10).rounded() / 10 })
    }
}
