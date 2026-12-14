import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 根据 JS 插件 `manifest.json` 的 `settingsPages.fields` 自动渲染的原生设置表单。
struct PluginSchemaSettingsView: View {
    let pluginID: String
    let page: OneBoardPluginSettingsPageManifest

    @ObservedObject private var pluginStore = InstalledPluginStore.shared
    @State private var fieldValues: [String: String] = [:]
    @State private var actionFeedback: String?
    @State private var actionIsError = false
    @State private var runningActionID: String?

    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 10) {
                    SettingsBadgeIcon(
                        symbol: page.icon ?? "puzzlepiece.extension.fill",
                        color: SettingsPalette.accent,
                        size: 28
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.title)
                            .font(.system(size: 13.5, weight: .semibold))
                        if let subtitle = page.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }

            ForEach(groupedSections) { group in
                Section {
                    ForEach(group.fields) { field in
                        fieldRow(field)
                    }
                } header: {
                    if let header = group.header, !header.isEmpty {
                        Text(header)
                    }
                }
            }

            if let actionFeedback {
                Section {
                    Text(actionFeedback)
                        .font(.system(size: 12))
                        .foregroundStyle(actionIsError ? Color.red : SettingsPalette.accent)
                }
            }
        }
        .onAppear {
            loadInitialValues()
        }
    }

    private struct FieldSectionGroup: Identifiable {
        let id: String
        let header: String?
        let fields: [OneBoardPluginSettingsFieldManifest]
    }

    private var groupedSections: [FieldSectionGroup] {
        let allFields = page.fields ?? []
        var groups: [FieldSectionGroup] = []
        var currentHeader: String?
        var currentFields: [OneBoardPluginSettingsFieldManifest] = []

        for field in allFields {
            if field.kind == .section {
                if !currentFields.isEmpty {
                    groups.append(FieldSectionGroup(id: "sec-\(groups.count)", header: currentHeader, fields: currentFields))
                    currentFields = []
                }
                currentHeader = field.title
            } else {
                currentFields.append(field)
            }
        }
        if !currentFields.isEmpty {
            groups.append(FieldSectionGroup(id: "sec-\(groups.count)", header: currentHeader, fields: currentFields))
        }
        return groups
    }

    @ViewBuilder
    private func fieldRow(_ field: OneBoardPluginSettingsFieldManifest) -> some View {
        switch field.kind {
        case .section:
            EmptyView()
        case .toggle:
            Toggle(
                isOn: Binding(
                    get: { boolValue(for: field) },
                    set: { setValue($0 ? "true" : "false", for: field.id) }
                )
            ) {
                fieldLabel(field)
            }
        case .text:
            LabeledContent {
                TextField(field.placeholder ?? "", text: stringBinding(for: field))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            } label: {
                fieldLabel(field)
            }
        case .number:
            let minVal = field.minValue ?? 0
            let maxVal = field.maxValue ?? 10000
            let stepVal = field.step ?? 1
            HStack {
                fieldLabel(field)
                Spacer()
                Stepper(
                    value: Binding(
                        get: { doubleValue(for: field) },
                        set: { setValue(Self.formatNumber($0), for: field.id) }
                    ),
                    in: minVal...maxVal,
                    step: stepVal
                ) {
                    Text(Self.formatNumber(doubleValue(for: field)))
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        case .select:
            let options = (field.options ?? []).map { SettingsPickerOption($0.value, $0.label) }
            if !options.isEmpty {
                SettingsDropdownPicker(
                    title: field.title,
                    selection: stringBinding(for: field),
                    options: options
                )
            }
        case .button:
            HStack {
                fieldLabel(field)
                Spacer()
                Button(field.placeholder ?? field.title) {
                    triggerAction(field.id)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .disabled(runningActionID == field.id)
            }
        }
    }

    @ViewBuilder
    private func fieldLabel(_ field: OneBoardPluginSettingsFieldManifest) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(field.title)
                .font(.system(size: 13))
            if let desc = field.description, !desc.isEmpty {
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadInitialValues() {
        var loaded: [String: String] = [:]
        for field in page.fields ?? [] where field.kind != .section && field.kind != .button {
            if let saved = pluginStore.readJSPluginConfig(pluginID: pluginID, key: field.id) {
                loaded[field.id] = saved
            } else if let def = field.defaultValue {
                loaded[field.id] = def
            }
        }
        fieldValues = loaded
    }

    private func stringBinding(for field: OneBoardPluginSettingsFieldManifest) -> Binding<String> {
        Binding(
            get: { fieldValues[field.id] ?? field.defaultValue ?? "" },
            set: { setValue($0, for: field.id) }
        )
    }

    private func boolValue(for field: OneBoardPluginSettingsFieldManifest) -> Bool {
        let raw = (fieldValues[field.id] ?? field.defaultValue ?? "false").lowercased()
        return raw == "true" || raw == "1" || raw == "yes"
    }

    private func doubleValue(for field: OneBoardPluginSettingsFieldManifest) -> Double {
        let raw = fieldValues[field.id] ?? field.defaultValue ?? "0"
        return Double(raw) ?? (field.minValue ?? 0)
    }

    private func setValue(_ value: String, for key: String) {
        fieldValues[key] = value
        pluginStore.writeJSPluginConfig(pluginID: pluginID, key: key, value: value)
    }

    private func triggerAction(_ actionID: String) {
        runningActionID = actionID
        actionFeedback = nil
        Task {
            do {
                let output = try await pluginStore.invokeJSPluginAction(pluginID: pluginID, actionID: actionID)
                runningActionID = nil
                actionIsError = false
                actionFeedback = output.isEmpty ? L10n.tr("已执行") : output
            } catch {
                runningActionID = nil
                actionIsError = true
                actionFeedback = error.localizedDescription
            }
        }
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
    }
}
