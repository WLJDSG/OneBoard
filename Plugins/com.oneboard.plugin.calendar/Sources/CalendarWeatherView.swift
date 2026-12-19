import SwiftUI

private func weatherLabel(_ code: String) -> String {
    switch code {
    case "clear": L10n.tr("晴")
    case "partly": L10n.tr("多云")
    case "cloud": L10n.tr("阴")
    case "fog": L10n.tr("雾")
    case "drizzle": L10n.tr("毛毛雨")
    case "ice": L10n.tr("冻雨")
    case "rain": L10n.tr("雨")
    case "snow": L10n.tr("雪")
    case "storm": L10n.tr("雷暴")
    default: "—"
    }
}

private struct WeatherIcon: View {
    let condition: String
    var night = false
    var large = false

    private var symbol: String {
        switch condition {
        case "clear": night ? "moon.stars.fill" : "sun.max.fill"
        case "partly": night ? "cloud.moon.fill" : "cloud.sun.fill"
        case "cloud": "cloud.fill"
        case "fog": "cloud.fog.fill"
        case "drizzle": "cloud.drizzle.fill"
        case "ice": "cloud.sleet.fill"
        case "rain": "cloud.rain.fill"
        case "snow": "cloud.snow.fill"
        case "storm": "cloud.bolt.rain.fill"
        default: "questionmark"
        }
    }

    var body: some View {
        let sun: Color = large ? .yellow : .orange
        Image(systemName: symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(condition == "clear" ? sun : large ? Color.white : .gray,
                             condition == "partly" ? sun : large ? .cyan : .blue, sun)
            .accessibilityLabel(weatherLabel(condition))
    }
}

struct CalendarWeatherBadge: View {
    let day: WeatherDay

    var body: some View {
        HStack(spacing: 3) {
            WeatherIcon(condition: day.condition)
            Text("\(day.high)°").fontWeight(.medium)
            Text("\(day.low)°").foregroundStyle(.secondary)
        }.font(.system(size: 10)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
}

@MainActor
struct CalendarWeatherSkeleton: View {
    static let height: CGFloat = 114

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 13) {
                Capsule().frame(width: 98, height: 13)
                RoundedRectangle(cornerRadius: 8).frame(width: 119, height: 32)
                Capsule().frame(width: 83, height: 10)
            }
            Spacer()
            Circle().frame(width: 43, height: 43).padding(.trailing, 24).padding(.top, 4)
        }
        .foregroundStyle(.white.opacity(0.42))
        .padding(14).frame(maxWidth: .infinity).frame(height: Self.height)
        .background(LinearGradient(colors: [Color(red: 0.27, green: 0.41, blue: 0.60),
                                            Color(red: 0.56, green: 0.72, blue: 0.83)],
                                   startPoint: .bottomLeading, endPoint: .topTrailing),
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityHidden(true)
    }
}

@MainActor
struct CalendarWeatherCard: View {
    let city: WeatherCity
    let automatic: Bool
    let day: WeatherDay
    @Binding var expanded: Bool
    @State private var start = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var wind: String {
        guard let force = day.wind else { return "—" }
        let directions = L10n.language == "en" ? ["N","NE","E","SE","S","SW","W","NW"] : ["北","东北","东","东南","南","西南","西","西北"]
        let direction = day.direction.map { directions[$0] } ?? ""
        return direction + " " + L10n.format("%@级", String(force))
    }

    var body: some View {
        VStack(spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                summary
            }.buttonStyle(.plain)
            if expanded { details }
        }
        .onChange(of: city.key + day.date, initial: true) { _, _ in
            let now = Date()
            let cal = city.localCalendar
            let today = cal.dateComponents([.year,.month,.day], from: now)
            let key = String(format: "%04d-%02d-%02d", today.year ?? 0, today.month ?? 0, today.day ?? 0)
            let hour = key == day.date ? cal.component(.hour, from: now) : 9
            let lastStart = max(0, day.hours.count - CalendarHourlyForecast.visibleCount)
            start = min(lastStart, day.hours.firstIndex { (Int($0.time.prefix(2)) ?? 0) >= hour } ?? lastStart)
        }
    }

    private func sky(_ sunny: Bool) -> some View {
        ZStack {
            LinearGradient(colors: sunny
                ? [Color(red: 0.14, green: 0.32, blue: 0.65), Color(red: 0.32, green: 0.63, blue: 0.9), Color(red: 0.99, green: 0.81, blue: 0.62)]
                : [Color(red: 0.21, green: 0.31, blue: 0.48), Color(red: 0.52, green: 0.66, blue: 0.76)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            if sunny {
                Circle().fill(Color(red: 1, green: 0.94, blue: 0.73)).frame(width: 35)
                    .shadow(color: .yellow.opacity(0.52), radius: 16).offset(x: 95, y: -18)
            }
            Canvas { context, size in
                for k in 0..<3 {
                    var ridge = Path()
                    ridge.move(to: CGPoint(x: 0, y: size.height))
                    for x in stride(from: 0, through: Int(size.width) + 2, by: 2) {
                        let u = Double(x) / size.width
                        let h = 0.62 + 0.115 * Double(k) + 0.085 * sin(9*u + Double(k)*2) + 0.025 * cos(23*u + Double(k))
                        ridge.addLine(to: CGPoint(x: Double(x), y: h * size.height))
                    }
                    ridge.addLine(to: CGPoint(x: size.width, y: size.height))
                    ridge.closeSubpath()
                    context.fill(ridge, with: .color(Color(red: 0.08, green: 0.23, blue: 0.44).opacity(0.25 + Double(k)*0.13)))
                }
            }
            LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if automatic { Image(systemName: "location.fill").font(.caption) }
                Text(city.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("·  " + weatherLabel(day.condition)).font(.system(size: 13)).lineLimit(1)
            }.padding(.trailing, 75)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(day.high)°").font(.system(size: 36, weight: .medium, design: .rounded))
                Text("/  \(day.low)°").font(.system(size: 20, design: .rounded)).opacity(0.85)
                Spacer()
            }
            HStack {
                Label(L10n.tr("降水概率") + " " + (day.rain.map { "\($0)%" } ?? "—"), systemImage: "drop.fill")
                Spacer()
                Text(expanded ? L10n.tr("收起") : L10n.tr("详情"))
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
            }.font(.caption.weight(.medium))
        }.padding(14).frame(height: CalendarWeatherSkeleton.height).foregroundStyle(.white)
            .background(sky(day.condition == "clear"))
            .overlay(alignment: .topTrailing) {
                if day.condition != "clear" {
                    WeatherIcon(condition: day.condition, large: true)
                        .font(.system(size: 37)).padding(.trailing, 38).padding(.top, 21)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(spacing: 10) {
            CalendarHourlyForecast(hours: day.hours, initialHour: start)
                .id(city.key + day.date)
            Divider()
            HStack(spacing: 14) {
                metric("humidity.fill", L10n.tr("平均湿度"), day.humidity.map { "\($0)%" }, .blue)
                metric("wind", L10n.tr("风力"), wind, .teal)
            }
            HStack(spacing: 14) {
                metric("sun.max.fill", L10n.tr("紫外线"), day.uv.map(String.init), .orange)
                metric("cloud.rain.fill", L10n.tr("降水量"), day.amount.map { String(format: "%.1f mm", $0) }, .blue)
            }
            HStack(spacing: 14) {
                metric("sunrise.fill", L10n.tr("日出"), day.sunrise, .orange)
                metric("sunset.fill", L10n.tr("日落"), day.sunset, .pink)
            }
        }.font(.system(size: 12)).monospacedDigit().padding(10)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func metric(_ icon: String, _ title: String, _ value: String?, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 1)
            Text(value ?? "—").fontWeight(.medium)
        }.frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.8)
    }
}

@MainActor
private struct CalendarHourlyForecast: View {
    static let visibleCount = 6
    let hours: [WeatherHour]
    let initialHour: Int
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var viewport: CGRect = .zero
    @State private var dragOrigin: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lastStart: Int { max(0, hours.count - Self.visibleCount) }
    private var columnWidth: CGFloat { viewport.width / CGFloat(Self.visibleCount) }
    private var leading: Int {
        guard columnWidth > 0 else { return initialHour }
        return min(lastStart, max(0, Int((viewport.minX / columnWidth).rounded())))
    }

    // Trackpad scrolling stays native. A mouse drag also moves the strip directly.
    private var mouseDrag: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { value in
                guard columnWidth > 0, abs(value.translation.width) > abs(value.translation.height) else { return }
                let origin = dragOrigin ?? viewport.minX
                dragOrigin = origin
                let offset = min(CGFloat(lastStart) * columnWidth, max(0, origin - value.translation.width))
                position.scrollTo(x: offset)
            }
            .onEnded { value in
                defer { dragOrigin = nil }
                guard let origin = dragOrigin, columnWidth > 0 else { return }
                let hour = Int(((origin - value.translation.width) / columnWidth).rounded())
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                    position.scrollTo(id: min(lastStart, max(0, hour)), anchor: .leading)
                }
            }
    }

    private func page(_ direction: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            position.scrollTo(id: min(lastStart, max(0, leading + direction * Self.visibleCount)), anchor: .leading)
        }
    }

    var body: some View {
        HStack {
            Text(L10n.tr("逐小时预报")).fontWeight(.semibold)
            Spacer()
            FeaturePanelIconButton(icon: "chevron.left", title: L10n.tr("上一时段")) {
                page(-1)
            }.disabled(leading == 0)
            FeaturePanelIconButton(icon: "chevron.right", title: L10n.tr("下一时段")) {
                page(1)
            }.disabled(leading >= lastStart)
        }
        if hours.isEmpty {
            Text(L10n.tr("暂无逐小时预报")).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(hours.indices, id: \.self) { index in
                        let hour = hours[index]
                        VStack(spacing: 5) {
                            Text(hour.time).font(.caption).foregroundStyle(.secondary)
                            WeatherIcon(condition: hour.condition, night: hour.night).font(.system(size: 17)).frame(height: 20)
                            Text("\(hour.temperature)°").font(.system(size: 14, weight: .semibold, design: .rounded))
                            Text(hour.rain.map { "\($0)%" } ?? "—").font(.caption).foregroundStyle(.blue)
                        }
                        .containerRelativeFrame(.horizontal, count: Self.visibleCount, spacing: 0)
                        .accessibilityElement(children: .combine)
                        .id(index)
                    }
                }.scrollTargetLayout()
            }
            .defaultScrollAnchor(UnitPoint(x: CGFloat(initialHour) / CGFloat(max(1, lastStart)), y: 0), for: .initialOffset)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                viewport = rect
            }
            .contentShape(Rectangle())
            .simultaneousGesture(mouseDrag)
            .scrollIndicators(.never)
            .hideAppKitScrollIndicators()
        }
    }
}
