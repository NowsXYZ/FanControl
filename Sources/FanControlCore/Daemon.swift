import Foundation

public func log(_ msg: String) {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    FileHandle.standardError.write(Data("\(f.string(from: Date())) \(msg)\n".utf8))
}

/// The control loop: sample sensors every `interval`, evaluate rules, drive fans, record history,
/// and serve the JSON API the app reads. Hands fans back to macOS on exit.
public final class Daemon {
    public struct Options {
        public var configPath: String
        public var dataDir: String?
        public var dryRun: Bool
        public var portOverride: UInt16?
        public init(configPath: String, dataDir: String?, dryRun: Bool, portOverride: UInt16? = nil) {
            self.configPath = configPath; self.dataDir = dataDir; self.dryRun = dryRun; self.portOverride = portOverride
        }
    }

    private let opts: Options
    private let smc: SMC
    private let reader: SensorReader
    private let fans: FanController
    private var config: Config
    private let engine: RuleEngine
    private let history: History
    private var web: WebServer?
    private var timer: DispatchSourceTimer?
    private var signals: [DispatchSourceSignal] = []
    private let queue = DispatchQueue(label: "fancontrol.control")
    private var configMTime: Date?

    /// What we last told each fan: rpm, or nil = auto. Absent = unknown (first tick).
    private var applied: [Int: Double?] = [:]
    private var tookControl = false
    private var lastLoggedError: String?
    /// Stamp of our executable at launch; when an app update replaces it we exit and launchd
    /// (KeepAlive) starts the new binary.
    private let binaryStamp = DaemonSetup.fileStamp(DaemonSetup.executableURL)

    private let statusLock = NSLock()
    private var status = ServiceStatus()

    public init(_ opts: Options) throws {
        self.opts = opts
        if !opts.dryRun { DaemonSetup.prepare(configPath: opts.configPath) }
        smc = try SMC()
        reader = SensorReader(smc: smc)
        fans = FanController(smc: smc)
        config = try Config.load(opts.configPath)
        configMTime = Self.mtime(opts.configPath)
        engine = RuleEngine(rules: config.rules)
        var historyFile: URL?
        if let dir = opts.dataDir {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            historyFile = URL(fileURLWithPath: dir).appendingPathComponent("history.jsonl")
        }
        history = History(file: historyFile, retentionHours: config.historyHours)
    }

    static func mtime(_ p: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date
    }

    public func run() -> Never {
        log("fanctl \(fanControlVersion) daemon: \(fans.count) fan(s), interval \(config.interval)s, \(engine.rules.count) rule(s)\(opts.dryRun ? ", DRY RUN" : "")")
        if !opts.dryRun && geteuid() != 0 { log("warning: not running as root, fan writes will fail (use --dry-run to only monitor)") }
        for r in engine.rules { log("rule \"\(r.name)\": \(r.when.text) -> \(r.fan.text)") }

        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: queue)
            s.setEventHandler { [weak self] in
                if sig == SIGHUP { self?.reloadConfig(force: true) } else { self?.shutdown(sig) }
            }
            s.resume()
            signals.append(s)
        }

        startWeb()
        scheduleTimer()
        dispatchMain()
    }

    private func scheduleTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: config.interval, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func startWeb() {
        guard config.web.enabled else { return }
        let host = config.web.host, port = opts.portOverride ?? config.web.port
        do {
            let w = try WebServer(host: host, port: port) { [weak self] req in
                self?.handle(req) ?? .text("gone", status: 500)
            }
            w.start { state in log("api \(state): http://\(host == "0.0.0.0" ? "localhost" : host):\(port)/") }
            web = w
        } catch {
            log("api disabled: \(error)")
        }
    }

    // MARK: control loop

    private func reloadConfig(force: Bool = false) {
        let m = Self.mtime(opts.configPath)
        guard force || m != configMTime else { return }
        configMTime = m
        do {
            let new = try Config.load(opts.configPath)
            let intervalChanged = new.interval != config.interval
            config = new
            engine.update(rules: new.rules)
            history.setRetention(hours: new.historyHours)
            setStatus { $0.configError = nil }
            log("config reloaded: \(engine.rules.count) rule(s)")
            if intervalChanged { scheduleTimer() }
        } catch {
            log("config reload failed, keeping previous config: \(error)")
            setStatus { $0.configError = "\(error)" }
        }
    }

    private func tick() {
        if let stamp = binaryStamp, let now = DaemonSetup.fileStamp(DaemonSetup.executableURL), now != stamp {
            log("executable was updated, restarting into the new version")
            shutdown(SIGTERM)
        }
        reloadConfig()
        let snap = reader.read()
        let values = snap.allValues
        let wasActive = engine.active
        // Fixed-speed mode pauses the rules (they restart from "off" when it is turned off).
        let active = config.fixed == nil ? engine.step(values) : { engine.reset(); return [] }()
        let nowActive = engine.active
        for n in nowActive.subtracting(wasActive) { log("rule ON: \(n)  \(summary(values))") }
        for n in wasActive.subtracting(nowActive) { log("rule OFF: \(n)  \(summary(values))") }

        var desired: [Int: Double?] = [:]
        if snap.groups.isEmpty {
            // Fail-safe: without sensor data, leave cooling to macOS.
            for i in 0..<fans.count { desired[i] = .some(nil) }
        } else if let fixed = config.fixed {
            for i in 0..<fans.count { desired[i] = Self.rpm(fixed, fan: i, fans) }
        } else {
            let demand = RuleEngine.targets(for: active, fanCount: fans.count) { [fans] t, i in Self.rpm(t, fan: i, fans) }
            for i in 0..<fans.count {
                if let r = demand[i] { desired[i] = r }
                else if let idle = config.idle { desired[i] = Self.rpm(idle, fan: i, fans) }
                else { desired[i] = .some(nil) }
            }
        }
        apply(desired)

        let fanInfo = fans.all()
        var temps = snap.groups
        for s in config.rules.flatMap(\.when.sensors) + config.chartSensors { if let v = values[s] { temps[s] = v } }
        history.append(Sample(t: Date().timeIntervalSince1970, temps: temps, fans: fanInfo.map(\.actual), active: active.map(\.name)))

        let unknown = config.unknownSensors(in: values)
        setStatus {
            $0.time = Date().timeIntervalSince1970
            $0.temps = temps
            $0.fans = fanInfo
            $0.active = active.map(\.name)
            $0.interval = config.interval
            $0.fixed = config.fixed?.text
            $0.dryRun = opts.dryRun
            $0.unknownSensors = unknown
            $0.sensors = snap.readings
        }
    }

    static func rpm(_ t: FanTarget, fan i: Int, _ fans: FanController) -> Double? {
        switch t {
        case let .rpm(r): return r
        case let .percent(p): return fans.rpm(forPercent: p, fan: i)
        }
    }

    private func summary(_ v: [String: Double]) -> String {
        ["cpu", "gpu", "ssd"].compactMap { k in v[k].map { "\(k)=\(String(format: "%.1f", $0))" } }.joined(separator: " ")
    }

    private func apply(_ desired: [Int: Double?]) {
        guard !opts.dryRun else { applied = desired; return }
        for (i, want) in desired.sorted(by: { $0.key < $1.key }) {
            let info = fans.info(i)
            do {
                if let rpm = want {
                    // Re-apply if the target changed or something else (macOS, another tool) took the fan back.
                    let drifted = info.map { $0.mode != 1 || abs($0.target - rpm) > 50 } ?? true
                    if applied[i] != .some(rpm) || drifted {
                        let set = try fans.setRPM(i, rpm)
                        if applied[i] != .some(rpm) { log("fan \(i) -> \(Int(set)) rpm") }
                        tookControl = true
                    }
                } else if applied[i] == nil || applied[i]! != nil {
                    try fans.setAuto(i)
                    log("fan \(i) -> auto")
                }
                applied[i] = want
                setStatus { $0.lastError = nil }
                lastLoggedError = nil
            } catch {
                let msg = "fan \(i): \(error)"
                if msg != lastLoggedError { log("error: \(msg)"); lastLoggedError = msg }
                setStatus { $0.lastError = msg }
            }
        }
    }

    private func shutdown(_ sig: Int32) {
        log("received signal \(sig), \(opts.dryRun ? "exiting" : "returning fans to automatic control")")
        timer?.cancel()
        web?.stop()
        if !opts.dryRun, tookControl || applied.values.contains(where: { $0 != nil }) {
            do { try fans.setAllAuto() } catch { log("error restoring auto: \(error)") }
        }
        exit(0)
    }

    // MARK: web

    private func setStatus(_ f: (inout ServiceStatus) -> Void) { statusLock.lock(); f(&status); statusLock.unlock() }

    private func handle(_ req: WebServer.Request) -> WebServer.Response {
        switch (req.method, req.path) {
        case ("GET", "/api/status"):
            statusLock.lock(); let s = status; statusLock.unlock()
            return .json(s)
        case ("GET", "/api/history"):
            let minutes = Double(req.query["minutes"] ?? "") ?? 60
            return .json(history.since(Date().timeIntervalSince1970 - minutes * 60))
        case ("GET", "/api/config"):
            return queue.sync {
                .json(ConfigView(config: config, writable: FileManager.default.isWritableFile(atPath: opts.configPath)))
            }
        case ("POST", "/api/config"):
            return saveConfig(req.body, dryRun: req.query["dryRun"] == "1")
        default:
            return .text("not found", status: 404)
        }
    }

    /// Validate (and unless dryRun, write + apply) a config posted by the dashboard.
    private func saveConfig(_ body: Data, dryRun: Bool) -> WebServer.Response {
        var new: Config
        do { new = try Config.decode(body) } catch {
            return .json(SaveResult(ok: false, error: (error as? ConfigError)?.detail ?? "\(error)"), status: 422)
        }
        return queue.sync {
            new.web = config.web // the page cannot move the server it is talking to
            statusLock.lock(); let values = Dictionary(uniqueKeysWithValues: status.sensors.map { ($0.id, $0.value) })
                .merging(status.temps) { a, _ in a }; statusLock.unlock()
            var result = SaveResult(ok: true)
            result.unknownSensors = new.unknownSensors(in: values)
            result.wouldTrigger = RuleEngine(rules: new.rules).step(values).map(\.name)
            guard !dryRun else { return .json(result) }
            do {
                let url = URL(fileURLWithPath: opts.configPath)
                try new.encoded().write(to: url, options: .atomic)
                if geteuid() == 0 { chown(opts.configPath, 0, 80); chmod(opts.configPath, 0o664) }
                log("config saved from dashboard: \(new.rules.count) rule(s)")
                reloadConfig(force: true)
                return .json(result)
            } catch {
                result.ok = false
                result.error = "write \(opts.configPath): \(error.localizedDescription)"
                return .json(result, status: 500)
            }
        }
    }

}
