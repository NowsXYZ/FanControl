import FanControlCore
import SwiftUI

// Building blocks of the rules tab: a rule card, the condition tree, and the speed control.

struct RuleCard: View {
    @Binding var draft: RuleDraft
    @ObservedObject var model: DashboardModel
    let problems: [String]
    let active: Bool
    let wouldTrigger: Bool
    let onDelete: () -> Void
    let onDuplicate: () -> Void

    @FocusState private var naming: Bool
    @State private var hovering = false

    private var valid: Bool { problems.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // A rule with problems shows as off and can't be switched on.
                Toggle("", isOn: Binding(get: { draft.enabled && valid }, set: { draft.enabled = $0 }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(!valid)
                    .help(valid ? "" : tr("规则有问题，修正后才能启用", "Fix this rule before turning it on"))
                // Click the name (or the pencil, or Rename in the menu) to rename; Return or clicking away finishes.
                TextField(tr("规则名称", "Rule name"), text: $draft.name)
                    .textFieldStyle(.plain).font(.headline)
                    .focused($naming)
                    .onSubmit { naming = false }
                    .padding(.horizontal, 4).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(naming ? Color.accentColor : hovering ? Color(nsColor: .separatorColor) : .clear))
                    .onHover { hovering = $0 }
                    .fixedSize()
                    .help(tr("点击改名", "Click to rename"))
                if !naming {
                    Button { naming = true } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help(tr("重命名", "Rename"))
                }
                Spacer()
                if !valid {
                    Badge(text: tr("无法启用", "Can't turn on"), color: .red)
                } else if active {
                    Badge(text: tr("生效中", "Active"), color: .green)
                } else if wouldTrigger, draft.enabled {
                    Badge(text: tr("保存后会立即生效", "Would apply now"), color: .orange)
                }
                Menu {
                    Button(tr("重命名", "Rename")) { naming = true }
                    Button(tr("复制", "Duplicate"), action: onDuplicate)
                    Button(tr("删除", "Delete"), role: .destructive, action: onDelete)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            ConditionEditor(node: $draft.when, model: model, depth: 0, onRemove: nil)
            HStack(spacing: 8) {
                Text(tr("风扇转速", "Fan speed")).foregroundStyle(.secondary)
                SpeedControl(speed: $draft.speed, fan: model.status?.fans.first)
            }
            if let count = model.status?.fans.count, count > 1 {
                FanSelector(fans: $draft.fans, count: count)
            }
            if !valid {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.circle.fill").font(.callout) }
                }
                .foregroundStyle(.red)
            }
        }
        .padding(12)
        .opacity(draft.enabled || !valid ? 1 : 0.6)
        .card(border: !valid ? .red : active ? .green.opacity(0.7) : Color(nsColor: .separatorColor), lineWidth: valid ? 1 : 2)
    }
}

/// % / rpm switch plus a slider.
struct SpeedControl: View {
    @Binding var speed: SpeedDraft
    let fan: FanInfo?

    var body: some View {
        Picker("", selection: $speed.usePercent) {
            Text("%").tag(true)
            Text("rpm").tag(false)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        if speed.usePercent {
            Slider(value: $speed.percent.rounded(to: 5), in: 0...100)
            Text("\(Int(speed.percent))%").monospacedDigit().frame(width: 44, alignment: .trailing)
        } else {
            Slider(value: $speed.rpm.rounded(to: 100), in: (fan?.min ?? 1000)...(fan?.max ?? 5000))
            Text("\(Int(speed.rpm)) rpm").monospacedDigit().frame(width: 76, alignment: .trailing)
        }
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
                        fans = s.count == count ? nil : s.sorted()   // nil = all fans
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
                removeButton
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
                        Button(tr("添加条件", "Add condition")) { node.children.append(.leaf()) }
                        if depth < 2 {
                            Button(tr("添加「或」组", "Add OR group")) { node.children.append(.group(.any)) }
                            Button(tr("添加「且」组", "Add AND group")) { node.children.append(.group(.all)) }
                        }
                    } label: { Image(systemName: "plus.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    removeButton
                }
                ForEach($node.children) { $child in
                    ConditionEditor(node: $child, model: model, depth: depth + 1, onRemove: { remove(child.id) })
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.07)))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(node.kind == .any ? Color.orange : Color.blue)
                    .frame(width: 3).padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private var removeButton: some View {
        if let onRemove {
            Button(action: onRemove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
        }
    }

    /// Turn this condition into a group of itself plus a new one.
    private func wrap(_ kind: CondDraft.Kind) {
        let me = node
        node = CondDraft(kind: kind, children: [me, .leaf(me.sensor == "gpu" ? "cpu" : "gpu")])
    }

    private func remove(_ id: UUID) {
        node.children.removeAll { $0.id == id }
        if node.children.count == 1 { node = node.children[0] }   // a group of one is just that condition
    }
}

struct LeafEditor: View {
    @Binding var node: CondDraft
    @ObservedObject var model: DashboardModel

    var body: some View {
        HStack(spacing: 5) {
            SensorMenu(selection: $node.sensor, catalog: model.catalog)
            if let v = model.status?.temps[node.sensor] ?? model.catalog.item(node.sensor)?.value {
                Text(String(format: tr("当前 %.0f°C", "now %.0f°C"), v))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
            Spacer(minLength: 0)
            Text(tr("高于", "above")).foregroundStyle(.secondary).fixedSize()
            DegreeField(value: $node.above, invalid: node.aboveInvalid)
            Text(tr("降到", "until")).foregroundStyle(.secondary).fixedSize()
            DegreeField(value: $node.until, invalid: node.untilInvalid)
        }
    }
}

struct DegreeField: View {
    @Binding var value: Double
    let invalid: Bool

    var body: some View {
        HStack(spacing: 1) {
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 46).multilineTextAlignment(.trailing)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(invalid ? Color.red : .clear, lineWidth: 2))
            Text("°C").foregroundStyle(.secondary)
        }
        .fixedSize()   // never squeeze the field or its unit; the sensor name gives way instead
    }
}

/// Sensor chooser: the summary values first, then every sensor grouped by location with readable names.
struct SensorMenu: View {
    @Binding var selection: String
    let catalog: SensorCatalog

    var body: some View {
        Menu {
            ForEach(SensorGroup.all, id: \.self) { g in
                Button(SensorGroup.name(g)) { selection = g }
            }
            Divider()
            ForEach(catalog.byCategory, id: \.0) { cat, items in
                Menu(cat.name) {
                    ForEach(items) { item in
                        Button("\(item.name)  ·  \(String(format: "%.0f°", item.value))") { selection = item.id }
                    }
                }
            }
        } label: {
            Text(catalog.name(selection)).lineLimit(1).truncationMode(.tail)
                .foregroundStyle(catalog.knows(selection) ? Color.primary : Color.red)
        }
        .frame(minWidth: 80, maxWidth: 170, alignment: .leading)
        .help(catalog.name(selection))
    }
}
