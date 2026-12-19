import SwiftUI

@MainActor
struct CalendarWeatherPlaces: View {
    @ObservedObject var weather: CalendarWeather
    @Binding var adding: Bool

    var body: some View {
        HStack(spacing: 4) {
            Button {
                adding = false
                weather.useCurrent()
            } label: {
                Image(systemName: weather.automatic ? "location.fill" : "location")
                    .foregroundStyle(weather.automatic ? PluginPalette.accent : Color.secondary)
                    .frame(width: 32, height: 27)
                    .background(weather.automatic ? PluginPalette.accent.opacity(0.12) : .clear, in: Capsule())
            }.accessibilityLabel(L10n.tr("当前位置")).help(L10n.tr("自动定位当前城市"))
            if weather.saved.isEmpty {
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(weather.saved, id: \.key) { value in
                                cityTab(value).id(value.key)
                            }
                        }
                    }.hideAppKitScrollIndicators()
                    .onChange(of: weather.selection, initial: true) { _, key in
                        if let key, !weather.automatic { proxy.scrollTo(key, anchor: .center) }
                    }
                }
            }
            Button { adding.toggle() } label: {
                HStack(spacing: 3) {
                    Image(systemName: adding ? "xmark" : "mappin.and.ellipse")
                    Text(adding ? L10n.tr("取消") : L10n.tr("选择城市"))
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(PluginPalette.accent)
                .contentTransition(.opacity)
                .frame(width: L10n.language == "en" ? 98 : 76, height: 26)
                .background(PluginPalette.surface, in: Capsule())
            }.fixedSize()
        }.buttonStyle(.plain).frame(height: 28).font(.system(size: 12))
    }

    private func cityTab(_ value: WeatherCity) -> some View {
        let active = value.key == weather.selection
        let duplicate = weather.saved.contains { $0.name == value.name && $0.key != value.key }
        return Button {
            adding = false
            weather.select(value)
        } label: {
            Text(duplicate ? value.fullName : value.name).lineLimit(1)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? PluginPalette.accent : Color.secondary)
                .padding(.horizontal, 10).frame(height: 27)
                .background(active ? PluginPalette.accent.opacity(0.12) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }.help(value.fullName)
            .contextMenu {
                Button(L10n.format("移除%@", value.name)) { weather.remove(value) }
            }
    }
}

extension WeatherCity {
    var fullName: String {
        [name, region, country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

@MainActor
struct CalendarPlacesMenu: View {
    @ObservedObject var weather: CalendarWeather
    @Binding var adding: Bool

    var body: some View {
        Menu {
            Button(L10n.tr("当前位置")) { adding = false; weather.useCurrent() }
            ForEach(weather.saved, id: \.key) { value in
                Button(value.fullName) { adding = false; weather.select(value) }
            }
            if !weather.saved.isEmpty {
                Divider()
                Menu(L10n.tr("移除地点")) {
                    ForEach(weather.saved, id: \.key) { value in
                        Button(value.fullName) { weather.remove(value) }
                    }
                }
            }
            if weather.selection != nil {
                Button(L10n.tr("关闭天气")) { adding = false; weather.select(nil) }
            }
            Divider()
            Menu(L10n.tr("来源")) {
                Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
                Link("GeoNames", destination: URL(string: "https://www.geonames.org/")!)
                Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
        } label: {
            Image(systemName: "ellipsis").frame(width: 24, height: 22)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L10n.tr("天气地点"))
    }
}

@MainActor
struct CalendarCityPicker: View {
    @ObservedObject var weather: CalendarWeather
    @Binding var adding: Bool
    @State private var regions: [String: [String]] = [:]
    @State private var countries: [String] = []
    @State private var country = ""
    @State private var region = ""
    @State private var cities: [WeatherCity] = []
    @State private var cityKey = ""
    @State private var failed = false
    @State private var attempt = 0
    private var zh: Bool { L10n.language != "en" }
    private var locale: Locale { Locale(identifier: zh ? "zh_CN" : "en_US") }
    private var selected: WeatherCity? { cities.first { $0.key == cityKey } }

    private func countryName(_ code: String) -> String {
        locale.localizedString(forRegionCode: code) ?? code
    }

    private func chooseCountry(_ code: String) {
        country = code
        let options = regions[code] ?? []
        region = options.first { $0 == weather.city?.region } ?? options.first ?? ""
        cities = []
        cityKey = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(L10n.tr("添加地点")).font(.system(size: 14, weight: .semibold))
            if failed {
                HStack {
                    Text(L10n.tr("城市列表加载失败"))
                    Button(L10n.tr("重试")) { failed = false; attempt += 1 }
                }
            } else if !country.isEmpty {
                VStack(spacing: 1) {
                    placeRow(L10n.tr("国家或地区"), value: countryName(country)) {
                        ForEach(countries, id: \.self) { code in
                            Button(countryName(code)) { if country != code { chooseCountry(code) } }
                        }
                    }
                    if let options = regions[country], options.count > 1 {
                        Divider()
                        placeRow(L10n.tr("省 / 州"), value: region.isEmpty ? L10n.tr("其他地区") : region) {
                            ForEach(options, id: \.self) { name in
                                Button(name.isEmpty ? L10n.tr("其他地区") : name) {
                                    if region != name { cities = []; cityKey = ""; region = name }
                                }
                            }
                        }
                    }
                    Divider()
                    placeRow(L10n.tr("城市"), value: selected?.name ?? "…") {
                        ForEach(cities, id: \.key) { value in
                            Button(value.name) { cityKey = value.key }
                        }
                    }
                }
                if let selected {
                    let exists = weather.existing(selected) != nil
                    if !exists && weather.saved.count >= CalendarWeather.limit {
                        Text(L10n.tr("已达 32 个地点，请先移除一个地点")).foregroundStyle(.secondary)
                    } else {
                        Button {
                            weather.select(selected)
                            adding = false
                        } label: {
                            Text(exists ? L10n.format("切换到%@", selected.name) : L10n.format("添加并切换到%@", selected.name))
                                .lineLimit(1).fontWeight(.medium).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .background(PluginPalette.accent, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }
            } else { ProgressView().controlSize(.small) }
        }
            .font(.system(size: 12))
            // Reserve the three menu rows and action while the two directory queries finish.
            .frame(maxWidth: .infinity, minHeight: 164, alignment: .topLeading)
            .padding(14)
            .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: 14))
            .task(id: attempt) { if countries.isEmpty { await loadRegions() } }
            .task(id: [country, region, String(attempt)]) {
                guard !country.isEmpty else { return }
                do {
                    let values: [WeatherCity] = try await CalendarWeatherAPI.places(.init(
                        action: "cities", zh: zh, country: country, region: region))
                    try Task.checkCancellation()
                    cities = values
                    cityKey = values.first(where: { weather.existing($0) == nil })?.key ?? values.first?.key ?? ""
                    failed = values.isEmpty
                } catch { if !Task.isCancelled { failed = true } }
            }
    }

    private func loadRegions() async {
        do {
            let rows: [[String]] = try await CalendarWeatherAPI.places(.init(action: "regions", zh: zh))
            try Task.checkCancellation()
            var groups: [String: [String]] = [:]
            for row in rows where row.count == 2 { groups[row[0], default: []].append(row[1]) }
            let names = groups.keys.map { ($0, countryName($0)) }
            countries = names.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
            for code in countries {
                groups[code]?.sort { !$0.isEmpty && ($1.isEmpty || $0.localizedStandardCompare($1) == .orderedAscending) }
            }
            regions = groups
            let preferred = [weather.city?.country, Locale.current.region?.identifier, "CN"].compactMap { $0 }
            chooseCountry(preferred.first(where: { groups[$0] != nil }) ?? countries.first ?? "")
            failed = countries.isEmpty
        } catch { if !Task.isCancelled { failed = true } }
    }

    private func placeRow<Content: View>(_ title: String, value: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Menu(content: content) {
                Text(value).fontWeight(.medium).lineLimit(1)
            }.menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize().frame(maxWidth: 180, alignment: .trailing)
        }.frame(height: 32)
    }
}
