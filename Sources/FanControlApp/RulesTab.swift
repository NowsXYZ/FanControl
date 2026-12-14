import FanControlCore
import SwiftUI

/// The rules tab: edit a draft of the service's config, check it as you type, save it in one go.
struct RulesTab: View {
    @ObservedObject var model: DashboardModel
    /// The config as last loaded from the service, and the edits on top of it.
    @State private var base: Config?
    @State private var draft: ConfigDraft?
    /// The service's dry-run verdict on the current draft.
    @State private var check: SaveResult?
    @State private var checkTask: Task<Void, Never>?
    @State private var saving = false
    @State private var savedFlash = false

    var body: some View {
        if let base, let draft = Binding($draft) {
            content(draft, base: base)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if !fixedMode { settingsBar(draft) }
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
        return HStack(spacing: 12) {
            Picker("", selection: Binding(get: { fixed.wrappedValue != nil },
                                          set: { fixed.wrappedValue = $0 ? SpeedDraft() : nil })) {
                Text(tr("按规则调节", "Follow rules")).tag(false)
                Text(tr("固定转速", "Fixed speed")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if let speed = Binding(fixed) {
                SpeedControl(speed: speed, fan: model.status?.fans.first).frame(maxWidth: 480)
                Text(tr("风扇始终保持这个转速，规则暂停", "The fan always runs at this speed; rules are paused"))
                    .foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            } else {
                Text(tr("温度达到条件时自动调速；多条规则同时生效取最高转速", "Speeds up when a rule's condition is met; the fastest active rule wins"))
                    .foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button {
                    draft.wrappedValue.rules.append(RuleDraft(named: draft.wrappedValue.uniqueName(tr("新规则", "New rule"))))
                } label: { Label(tr("添加规则", "Add Rule"), systemImage: "plus") }
            }
        }
    }

    private func settingsBar(_ draft: Binding<ConfigDraft>) -> some View {
        let idle = draft.idle
        return HStack(spacing: 18) {
            numberField(tr("采样间隔", "Sample every"), draft.interval, unit: tr("秒", "s"))
            numberField(tr("保留历史", "Keep history"), draft.historyHours, unit: tr("小时", "h"))
            HStack(spacing: 6) {
                Text(tr("没有规则生效时", "When no rule is active"))
                Picker("", selection: Binding(get: { idle.wrappedValue == nil },
                                              set: { idle.wrappedValue = $0 ? nil : SpeedDraft(.percent(30)) })) {
                    Text(tr("交给系统自动", "Let macOS decide")).tag(true)
                    Text(tr("保持指定转速", "Keep a set speed")).tag(false)
                }
                .labelsHidden().fixedSize()
                if let speed = Binding(idle) {
                    SpeedControl(speed: speed, fan: model.status?.fans.first).frame(maxWidth: 320)
                }
            }
            Spacer()
        }
        .textFieldStyle(.roundedBorder)
        .padding(10)
        .card()
    }

    private func numberField(_ label: String, _ value: Binding<Double>, unit: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
            TextField("", value: value, format: .number).frame(width: 44).multilineTextAlignment(.trailing)
            Text(unit).foregroundStyle(.secondary)
        }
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
