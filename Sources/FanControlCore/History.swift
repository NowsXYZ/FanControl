import Foundation

/// One point on the temperature chart.
public struct Sample: Codable, Equatable {
    /// Unix time, seconds.
    public let t: Double
    /// Group and rule-referenced sensor temperatures.
    public let temps: [String: Double]
    /// Actual RPM per fan.
    public let fans: [Double]
    /// Names of the rules active at this point.
    public let active: [String]

    public init(t: Double, temps: [String: Double], fans: [Double], active: [String]) {
        self.t = t; self.temps = temps; self.fans = fans; self.active = active
    }
}

/// In-memory ring of samples, mirrored to a JSON-lines file so the chart survives restarts.
public final class History {
    private var samples: [Sample] = []
    private let file: URL?
    private var retention: TimeInterval
    private var appendsSinceCompact = 0
    private let lock = NSLock()

    public init(file: URL?, retentionHours: Double) {
        self.file = file
        self.retention = retentionHours * 3600
        if let file, let text = try? String(contentsOf: file, encoding: .utf8) {
            let dec = JSONDecoder()
            samples = text.split(separator: "\n").compactMap { try? dec.decode(Sample.self, from: Data($0.utf8)) }
            trim()
            compact()
        }
    }

    public func setRetention(hours: Double) { lock.lock(); retention = hours * 3600; lock.unlock() }

    public func append(_ s: Sample) {
        lock.lock(); defer { lock.unlock() }
        samples.append(s)
        trim()
        guard let file, let line = try? JSONEncoder().encode(s) else { return }
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(line); h.write(Data("\n".utf8)); try? h.close()
        } else {
            try? (line + Data("\n".utf8)).write(to: file)
        }
        appendsSinceCompact += 1
        if appendsSinceCompact >= 360 { compact() }
    }

    public func since(_ t: Double) -> [Sample] {
        lock.lock(); defer { lock.unlock() }
        guard let i = samples.firstIndex(where: { $0.t >= t }) else { return [] }
        return Array(samples[i...])
    }

    public var last: Sample? { lock.lock(); defer { lock.unlock() }; return samples.last }

    private func trim() {
        let cutoff = Date().timeIntervalSince1970 - retention
        if let i = samples.firstIndex(where: { $0.t >= cutoff }) { if i > 0 { samples.removeFirst(i) } }
        else { samples.removeAll() }
    }

    /// Rewrite the file with only the retained samples.
    private func compact() {
        appendsSinceCompact = 0
        guard let file else { return }
        let enc = JSONEncoder()
        var data = Data()
        for s in samples { if let l = try? enc.encode(s) { data.append(l); data.append(0x0a) } }
        try? data.write(to: file, options: .atomic)
    }
}
