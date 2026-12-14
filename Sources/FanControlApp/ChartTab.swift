import Charts
import FanControlCore
import SwiftUI

struct ChartTab: View {
    @ObservedObject var model: DashboardModel
    @State private var hoverDate: Date?
    @State private var pickerOpen = false

    var body: some View {
        VStack(spacing: 10) {
            TilesRow(model: model)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    LegendChips(model: model)
                    Spacer(minLength: 8)
                    Button {
                        pickerOpen.toggle()
                    } label: {
                        Label(tr("更多传感器", "More sensors"), systemImage: "plus.circle")
                    }
                    .popover(isPresented: $pickerOpen, arrowEdge: .bottom) {
                        SensorPicker(model: model).frame(width: 340, height: 440)
                    }
                    Picker("", selection: $model.rangeMinutes) {
                        Text(tr("10 分钟", "10 min")).tag(10)
                        Text(tr("1 小时", "1 hour")).tag(60)
                        Text(tr("6 小时", "6 hours")).tag(360)
                        Text(tr("24 小时", "24 hours")).tag(1440)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                TemperatureChart(model: model, hoverDate: $hoverDate)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor)))
        }
    }
}

// MARK: - Tiles

struct TilesRow: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        HStack(spacing: 10) {
            if let s = model.status {
                ForEach(["cpu", "gpu", "ssd", "battery"].filter { s.temps[$0] != nil }, id: \.self) { k in
                    Tile(color: SeriesColor.color(k), title: SensorGroup.short(k),
                         value: String(format: "%.1f", s.temps[k] ?? 0), unit: "°C")
                }
                ForEach(s.fans, id: \.index) { f in
                    Tile(color: SeriesColor.color("fan"),
                         title: tr("风扇", "Fan") + (s.fans.count > 1 ? " \(f.index + 1)" : "") + " · " + (f.mode == 1 ? tr("规则控制", "by rule") : tr("系统自动", "auto")),
                         value: "\(Int(f.actual))", unit: "rpm")
                }
                if !s.active.isEmpty {
                    Tile(color: .green, title: tr("生效规则", "Active rules"), value: s.active.joined(separator: ", "), unit: "", small: true)
                }
            }
        }
        .frame(height: 54)
    }
}

struct Tile: View {
    let color: Color
    let title: String
    let value: String
    let unit: String
    var small = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                Text(title).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(value).font(small ? .callout.weight(.medium) : .system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1)
            if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor)))
    }
}

// MARK: - Legend

struct LegendChips: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        HStack(spacing: 6) {
            ForEach(model.seriesKeys, id: \.self) { k in
                let on = !model.hidden.contains(k)
                Button {
                    if NSEvent.modifierFlags.contains(.option) { model.showOnly(k) } else { model.toggle(k) }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(SeriesColor.color(k).opacity(on ? 1 : 0.25)).frame(width: 9, height: 9)
                        Text(k == "fan" ? tr("风扇", "Fan") : model.catalog.name(k, short: true))
                        if k == "fan" { Text(tr("右轴", "right axis")).foregroundStyle(.secondary).font(.caption) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(on ? .primary : .secondary)
                    .background(Capsule().stroke(on ? Color.secondary.opacity(0.6) : Color(nsColor: .separatorColor)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tr("点击显示/隐藏，⌥ 点击只看这一项", "Click to show/hide, ⌥-click to show only this"))
                .contextMenu {
                    Button(tr("只看这一项", "Show only this")) { model.showOnly(k) }
                    Button(tr("全部显示", "Show all")) { model.hidden.removeAll() }
                    if model.chartSensors.contains(k) {
                        Button(tr("从图表移除", "Remove from chart")) { Task { await model.setChartSensor(k, on: false) } }
                    }
                }
            }
        }
        .lineLimit(1)
    }
}

// MARK: - Sensor picker

struct SensorPicker: View {
    @ObservedObject var model: DashboardModel
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("选择要画在图表上的传感器", "Choose sensors to plot")).font(.headline)
            TextField(tr("搜索", "Search"), text: $query).textFieldStyle(.roundedBorder)
            List {
                ForEach(model.catalog.byCategory, id: \.0) { cat, items in
                    let filtered = items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || cat.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
                    if !filtered.isEmpty {
                        Section(cat.name) {
                            ForEach(filtered) { item in
                                let on = model.chartSensors.contains(item.id)
                                Toggle(isOn: Binding(get: { on }, set: { v in Task { await model.setChartSensor(item.id, on: v) } })) {
                                    HStack {
                                        Text(item.name)
                                        Spacer()
                                        Text(String(format: "%.1f°", item.value)).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                                .help(item.id)
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
            Text(tr("勾选后开始记录它的曲线。CPU、GPU、SSD 的汇总值始终会记录。", "Checked sensors are recorded from now on. CPU, GPU and SSD summaries are always recorded."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

// MARK: - Chart

struct TemperatureChart: View {
    @ObservedObject var model: DashboardModel
    @Binding var hoverDate: Date?

    var body: some View {
        let data = model.points()
        let temps = data.temps
        let lo = floor(((temps.map(\.value).min() ?? 30) - 3) / 10) * 10
        let hi = ceil(((temps.map(\.value).max() ?? 80) + 3) / 10) * 10
        let fanMax = max(1000, ceil((model.status?.fans.map(\.max).max() ?? data.fan.map(\.value).max() ?? 5000) / 1000) * 1000)
        let toY = { (rpm: Double) in lo + rpm / fanMax * (hi - lo) }   // fan shares the plot on a right-hand scale
        let now = Date()
        let start = now.addingTimeInterval(-Double(model.rangeMinutes * 60))

        Chart {
            ForEach(Array(data.active.enumerated()), id: \.offset) { _, r in
                RectangleMark(xStart: .value("t", r.lowerBound), xEnd: .value("t", r.upperBound))
                    .foregroundStyle(Color.green.opacity(0.10))
            }
            ForEach(temps) { p in
                AreaMark(x: .value("t", p.date), yStart: .value("°C", lo), yEnd: .value("°C", p.value), series: .value("s", p.series))
                    .foregroundStyle(LinearGradient(colors: [SeriesColor.color(p.series).opacity(0.22), SeriesColor.color(p.series).opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            ForEach(temps) { p in
                LineMark(x: .value("t", p.date), y: .value("°C", p.value), series: .value("s", p.series))
                    .foregroundStyle(SeriesColor.color(p.series))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            ForEach(data.fan) { p in
                LineMark(x: .value("t", p.date), y: .value("°C", toY(p.value)), series: .value("s", "fan"))
                    .foregroundStyle(SeriesColor.color("fan"))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
            }
            if let d = hoverDate {
                RuleMark(x: .value("t", d)).foregroundStyle(Color.secondary.opacity(0.6))
            }
        }
        .chartXScale(domain: start...now)
        .chartYScale(domain: lo...hi)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .stride(by: (hi - lo) > 80 ? 20 : 10)) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d))°") } }
            }
            if !model.hidden.contains("fan"), !data.fan.isEmpty {
                AxisMarks(position: .trailing, values: stride(from: 0, through: fanMax, by: fanMax > 5000 ? 2000 : 1000).map(toY)) { v in
                    AxisValueLabel {
                        if let d = v.as(Double.self) { Text("\(Int(((d - lo) / (hi - lo) * fanMax).rounded()))") }
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .minute, count: [10: 2, 60: 10, 360: 60, 1440: 240][model.rangeMinutes] ?? 10)) { v in
                AxisGridLine()
                AxisValueLabel(format: model.rangeMinutes <= 10 ? .dateTime.hour().minute().second() : .dateTime.hour().minute())
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            let origin = geo[proxy.plotAreaFrame].origin
                            hoverDate = proxy.value(atX: p.x - origin.x, as: Date.self)
                        case .ended:
                            hoverDate = nil
                        }
                    }
                if let d = hoverDate, let s = model.sample(near: d), let x = proxy.position(forX: d) {
                    HoverCard(model: model, sample: s)
                        .fixedSize()
                        .position(x: min(max(x + geo[proxy.plotAreaFrame].origin.x + 110, 110), geo.size.width - 110), y: 70)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct HoverCard: View {
    @ObservedObject var model: DashboardModel
    let sample: Sample

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Date(timeIntervalSince1970: sample.t), format: .dateTime.month().day().hour().minute().second())
                .foregroundStyle(.secondary)
            ForEach(model.seriesKeys.filter { !model.hidden.contains($0) }, id: \.self) { k in
                let text: String? = k == "fan"
                    ? (sample.fans.isEmpty ? nil : sample.fans.map { "\(Int($0))" }.joined(separator: " / ") + " rpm")
                    : sample.temps[k].map { String(format: "%.1f °C", $0) }
                if let text {
                    HStack(spacing: 6) {
                        Circle().fill(SeriesColor.color(k)).frame(width: 7, height: 7)
                        Text(k == "fan" ? tr("风扇", "Fan") : model.catalog.name(k, short: true))
                        Spacer(minLength: 12)
                        Text(text).monospacedDigit().fontWeight(.medium)
                    }
                }
            }
            if !sample.active.isEmpty {
                Text(tr("规则：", "Rules: ") + sample.active.joined(separator: ", ")).foregroundStyle(.green)
            }
        }
        .font(.caption)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
        .frame(width: 200)
    }
}
