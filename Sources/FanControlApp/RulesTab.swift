import FanControlCore
import SwiftUI

// MARK: - Editable drafts

struct CondDraft: Identifiable, Equatable {
    enum Kind: String { case leaf, any, all }
    var id = UUID()
    var kind: Kind = .leaf
    var sensor = "cpu"
    var above: Double = 80
    var until: Double = 70
    var children: [CondDraft] = []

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
}

struct RuleDraft: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var enabled: Bool
    var when: CondDraft
    var usePercent: Bool
    var rpm: Double
    var percent: Double
    var fans: [Int]?

    init(_ r: Rule) {
        name = r.name; enabled = r.enabled; when = CondDraft(r.when); fans = r.fans
        switch r.fan {
        case let .rpm(v): usePercent = false; rpm = v; percent = 60
        case let .percent(v): usePercent = true; percent = v; rpm = 3000
        }
    }

    static func new(named name: String) -> RuleDraft {
        RuleDraft(Rule(name: name, when: .leaf(sensor: "cpu", above: 80, until: 70), fan: .percent(60)))
    }

    var rule: Rule {
        Rule(name: name.trimmingCharacters(in: .whitespaces), enabled: enabled, when: when.condition,
             fan: usePercent ? .percent(percent) : .rpm(rpm), fans: fans)
    }
}

// MARK: - Tab

struct RulesTab: View {
    @ObservedObject var model: DashboardModel
    @State private var base: Config?
    @State private var drafts: [RuleDraft] = []
    @State private var interval: Double = 10
    @State private var historyHours: Double = 24
    @State private var idleAuto = true
    @State private var idlePercent: Double = 30
    @State private var check: SaveResult?
    @State private var saving = false
    @State private var savedFlash = false
    @State private var validateTask: Task<Void, Never>?

    private var draftConfig: Config? {
        guard var c = base else { return nil }
        c.interval = interval
        c.historyHours = historyHours
        c.idle = idleAuto ? nil : .percent(idlePercent)
        c.rules = drafts.map(\.rule)
        return c
    }

    private var dirty: Bool { draftConfig != nil && draftConfig != base }

    var body: some View {
        VStack(spacing: 10) {
            settingsBar
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 440), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach($drafts) { $d in
                        RuleCard(draft: $d, model: model,
                                 active: model.status?.active.contains(d.name) ?? false,
                                 wouldTrigger: check?.wouldTrigger?.contains(d.name.trimmingCharacters(in: .whitespaces)) ?? false,
                                 onDelete: { drafts.removeAll { $0.id == d.id } },
                                 onDuplicate: { duplicate(d) })
                    }
                    Button {
                        drafts.append(.new(named: uniqueName(tr("新规则", "New rule"))))
                    } label: {
                        Label(tr("添加规则", "Add rule"), systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .background(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(.tertiary))
                }
            }
            footer
        }
        .task { if base == nil { reset() } }
        .onChange(of: model.serviceConfig?.config) { _ in if base == nil || !dirty { reset() } }
        .onChange(of: draftConfig) { _ in scheduleValidation() }
    }

    private var settingsBar: some View {
        HStack(spacing: 18) {
            HStack(spacing: 6) {
                Text(tr("采样间隔", "Sample every"))
                TextField("", value: $interval, format: .number).frame(width: 44).multilineTextAlignment(.trailing)
                Text(tr("秒", "s")).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(tr("保留历史", "Keep history"))
                TextField("", value: $historyHours, format: .number).frame(width: 44).multilineTextAlignment(.trailing)
                Text(tr("小时", "h")).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(tr("没有规则生效时", "When no rule is active"))
                Picker("", selection: $idleAuto) {
                    Text(tr("交给系统自动", "Let macOS decide")).tag(true)
                    Text(tr("固定转速", "Fixed speed")).tag(false)
                }
                .labelsHidden().fixedSize()
                if !idleAuto {
                    Slider(value: $idlePercent.rounded(to: 5), in: 0...100).frame(width: 110)
                    Text("\(Int(idlePercent))%").monospacedDigit().frame(width: 38, alignment: .leading)
                }
            }
            Spacer()
        }
        .textFieldStyle(.roundedBorder)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor)))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let err = check?.error, dirty {
                Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
            } else if let unknown = check?.unknownSensors, !unknown.isEmpty {
                Label(tr("这些传感器在本机不存在：", "These sensors don't exist on this Mac: ") + unknown.map { model.catalog.name($0) }.joined(separator: ", "),
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(1)
            } else if savedFlash {
                Label(tr("已保存，立即生效", "Saved and applied"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if model.serviceConfig?.writable == false {
                Text(tr("没有权限修改配置", "Not allowed to change the configuration")).foregroundStyle(.secondary)
            } else {
                Text(tr("规则同时生效时取最高转速。条件超过「高于」开始生效，降到「降到」以下才停止。",
                        "When several rules are active the fastest wins. A rule starts above “above” and stops once below “until”."))
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(tr("还原", "Revert")) { reset() }.disabled(!dirty || saving)
            Button(tr("保存", "Save")) { save() }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!dirty || saving || (check?.ok == false))
        }
    }

    // MARK: actions

    private func reset() {
        guard let c = model.serviceConfig?.config else { return }
        base = c
        drafts = c.rules.map(RuleDraft.init)
        interval = c.interval
        historyHours = c.historyHours
        switch c.idle {
        case nil: idleAuto = true
        case let .percent(p)?: idleAuto = false; idlePercent = p
        case let .rpm(r)?:
            idleAuto = false
            let f = model.status?.fans.first
            idlePercent = f.map { (($0.max > $0.min) ? (r - $0.min) / ($0.max - $0.min) * 100 : 0).clamped(0, 100).rounded() } ?? 30
        }
        check = nil
    }

    private func scheduleValidation() {
        validateTask?.cancel()
        guard dirty, let cfg = draftConfig else { check = nil; return }
        validateTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let r = await ServiceAPI.save(cfg, dryRun: true)
            if !Task.isCancelled { check = r }
        }
    }

    private func save() {
        guard let cfg = draftConfig else { return }
        saving = true
        Task {
            let r = await ServiceAPI.save(cfg, dryRun: false)
            saving = false
            check = r
            if r.ok {
                await model.loadConfig()
                reset()
                savedFlash = true
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                savedFlash = false
            }
        }
    }

    private func duplicate(_ d: RuleDraft) {
        var copy = d
        copy.id = UUID()
        copy.name = uniqueName(d.name + tr(" 副本", " copy"))
        if let i = drafts.firstIndex(where: { $0.id == d.id }) { drafts.insert(copy, at: i + 1) }
    }

    private func uniqueName(_ base: String) -> String {
        let names = Set(drafts.map(\.name))
        if !names.contains(base) { return base }
        var i = 2
        while names.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }
}

// MARK: - Rule card

struct RuleCard: View {
    @Binding var draft: RuleDraft
    @ObservedObject var model: DashboardModel
    let active: Bool
    let wouldTrigger: Bool
    let onDelete: () -> Void
    let onDuplicate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle("", isOn: $draft.enabled).toggleStyle(.switch).labelsHidden().controlSize(.small)
                TextField(tr("规则名称", "Rule name"), text: $draft.name).textFieldStyle(.plain).font(.headline)
                Spacer()
                if active {
                    Badge(text: tr("生效中", "Active"), color: .green)
                } else if wouldTrigger, draft.enabled {
                    Badge(text: tr("保存后会立即生效", "Would apply now"), color: .orange)
                }
                Menu {
                    Button(tr("复制", "Duplicate"), action: onDuplicate)
                    Button(tr("删除", "Delete"), role: .destructive, action: onDelete)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            ConditionEditor(node: $draft.when, model: model, depth: 0, onRemove: nil)
            HStack(spacing: 8) {
                Text(tr("风扇转速", "Fan speed")).foregroundStyle(.secondary)
                Picker("", selection: $draft.usePercent) {
                    Text("%").tag(true)
                    Text("rpm").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if draft.usePercent {
                    Slider(value: $draft.percent.rounded(to: 5), in: 0...100)
                    Text("\(Int(draft.percent))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                } else {
                    let f = model.status?.fans.first
                    Slider(value: $draft.rpm.rounded(to: 100), in: (f?.min ?? 1000)...(f?.max ?? 5000))
                    Text("\(Int(draft.rpm))").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            if (model.status?.fans.count ?? 0) > 1 {
                FanSelector(fans: $draft.fans, count: model.status?.fans.count ?? 1)
            }
        }
        .padding(12)
        .opacity(draft.enabled ? 1 : 0.6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? Color.green.opacity(0.7) : Color(nsColor: .separatorColor)))
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct FanSelector: View {
    @Binding var fans: [Int]?
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            Text(tr("作用于", "Applies to")).foregroundStyle(.secondary)
            ForEach(0..<count, id: \.self) { i in
                Toggle(tr("风扇 \(i + 1)", "Fan \(i + 1)"), isOn: Binding(
                    get: { fans?.contains(i) ?? true },
                    set: { on in
                        var s = Set(fans ?? Array(0..<count))
                        if on { s.insert(i) } else if s.count > 1 { s.remove(i) }
                        fans = s.count == count ? nil : s.sorted()
                    }))
            }
        }
    }
}

// MARK: - Condition tree

struct ConditionEditor: View {
    @Binding var node: CondDraft
    @ObservedObject var model: DashboardModel
    let depth: Int
    let onRemove: (() -> Void)?

    var body: some View {
        if node.kind == .leaf {
            HStack(spacing: 6) {
                LeafEditor(node: $node, model: model)
                Menu {
                    Button(tr("加一个「或」条件", "Add an OR condition")) { wrap(.any) }
                    Button(tr("加一个「且」条件", "Add an AND condition")) { wrap(.all) }
                } label: { Image(systemName: "plus.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(tr("添加条件", "Add condition"))
                if let onRemove {
                    Button(action: onRemove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Picker("", selection: $node.kind) {
                        Text(tr("满足任一（或）", "Any of (OR)")).tag(CondDraft.Kind.any)
                        Text(tr("全部满足（且）", "All of (AND)")).tag(CondDraft.Kind.all)
                    }
                    .labelsHidden().fixedSize()
                    Spacer()
                    Menu {
                        Button(tr("添加条件", "Add condition")) { node.children.append(CondDraft()) }
                        if depth < 2 {
                            Button(tr("添加「或」组", "Add OR group")) { node.children.append(CondDraft(kind: .any, children: [CondDraft(), CondDraft(sensor: "gpu")])) }
                            Button(tr("添加「且」组", "Add AND group")) { node.children.append(CondDraft(kind: .all, children: [CondDraft(), CondDraft(sensor: "gpu")])) }
                        }
                    } label: { Image(systemName: "plus.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    if let onRemove {
                        Button(action: onRemove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                ForEach($node.children) { $child in
                    ConditionEditor(node: $child, model: model, depth: depth + 1, onRemove: {
                        node.children.removeAll { $0.id == child.id }
                        if node.children.count == 1 { node = node.children[0] }   // a group of one is just that condition
                    })
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(node.kind == .any ? Color.orange : Color.blue).frame(width: 3).padding(.vertical, 6)
            }
        }
    }

    private func wrap(_ kind: CondDraft.Kind) {
        let me = node
        node = CondDraft(kind: kind, children: [me, CondDraft(sensor: me.sensor == "gpu" ? "cpu" : "gpu")])
    }
}

struct LeafEditor: View {
    @Binding var node: CondDraft
    @ObservedObject var model: DashboardModel

    var body: some View {
        HStack(spacing: 5) {
            SensorMenu(selection: $node.sensor, model: model)
            if let v = model.status?.temps[node.sensor] ?? model.catalog.item(node.sensor)?.value {
                Text(String(format: tr("当前 %.0f°", "now %.0f°"), v)).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            Text(tr("高于", "above")).foregroundStyle(.secondary).fixedSize()
            DegreeField(value: $node.above)
            Text(tr("降到", "until")).foregroundStyle(.secondary).fixedSize()
            DegreeField(value: $node.until, warn: node.until > node.above)
        }
    }
}

struct DegreeField: View {
    @Binding var value: Double
    var warn = false
    var body: some View {
        HStack(spacing: 1) {
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 46).multilineTextAlignment(.trailing)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(warn ? Color.red : .clear))
            Text("°").foregroundStyle(.secondary)
        }
        .help(warn ? tr("「降到」不能高于「高于」", "“until” must not be higher than “above”") : "")
    }
}

/// Sensor chooser: the summary values first, then every sensor grouped by location with readable names.
struct SensorMenu: View {
    @Binding var selection: String
    @ObservedObject var model: DashboardModel

    var body: some View {
        Menu {
            ForEach(SensorGroup.all, id: \.self) { g in
                Button(SensorGroup.name(g)) { selection = g }
            }
            Divider()
            ForEach(model.catalog.byCategory, id: \.0) { cat, items in
                Menu(cat.name) {
                    ForEach(items) { item in
                        Button("\(item.name)  ·  \(String(format: "%.0f°", item.value))") { selection = item.id }
                    }
                }
            }
        } label: {
            Text(model.catalog.name(selection)).lineLimit(1)
        }
        .fixedSize()
    }
}

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}

extension Binding where Value == Double {
    /// Snap to a step without the tick marks a stepped Slider draws.
    func rounded(to step: Double) -> Binding<Double> {
        Binding(get: { wrappedValue }, set: { wrappedValue = ($0 / step).rounded() * step })
    }
}
