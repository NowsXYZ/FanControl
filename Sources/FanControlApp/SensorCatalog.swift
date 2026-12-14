import FanControlCore
import Foundation

/// Human-readable names for raw sensor ids ("smc:Tp0D" -> "CPU 性能核 4"), grouped by where they sit.
/// Apple does not document the keys; the grouping follows the well-known prefixes.
enum SensorCategory: Int, CaseIterable, Identifiable {
    case pCore, eCore, cpuOther, gpu, ssd, memory, die, periphery, power, board, wireless, ambient, battery, other

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .pCore: return tr("CPU 性能核", "CPU performance core")
        case .eCore: return tr("CPU 能效核", "CPU efficiency core")
        case .cpuOther: return tr("CPU 其它", "CPU other")
        case .gpu: return "GPU"
        case .ssd: return tr("SSD / 存储", "SSD / storage")
        case .memory: return tr("内存", "Memory")
        case .die: return tr("芯片内部", "Chip die")
        case .periphery: return tr("芯片周边", "Chip periphery")
        case .power: return tr("供电", "Power")
        case .board: return tr("机身", "Enclosure")
        case .wireless: return tr("无线网卡", "Wireless")
        case .ambient: return tr("进气 / 环境", "Intake / ambient")
        case .battery: return tr("电池", "Battery")
        case .other: return tr("其它", "Other")
        }
    }

    /// Short prefix used in item names ("性能核 3").
    var itemPrefix: String {
        switch self {
        case .pCore: return tr("性能核", "P-core")
        case .eCore: return tr("能效核", "E-core")
        case .cpuOther: return "CPU"
        case .gpu: return "GPU"
        case .ssd: return "SSD"
        case .memory: return tr("内存", "Memory")
        case .die: return tr("芯片内部", "Die")
        case .periphery: return tr("芯片周边", "Periphery")
        case .power: return tr("供电", "Power")
        case .board: return tr("机身", "Enclosure")
        case .wireless: return tr("无线网卡", "Wireless")
        case .ambient: return tr("进气", "Intake")
        case .battery: return tr("电池", "Battery")
        case .other: return tr("其它", "Other")
        }
    }

    static func of(_ id: String) -> SensorCategory? {
        if id.hasPrefix("hid:") {
            let n = id.dropFirst(4).lowercased()
            if n.contains("tcal") { return nil } // calibration reference, constant
            if n.contains("nand") || n.contains("ssd") { return .ssd }
            if n.contains("battery") || n.contains("gas gauge") { return .battery }
            if n.contains("tdie") { return .die }
            if n.contains("tdev") { return .periphery }
            return .other
        }
        guard id.hasPrefix("smc:") else { return .other }
        let k = id.dropFirst(4)
        switch k.prefix(2) {
        case "Tp": return .pCore
        case "Te": return .eCore
        case "TC": return .cpuOther
        case "Tg", "TG": return .gpu
        case "TH": return .ssd
        case "Tm": return .memory
        case "TB": return .battery
        case "TW": return .wireless
        case "Ta", "TA": return .ambient
        case "Ts": return .board
        case "TP", "TV", "TR", "TU", "TM", "TI": return .power
        default: return .other
        }
    }
}

struct SensorItem: Identifiable, Hashable {
    let id: String
    let category: SensorCategory
    let name: String
    let value: Double
}

/// Group values computed by the service (hottest / average per kind).
enum SensorGroup {
    static let all = ["cpu", "cpu_avg", "gpu", "gpu_avg", "ssd", "battery"]

    static func name(_ g: String) -> String {
        switch g {
        case "cpu": return tr("CPU（最热核心）", "CPU (hottest core)")
        case "cpu_avg": return tr("CPU 平均", "CPU average")
        case "gpu": return tr("GPU（最热）", "GPU (hottest)")
        case "gpu_avg": return tr("GPU 平均", "GPU average")
        case "ssd": return "SSD"
        case "battery": return tr("电池", "Battery")
        default: return g
        }
    }

    /// Compact label for legends and tiles.
    static func short(_ g: String) -> String {
        switch g {
        case "cpu": return "CPU"
        case "cpu_avg": return tr("CPU 平均", "CPU avg")
        case "gpu": return "GPU"
        case "gpu_avg": return tr("GPU 平均", "GPU avg")
        case "ssd": return "SSD"
        case "battery": return tr("电池", "Battery")
        default: return g
        }
    }
}

struct SensorCatalog {
    let items: [SensorItem]
    private let byID: [String: SensorItem]

    init(_ readings: [SensorReading]) {
        var out: [SensorItem] = []
        let grouped = Dictionary(grouping: readings.compactMap { r in SensorCategory.of(r.id).map { (r, $0) } }, by: { $0.1 })
        for cat in SensorCategory.allCases {
            let list = (grouped[cat] ?? []).sorted { $0.0.id < $1.0.id }
            for (i, (r, _)) in list.enumerated() {
                let name = list.count == 1 ? cat.itemPrefix : "\(cat.itemPrefix) \(i + 1)"
                out.append(SensorItem(id: r.id, category: cat, name: name, value: r.value))
            }
        }
        items = out
        byID = Dictionary(uniqueKeysWithValues: out.map { ($0.id, $0) })
    }

    func item(_ id: String) -> SensorItem? { byID[id] }

    /// Whether this Mac has the sensor (always true before the first reading arrives).
    func knows(_ id: String) -> Bool { items.isEmpty || SensorGroup.all.contains(id) || byID[id] != nil }

    /// Display name for a group name or raw id.
    func name(_ id: String, short: Bool = false) -> String {
        if SensorGroup.all.contains(id) { return short ? SensorGroup.short(id) : SensorGroup.name(id) }
        return byID[id]?.name ?? id
    }

    var byCategory: [(SensorCategory, [SensorItem])] {
        SensorCategory.allCases.compactMap { c in
            let l = items.filter { $0.category == c }
            return l.isEmpty ? nil : (c, l)
        }
    }
}
