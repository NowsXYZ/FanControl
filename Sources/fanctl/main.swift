import FanControlCore
import Foundation

let version = fanControlVersion
let defaultConfig = "/Library/Application Support/FanControl/config.json"
let defaultDataDir = "/Library/Application Support/FanControl"

let usage = """
fanctl \(version) — Mac 温度监控与风扇规则控制

用法:
  fanctl sensors [--all] [--json]     显示 CPU/GPU/SSD 等温度（--all 列出全部原始传感器）
  fanctl fans [--json]                显示风扇状态
  fanctl set <rpm|N%> [--fan i]       手动设定风扇转速（需要 root）
  fanctl auto [--fan i]               交还给 macOS 自动控制（需要 root）
  fanctl check [--config path]        校验配置，并用当前温度试算规则
  fanctl run [--config path] [--data dir] [--dry-run] [--port n]
                                      运行控制循环 + 网页曲线（默认 http://127.0.0.1:9876）
  fanctl version

默认配置: \(defaultConfig)
"""

func fail(_ msg: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("fanctl: \(msg)\n".utf8))
    exit(code)
}

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { fail("\(name) needs a value") }
    let v = args[i + 1]
    args.removeSubrange(i...i + 1)
    return v
}

func printJSON<T: Encodable>(_ v: T) {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try! e.encode(v), as: UTF8.self))
}

func openSMC() -> SMC {
    do { return try SMC() } catch { fail("\(error)") }
}

func requireRoot() {
    if geteuid() != 0 { fail("this command changes fan speed and must run as root (sudo)") }
}

func fanIndices(_ fans: FanController) -> [Int] {
    if let s = option("--fan") {
        guard let i = Int(s), i >= 0, i < fans.count else { fail("no fan \(s) (this Mac has \(fans.count))") }
        return [i]
    }
    guard fans.count > 0 else { fail("this Mac has no fans") }
    return Array(0..<fans.count)
}

let cmd = args.isEmpty ? "help" : args.removeFirst()
switch cmd {
case "sensors":
    let all = flag("--all"), json = flag("--json")
    let snap = SensorReader(smc: openSMC()).read()
    if json {
        struct Out: Encodable { let groups: [String: Double]; let sensors: [SensorReading]? }
        printJSON(Out(groups: snap.groups, sensors: all ? snap.readings : nil))
    } else {
        for g in SensorReader.groupNames { if let v = snap.groups[g] { print(g.padding(toLength: 10, withPad: " ", startingAt: 0) + String(format: "%6.1f °C", v)) } }
        if snap.groups.isEmpty { print("(no temperature sensors found)") }
        if all {
            print("\n全部传感器 (\(snap.readings.count)):")
            for r in snap.readings { print("  " + r.id.padding(toLength: 28, withPad: " ", startingAt: 0) + String(format: "%6.1f", r.value)) }
        }
    }

case "fans":
    let json = flag("--json")
    let fans = FanController(smc: openSMC()).all()
    if json { printJSON(fans) }
    else if fans.isEmpty { print("this Mac has no fans") }
    else {
        for f in fans {
            print("fan \(f.index): \(Int(f.actual)) rpm (target \(Int(f.target)), range \(Int(f.min))–\(Int(f.max)), \(f.mode == 1 ? "manual" : "auto"))")
        }
    }

case "set":
    let smc = openSMC()
    let fans = FanController(smc: smc)
    let idx = fanIndices(fans)
    guard let spec = args.first else { fail("usage: fanctl set <rpm|N%> [--fan i]") }
    requireRoot()
    for i in idx {
        let rpm: Double?
        if spec.hasSuffix("%") { rpm = Double(spec.dropLast()).flatMap { fans.rpm(forPercent: $0, fan: i) } }
        else { rpm = Double(spec) }
        guard let rpm else { fail("bad speed \(spec)") }
        do { print("fan \(i) -> \(Int(try fans.setRPM(i, rpm))) rpm") } catch { fail("fan \(i): \(error)") }
    }
    print("提示: 手动转速会一直保持，用 `sudo fanctl auto` 交还给系统。")

case "auto":
    let fans = FanController(smc: openSMC())
    let idx = fanIndices(fans)
    requireRoot()
    for i in idx {
        do { try fans.setAuto(i); print("fan \(i) -> auto") } catch { fail("fan \(i): \(error)") }
    }

case "check":
    let path = option("--config") ?? defaultConfig
    let config: Config
    do { config = try Config.load(path) } catch { fail("\(error)") }
    let snap = SensorReader(smc: openSMC()).read()
    let values = snap.allValues
    print("配置 OK: \(path)")
    print("采样间隔 \(config.interval)s，空闲时: \(config.idle?.text ?? "auto (macOS 控制)")")
    let engine = RuleEngine(rules: config.rules)
    let active = Set(engine.step(values).map(\.name))
    for r in config.rules {
        let state = !r.enabled ? "已禁用" : active.contains(r.name) ? "会触发" : "不触发"
        print("  [\(state)] \(r.name): \(r.when.text) -> \(r.fan.text)")
    }
    let unknown = config.unknownSensors(in: values)
    if !unknown.isEmpty {
        print("警告: 以下传感器当前读不到，对应条件视为不成立: \(unknown.joined(separator: ", "))")
        print("      可用名称: \(SensorReader.groupNames.joined(separator: ", "))，或 `fanctl sensors --all` 中的 id")
        exit(2)
    }

case "run":
    let opts = Daemon.Options(
        configPath: option("--config") ?? defaultConfig,
        dataDir: option("--data") ?? (geteuid() == 0 ? defaultDataDir : nil),
        dryRun: flag("--dry-run"),
        portOverride: option("--port").map { s -> UInt16 in guard let p = UInt16(s) else { fail("bad port \(s)") }; return p }
    )
    do { try Daemon(opts).run() } catch { fail("\(error)") }

case "version", "--version", "-v":
    print(version)

case "help", "--help", "-h":
    print(usage)

default:
    fail("unknown command \(cmd)\n\n\(usage)")
}
