import Combine
import ServiceManagement
import SwiftUI

enum DashboardTab: String { case chart, rules }

final class DashboardNav: ObservableObject {
    /// Remembered: the window opens on the tab it was closed on.
    @Published var tab: DashboardTab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "dashboardTab") }
    }
    init() { tab = DashboardTab(rawValue: UserDefaults.standard.string(forKey: "dashboardTab") ?? "") ?? .chart }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var nav: DashboardNav
    let enableService: () -> Void

    var body: some View {
        Group {
            switch model.connection {
            case .connected:
                // Each tab draws its own single header row (tab switch + that tab's actions).
                Group {
                    switch nav.tab {
                    case .chart: ChartTab(model: model, nav: nav)
                    case .rules: RulesTab(model: model, nav: nav)
                    }
                }
                .padding(14)
            case .connecting:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                ServiceSetupView(enableService: enableService)
            }
        }
        .frame(minWidth: 640, minHeight: 460)
    }
}

/// The one row at the top of every tab: tab switch and service badges on the left, the tab's actions on the right.
struct TabHeader<Actions: View>: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var nav: DashboardNav
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            Picker("", selection: $nav.tab) {
                Text(tr("图表", "Chart")).tag(DashboardTab.chart)
                Text(tr("规则", "Rules")).tag(DashboardTab.rules)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if let s = model.status {
                if s.dryRun { Badge(text: tr("只读监控", "Monitor only"), color: .orange) }
                if s.lastError != nil || s.configError != nil {
                    Badge(text: tr("风扇控制出现问题", "Fan control problem"), color: .red)
                        .help(s.configError ?? s.lastError ?? "")
                }
            }
            Spacer(minLength: 10)
            actions()
        }
    }
}

/// Shown when the background service isn't reachable. Plain language, one obvious action,
/// and it switches to the dashboard by itself as soon as the service answers.
struct ServiceSetupView: View {
    let enableService: () -> Void
    @State private var state = HelperService.state
    @State private var waited = 0
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            switch state {
            case .enabled where waited < 15:
                Text(tr("正在启动…", "Starting…")).font(.title2.weight(.semibold))
                Text(tr("风扇控制服务正在启动，马上就好。", "The fan control service is starting. This only takes a moment."))
                    .foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            case .enabled:
                Text(tr("风扇控制服务没有响应", "The fan control service isn't responding")).font(.title2.weight(.semibold))
                Text(tr("可以试试重新开启；如果仍不行，重启电脑通常能解决。", "Try turning it on again. If that doesn't help, restarting the Mac usually does."))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(tr("重新开启", "Turn On Again")) { waited = 0; enableService() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            case .requiresApproval:
                Text(tr("还差一步", "One more step")).font(.title2.weight(.semibold))
                Text(tr("调节风扇需要系统授权。请在打开的「登录项与扩展」里，\n把 FanControl 的开关打开。",
                        "Adjusting the fans needs your permission. In Login Items & Extensions,\nturn on the switch next to FanControl."))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(tr("打开系统设置", "Open System Settings")) { SMAppService.openSystemSettingsLoginItems() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            case .notRegistered:
                Text(tr("开启风扇控制", "Turn on fan control")).font(.title2.weight(.semibold))
                Text(tr("FanControl 需要一个后台服务来读取温度、按规则调节风扇。",
                        "FanControl uses a small background service to read temperatures and adjust the fans."))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(tr("开启", "Turn On"), action: enableService)
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(timer) { _ in state = HelperService.state; waited += 1 }
    }
}
