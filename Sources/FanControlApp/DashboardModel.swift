import FanControlCore
import Foundation
import SwiftUI

/// State behind the dashboard window. Polls only while the window is open; history is fetched once
/// per time range and then extended with one point per poll.
@MainActor
final class DashboardModel: ObservableObject {
    enum Connection { case connecting, connected, unavailable }

    @Published var connection: Connection = .connecting
    @Published var status: ServiceStatus?
    @Published var catalog = SensorCatalog([])
    @Published private(set) var history: [Sample] = []
    @Published var rangeMinutes: Int = 60 {
        didSet {
            UserDefaults.standard.set(rangeMinutes, forKey: "chartRangeMinutes")
            Task { await reloadHistory() }
        }
    }
    @Published var hidden: Set<String> {
        didSet { UserDefaults.standard.set(Array(hidden), forKey: "chartHidden") }
    }
    @Published var serviceConfig: ServiceConfig?

    private var timer: Timer?
    private var lastSampleTime: Double = 0

    init() {
        hidden = Set(UserDefaults.standard.stringArray(forKey: "chartHidden") ?? ["cpu_avg", "gpu_avg"])
        let r = UserDefaults.standard.integer(forKey: "chartRangeMinutes")
        if [10, 60, 360, 1440].contains(r) { rangeMinutes = r }
    }

    // MARK: polling

    func start() {
        guard timer == nil else { return }
        Task { await poll(initial: true) }
        schedule(interval: 10)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func schedule(interval: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: connection == .connected ? interval : 2, repeats: true) { [weak self] _ in
            Task { await self?.poll(initial: false) }
        }
    }

    private func poll(initial: Bool) async {
        do {
            let s = try await ServiceAPI.status()
            let wasConnected = connection == .connected
            status = s
            catalog = SensorCatalog(s.sensors)
            connection = .connected
            if !wasConnected || initial {
                schedule(interval: s.interval)
                await reloadHistory()
                await loadConfig()
            } else if s.time > lastSampleTime {
                append(Sample(t: s.time, temps: s.temps, fans: s.fans.map(\.actual), active: s.active))
            }
        } catch {
            if connection != .unavailable {
                connection = .unavailable
                schedule(interval: 2)
            }
        }
    }

    func reloadHistory() async {
        guard let h = try? await ServiceAPI.history(minutes: rangeMinutes) else { return }
        history = h
        lastSampleTime = h.last?.t ?? 0
    }

    private func append(_ s: Sample) {
        history.append(s)
        lastSampleTime = s.t
        let cutoff = Date().timeIntervalSince1970 - Double(rangeMinutes * 60)
        if let first = history.first, first.t < cutoff {
            history.removeFirst(history.firstIndex { $0.t >= cutoff } ?? 0)
        }
    }

    func loadConfig() async {
        if let c = try? await ServiceAPI.config() { serviceConfig = c }
    }

    // MARK: series

    /// Every series that can be shown: groups with data, chart-only raw sensors, and the fan.
    var seriesKeys: [String] {
        var keys = Set<String>()
        for s in history.suffix(1) { keys.formUnion(s.temps.keys) }
        if let s = status { keys.formUnion(s.temps.keys) }
        let groups = SensorGroup.all.filter(keys.contains)
        let raw = keys.subtracting(SensorGroup.all).sorted { catalog.name($0) < catalog.name($1) }
        return groups + raw + ((status?.fans.isEmpty ?? true) ? [] : ["fan"])
    }

    var chartSensors: [String] { serviceConfig?.config.chartSensors ?? [] }

    func toggle(_ key: String) {
        if hidden.contains(key) { hidden.remove(key) } else { hidden.insert(key) }
    }

    func showOnly(_ key: String) { hidden = Set(seriesKeys.filter { $0 != key }) }

    /// Add or remove a raw sensor from the recorded chart series (stored in the service config).
    func setChartSensor(_ id: String, on: Bool) async {
        await loadConfig()
        guard var cfg = serviceConfig?.config else { return }
        var list = cfg.chartSensors.filter { $0 != id }
        if on { list.append(id); hidden.remove(id) }
        cfg.chartSensors = list
        let r = await ServiceAPI.save(cfg, dryRun: false)
        if r.ok {
            await loadConfig()
            await reloadHistory()
            if let s = try? await ServiceAPI.status() { status = s }
        }
    }

    // MARK: chart data

    struct Point: Identifiable {
        let series: String
        let date: Date
        let value: Double
        var id: String { "\(series)-\(date.timeIntervalSince1970)" }
    }

    /// Down-sampled points: at most `buckets` per series, keeping each bucket's maximum
    /// so short temperature spikes stay visible.
    func points(buckets: Int = 720) -> (temps: [Point], fan: [Point], active: [ClosedRange<Date>]) {
        guard let first = history.first, let last = history.last else { return ([], [], []) }
        let span = max(last.t - first.t, 1)
        let width = max(span / Double(buckets), status?.interval ?? 10)
        var temps: [Point] = []
        var fan: [Point] = []
        let shown = seriesKeys.filter { !hidden.contains($0) && $0 != "fan" }
        let showFan = !hidden.contains("fan")

        var bucketStart = first.t
        var maxima: [String: Double] = [:]
        var fanMax: Double?
        var activeRanges: [ClosedRange<Date>] = []
        var activeStart: Double?
        var prevT = first.t
        let gap = (status?.interval ?? 10) * 3

        func flush(at t: Double) {
            let d = Date(timeIntervalSince1970: t)
            for (k, v) in maxima { temps.append(Point(series: k, date: d, value: v)) }
            if let f = fanMax { fan.append(Point(series: "fan", date: d, value: f)) }
            maxima.removeAll(); fanMax = nil
        }

        for s in history {
            if s.t - prevT > gap { flush(at: prevT) ; bucketStart = s.t }   // keep gaps as gaps
            else if s.t - bucketStart >= width { flush(at: bucketStart + width / 2); bucketStart = s.t }
            for k in shown { if let v = s.temps[k] { maxima[k] = max(maxima[k] ?? v, v) } }
            if showFan, let f = s.fans.max() { fanMax = max(fanMax ?? f, f) }
            if !s.active.isEmpty { activeStart = activeStart ?? s.t }
            else if let a = activeStart { activeRanges.append(Date(timeIntervalSince1970: a)...Date(timeIntervalSince1970: s.t)); activeStart = nil }
            prevT = s.t
        }
        flush(at: prevT)
        if let a = activeStart { activeRanges.append(Date(timeIntervalSince1970: a)...Date(timeIntervalSince1970: prevT)) }
        return (temps, fan, activeRanges)
    }

    /// Nearest raw sample to a date, for the hover read-out.
    func sample(near date: Date) -> Sample? {
        let t = date.timeIntervalSince1970
        guard !history.isEmpty else { return nil }
        var lo = 0, hi = history.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if history[mid].t < t { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(history[lo - 1].t - t) < abs(history[lo].t - t) { return history[lo - 1] }
        return history[lo]
    }
}

/// Vivid series colours (shared by the chart, legend and tiles).
enum SeriesColor {
    static func color(_ key: String) -> Color {
        switch key {
        case "cpu": return Color(red: 1.0, green: 0.12, blue: 0.12)
        case "cpu_avg": return Color(red: 1.0, green: 0.54, blue: 0.0)
        case "gpu": return Color(red: 0.13, green: 0.62, blue: 1.0)   // bright sky blue #219EFF
        case "gpu_avg": return Color(red: 0.36, green: 0.85, blue: 1.0)
        case "ssd": return Color(red: 0.0, green: 0.78, blue: 0.33)
        case "battery": return Color(red: 0.67, green: 0.0, blue: 1.0)
        case "fan": return Color(red: 1.0, green: 0.0, blue: 0.56)
        default:
            let palette: [Color] = [
                Color(red: 1.0, green: 0.43, blue: 0.0), Color(red: 0.0, green: 0.85, blue: 0.95),
                Color(red: 1.0, green: 0.0, blue: 0.78), Color(red: 0.42, green: 0.0, blue: 1.0),
                Color(red: 0.39, green: 0.87, blue: 0.09), Color(red: 1.0, green: 0.78, blue: 0.0),
                Color(red: 0.0, green: 0.57, blue: 1.0), Color(red: 1.0, green: 0.09, blue: 0.27),
            ]
            var h: UInt32 = 0
            for u in key.unicodeScalars { h = h &* 31 &+ u.value }
            return palette[Int(h % UInt32(palette.count))]
        }
    }
}
