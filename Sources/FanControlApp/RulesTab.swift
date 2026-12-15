import FanControlCore
import SwiftUI

/// The rules tab: edit a draft of the service's config, check it as you type, save it in one go.
struct RulesTab: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var nav: DashboardNav
    /// The config as last loaded from the service, and the edits on top of it.
    @State private var base: Config?
    @State private var draft: ConfigDraft?
    /// The service's dry-run verdict on the current draft.
    @State private var check: SaveResult?
    @State private var checkTask: Task<Void, Never>?
    @State private var saving = false
    @State private var savedFlash = false
    @State private var settingsOpen = false

    var body: some View {
        if let base, let draft = Binding(unwrapping: $draft) {
            content(draft, base: base)
        } else {
            VStack {
                TabHeader(model: model, nav: nav) { EmptyView() }
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
                .task { reset() }
                .onChange(of: model.serviceConfig?.config) { _ in reset() }
        }
    }

    private func content(_ draft: Binding<ConfigDraft>, base: Config) -> some View {
        let d = draft.wrappedValue
        let problems = Dictionary(uniqueKeysWithValues: d.rules.map { ($0.id, RuleCheck.problems($0, among: d.rules, catalog: model.catalog)) })
        let invalid = d.rules.filter { !(problems[$0.id] ?? []).isEmpty }
        let fixedMode = d.fixed != nil
        let result = d.config(over: base, invalid: Set(invalid.map(\.id)))
        let dirty = result != base

        return VStack(spacing: 10) {
            modeBar(draft)
            if let speed = Binding(unwrapping: draft.fixed) { fixedCard(speed) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 440), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach(draft.rules) { $rule in
                        RuleCard(draft: $rule, model: model, problems: problems[rule.id] ?? [],
                                 active: model.status?.active.contains(rule.trimmedName) ?? false,
                                 wouldTrigger: check?.wouldTrigger.contains(rule.trimmedName) ?? false,
                                 onDelete: { draft.wrappedValue.rules.removeAll { $0.id == rule.id } },
                                 onDuplicate: { duplicate(rule, in: draft) })
                    }
                }
            }
            .disabled(fixedMode)
            .opacity(fixedMode ? 0.45 : 1)
            HStack(spacing: 10) {
                status(invalid: fixedMode ? [] : invalid, dirty: dirty, fixedMode: fixedMode)
                Spacer()
                Button(tr("还原", "Revert")) { reset() }.disabled(!dirty || saving)
                Button(tr("保存", "Save")) { save(result) }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!dirty || saving || check?.ok == false || (!invalid.isEmpty && !fixedMode))
            }
        }
        .onChange(of: result) { new in validate(new, dirty: new != base) }
        // Changed elsewhere (e.g. chart sensors added): pick it up unless there are unsaved edits.
        .onChange(of: model.serviceConfig?.config) { _ in if !dirty { reset() } }
    }

    // MARK: sections

    private func modeBar(_ draft: Binding<ConfigDraft>) -> some View {
        let fixed = draft.fixed
        return TabHeader(model: model, nav: nav) {
            Picker("", selection: Binding(get: { fixed.wrappedValue != nil },
                                          set: { fixed.wrappedValue = $0 ? SpeedDraft() : nil })) {
                Text(tr("按规则调节", "Follow Rules")).tag(false)
                Text(tr("固定转速", "Fixed Speed")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Button { settingsOpen.toggle() } label: { Label(tr("设置", "Settings"), systemImage: "gearshape") }
                .popover(isPresented: $settingsOpen, arrowEdge: .bottom) { settings(draft) }
            if fixed.wrappedValue == nil {
                Button {
                    draft.wrappedValue.rules.append(RuleDraft(named: draft.wrappedValue.uniqueName(tr("新规则", "New rule"))))
                } label: { Label(tr("添加规则", "Add Rule"), systemImage: "plus") }
            }
        }
    }

    private func fixedCard(_ speed: Binding<SpeedDraft>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(tr("风扇转速", "Fan speed")).font(.headline)
                SpeedControl(speed: speed, fan: model.status?.fans.first)
            }
            Text(tr("风扇会一直保持这个转速，下面的规则暂停。切回「按规则调节」即可恢复。",
                    "The fan stays at this speed and the rules below are paused. Switch back to Follow Rules to resume them."))
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(12)
        .card()
    }

    /// Settings that rarely change, kept out of the way.
    private func settings(_ draft: Binding<ConfigDraft>) -> some View {
        let idle = draft.idle
        return Form {
            Section {
                Stepper(value: draft.interval, in: 2...60, step: 1) {
                    LabeledContent(tr("检测间隔", "Check every"), value: tr("\(Int(draft.wrappedValue.interval)) 秒", "\(Int(draft.wrappedValue.interval)) s"))
                }
                Picker(tr("曲线保留", "Keep chart for"), selection: draft.historyHours) {
                    ForEach(Array(Set([6.0, 12, 24, 48, 72, draft.wrappedValue.historyHours])).sorted(), id: \.self) { h in Text(tr("\(Int(h)) 小时", "\(Int(h)) hours")).tag(h) }
                }
            } footer: {
                Text(tr("间隔越短，反应越快，耗电略多。", "Shorter intervals react faster and use slightly more power."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker(tr("所有规则都未触发时", "When no rule is active"), selection: Binding(
                    get: { idle.wrappedValue == nil },
                    set: { idle.wrappedValue = $0 ? nil : SpeedDraft(.percent(30)) })) {
                    Text(tr("交给 macOS 自动控制", "Let macOS control the fan")).tag(true)
                    Text(tr("保持一个最低转速", "Keep a minimum speed")).tag(false)
                }
                .pickerStyle(.radioGroup)
                if let speed = Binding(unwrapping: idle) {
                    HStack(spacing: 8) { SpeedControl(speed: speed, fan: model.status?.fans.first) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One line at the bottom: the most important thing to know right now. Never a dialog.
    @ViewBuilder
    private func status(invalid: [RuleDraft], dirty: Bool, fixedMode: Bool) -> some View {
        if !invalid.isEmpty {
            let names = invalid.map { $0.trimmedName.isEmpty ? tr("（未命名）", "(unnamed)") : $0.trimmedName }
            Label(tr("\(invalid.count) 条规则有问题：", "\(invalid.count) rule(s) need fixing: ")
                  + names.joined(separator: tr("、", ", ")) + tr("。修正后才能保存。", ". Fix them to save."),
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red).lineLimit(2)
        } else if let err = check?.error, dirty {
            Label(err, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
        } else if let unknown = check?.unknownSensors, !unknown.isEmpty {
            Label(tr("这些传感器在本机不存在：", "These sensors don't exist on this Mac: ")
                  + unknown.map { model.catalog.name($0) }.joined(separator: ", "),
                  systemImage: "exclamationmark.triangle").foregroundStyle(.orange).lineLimit(1)
        } else if savedFlash {
            Label(tr("已保存，立即生效", "Saved and applied"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        } else if model.serviceConfig?.writable == false {
            Text(tr("没有权限修改配置", "Not allowed to change the configuration")).foregroundStyle(.secondary)
        } else if !fixedMode {
            Text(tr("条件超过「高于」开始生效，降到「降到」以下才停止。", "A rule starts above “above” and stops once below “until”."))
                .foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // MARK: actions

    private func reset() {
        guard let c = model.serviceConfig?.config else { return }
        base = c
        draft = ConfigDraft(c)
        check = nil
    }

    /// Ask the service (dry run) what it thinks of the draft, a moment after typing stops.
    private func validate(_ config: Config, dirty: Bool) {
        checkTask?.cancel()
        guard dirty else { check = nil; return }
        checkTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let r = await ServiceAPI.save(config, dryRun: true)
            if !Task.isCancelled { check = r }
        }
    }

    private func save(_ config: Config) {
        saving = true
        Task {
            let r = await ServiceAPI.save(config, dryRun: false)
            saving = false
            check = r
            guard r.ok else { return }
            await model.loadConfig()
            reset()
            savedFlash = true
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            savedFlash = false
        }
    }

    private func duplicate(_ rule: RuleDraft, in draft: Binding<ConfigDraft>) {
        var copy = rule
        copy.id = UUID()
        copy.name = draft.wrappedValue.uniqueName(rule.trimmedName + tr(" 副本", " copy"))
        if let i = draft.wrappedValue.rules.firstIndex(where: { $0.id == rule.id }) {
            draft.wrappedValue.rules.insert(copy, at: i + 1)
        }
    }
}
