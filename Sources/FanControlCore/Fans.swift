import Foundation

public struct FanInfo: Codable, Equatable {
    public let index: Int
    public let actual: Double
    public let target: Double
    public let min: Double
    public let max: Double
    /// SMC F{n}Md: 0 = system controlled, 1 = manual.
    public let mode: Int
}

/// Reads fan state and sets fan speed through the SMC. Setting requires root.
public final class FanController {
    private let smc: SMC
    public let count: Int
    /// Some Apple Silicon generations (M1–M3) need `Ftst=1` before manual mode sticks.
    private let hasTestKey: Bool

    public init(smc: SMC) {
        self.smc = smc
        self.count = Int(smc.readDouble("FNum") ?? 0)
        self.hasTestKey = (try? smc.read("Ftst")) != nil
    }

    public func info(_ i: Int) -> FanInfo? {
        guard let actual = smc.readDouble("F\(i)Ac") else { return nil }
        return FanInfo(
            index: i,
            actual: actual.rounded(),
            target: (smc.readDouble("F\(i)Tg") ?? 0).rounded(),
            min: smc.readDouble("F\(i)Mn") ?? 0,
            max: smc.readDouble("F\(i)Mx") ?? 0,
            mode: Int(smc.readDouble("F\(i)Md") ?? 0)
        )
    }

    public func all() -> [FanInfo] { (0..<count).compactMap(info) }

    /// Force fan `i` to `rpm` (clamped to the fan's min...max).
    @discardableResult
    public func setRPM(_ i: Int, _ rpm: Double) throws -> Double {
        guard let f = info(i) else { throw SMC.SMCError.keyNotFound("F\(i)Ac") }
        let target = Swift.min(Swift.max(rpm, f.min), f.max).rounded()
        if f.mode != 1 {
            do {
                try smc.write("F\(i)Md", value: 1)
            } catch where hasTestKey {
                try smc.write("Ftst", value: 1)
                Thread.sleep(forTimeInterval: 0.5)
                try smc.write("F\(i)Md", value: 1)
            }
        }
        try smc.write("F\(i)Tg", value: target)
        return target
    }

    /// Convert a percentage of the fan's min...max range into RPM.
    public func rpm(forPercent p: Double, fan i: Int) -> Double? {
        guard let f = info(i) else { return nil }
        let clamped = Swift.min(Swift.max(p, 0), 100)
        return f.min + (f.max - f.min) * clamped / 100
    }

    /// Hand fan `i` back to the system's automatic control.
    public func setAuto(_ i: Int) throws {
        try smc.write("F\(i)Md", value: 0)
        if hasTestKey, all().allSatisfy({ $0.mode == 0 }) {
            try? smc.write("Ftst", value: 0)
        }
    }

    public func setAllAuto() throws {
        for i in 0..<count { try setAuto(i) }
    }
}
