import FanControlCore
import Foundation

// Editable copies of the config, as the rules tab works on them. Each converts back with `config` / `rule`.

/// A fan speed as edited: the unit plus a value for each unit, so switching units keeps both.
struct SpeedDraft: Equatable {
    var usePercent = true
    var percent: Double = 60
    var rpm: Double = 3000

    init(_ t: FanTarget? = nil) {
        switch t {
        case let .percent(p)?: percent = p
        case let .rpm(r)?: usePercent = false; rpm = r
        case nil: break
        }
    }

    var target: FanTarget { usePercent ? .percent(percent) : .rpm(rpm) }
}

struct CondDraft: Identifiable, Equatable {
    enum Kind { case leaf, any, all }
    var id = UUID()
    var kind: Kind = .leaf
    var sensor = "cpu"
    var above: Double = 80
    var until: Double = 70
    var children: [CondDraft] = []

    static func leaf(_ sensor: String = "cpu") -> CondDraft { CondDraft(sensor: sensor) }
    static func group(_ kind: Kind) -> CondDraft { CondDraft(kind: kind, children: [.leaf("cpu"), .leaf("gpu")]) }

    init(kind: Kind = .leaf, sensor: String = "cpu", above: Double = 80, until: Double = 70, children: [CondDraft] = []) {
        self.kind = kind; self.sensor = sensor; self.above = above; self.until = until; self.children = children
    }

    init(_ c: Condition) {
        switch c {
        case let .leaf(s, a, u): self.init(sensor: s, above: a, until: u)
        case let .any(xs): self.init(kind: .any, children: xs.map(CondDraft.init))
        case let .all(xs): self.init(kind: .all, children: xs.map(CondDraft.init))
        }
    }

    var condition: Condition {
        switch kind {
        case .leaf: return .leaf(sensor: sensor, above: above, until: min(until, above))
        case .any: return .any(children.map(\.condition))
        case .all: return .all(children.map(\.condition))
        }
    }

    var leaves: [CondDraft] { kind == .leaf ? [self] : children.flatMap(\.leaves) }

    // Field checks, shared by the red field outlines and the rule's problem list.
    static let aboveRange: ClosedRange<Double> = 20...110
    var aboveInvalid: Bool { !Self.aboveRange.contains(above) }
    var untilInvalid: Bool { until > above || until < 10 }
}

struct RuleDraft: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var enabled: Bool
    var when: CondDraft
    var speed: SpeedDraft
    var fans: [Int]?

    init(_ r: Rule) {
        name = r.name; enabled = r.enabled; when = CondDraft(r.when); speed = SpeedDraft(r.fan); fans = r.fans
    }

    init(named name: String) {
        self.init(Rule(name: name, when: .leaf(sensor: "cpu", above: 80, until: 70), fan: .percent(60)))
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var rule: Rule { Rule(name: trimmedName, enabled: enabled, when: when.condition, fan: speed.target, fans: fans) }
}

/// Everything the rules tab edits.
struct ConfigDraft: Equatable {
    var interval: Double
    var historyHours: Double
    /// nil = hand the fan back to macOS when no rule is active.
    var idle: SpeedDraft?
    /// Non-nil = fixed-speed mode.
    var fixed: SpeedDraft?
    var rules: [RuleDraft]

    init(_ c: Config) {
        interval = c.interval
        historyHours = c.historyHours
        idle = c.idle.map(SpeedDraft.init)
        fixed = c.fixed.map(SpeedDraft.init)
        rules = c.rules.map(RuleDraft.init)
    }

    /// `base` with the edits applied. Rules with problems are saved switched off.
    func config(over base: Config, invalid: Set<UUID>) -> Config {
        var c = base
        c.interval = interval
        c.historyHours = historyHours
        c.idle = idle?.target
        c.fixed = fixed?.target
        c.rules = rules.map { d in
            var r = d.rule
            if invalid.contains(d.id) { r.enabled = false }
            return r
        }
        return c
    }

    func uniqueName(_ base: String) -> String {
        let names = Set(rules.map(\.trimmedName))
        if !names.contains(base) { return base }
        var i = 2
        while names.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }
}

// MARK: - Validation

/// What is wrong with a rule, in plain words. A rule with problems is outlined in red and can't be switched on.
enum RuleCheck {
    static func problems(_ d: RuleDraft, among all: [RuleDraft], catalog: SensorCatalog) -> [String] {
        var out: [String] = []
        if d.trimmedName.isEmpty {
            out.append(tr("请给规则起个名字", "Give the rule a name"))
        } else if all.filter({ $0.trimmedName == d.trimmedName }).count > 1 {
            out.append(tr("已有同名规则", "Another rule has the same name"))
        }
        for leaf in d.when.leaves {
            if let issue = problem(leaf, catalog: catalog), !out.contains(issue) { out.append(issue) }
        }
        return out
    }

    private static func problem(_ n: CondDraft, catalog: SensorCatalog) -> String? {
        let name = catalog.name(n.sensor, short: true)
        if !catalog.knows(n.sensor) { return tr("「\(name)」在这台 Mac 上不存在", "“\(name)” doesn't exist on this Mac") }
        if n.aboveInvalid { return tr("\(name)：「高于」要在 20–110° 之间", "\(name): “above” must be between 20° and 110°") }
        if n.until > n.above { return tr("\(name)：「降到」不能高于「高于」", "\(name): “until” can't be higher than “above”") }
        if n.until < 10 { return tr("\(name)：「降到」太低，规则会停不下来", "\(name): “until” is too low, the rule would never stop") }
        return nil
    }
}
