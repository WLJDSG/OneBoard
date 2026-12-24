import SwiftUI
import OneBoardCore
import OneBoardDesignSystem

extension ToolAccessPage {
    func requestCard(_ draft: AccessRequest) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    clientLabel(draft.client)
                    Spacer()
                    countdown(draft.expires)
                }
                Divider()
                grants(draft)
            }.padding(16)
        }
    }

    private func rejectButton(_ draft: AccessRequest) -> some View {
        Button(draft.editing ? L10n.tr("取消") : L10n.tr("拒绝")) { model.reject(draft.id) }
            .keyboardShortcut(.cancelAction).accessibilityIdentifier("access.reject")
    }

    private func grants(_ draft: AccessRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading(draft.editing ? L10n.tr("管理权限") : L10n.tr("选择允许使用的工具"))
                Spacer()
                if draft.client.verified {
                    SettingsSegmentedPicker(title: L10n.tr("有效期"), selection: Binding(
                        get: { draft.grant.minutes }, set: { value in model.update(draft.id) { $0.minutes = value } }),
                        options: [SettingsPickerOption(false, L10n.tr("本次连接")), SettingsPickerOption(true, L10n.tr("15 分钟"))],
                        compact: true)
                } else { Text(L10n.tr("仅本次连接")).foregroundStyle(.secondary) }
            }
            if draft.eligible.isEmpty {
                Text(L10n.tr("请在插件中安装并启用文本工具，再重新连接。")).foregroundStyle(.secondary)
            }
            ForEach(AccessTool.allCases.filter(draft.eligible.contains)) { tool in
                toolRow(tool, draft)
            }
            if draft.client.verified && draft.grant.tools.contains(.create) && !draft.grant.minutes {
                Toggle(L10n.tr("记住此客户端的新建待办权限（仅本机）"), isOn: Binding(
                    get: { draft.grant.rememberCreation },
                    set: { value in model.update(draft.id) { $0.rememberCreation = value } }))
                    .accessibilityIdentifier("access.rememberCreate")
            }
            if draft.grant.needsItem { itemScope(draft) }
            if !draft.grant.tools.isDisjoint(with: [.read, .plugins]) {
                Label(L10n.format("“%@”会收到所选数据，并可能将其发送到云端。", draft.client.title),
                      systemImage: "arrow.up.right.square")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text(L10n.format("已选 %@ 项", String(draft.grant.tools.count))).foregroundStyle(.secondary)
                Spacer()
                rejectButton(draft)
                Button(draft.editing ? L10n.tr("保存权限") : L10n.tr("授权并连接")) { model.grant(draft.id) }
                    .buttonStyle(SettingsActionStyle(prominent: true)).disabled(!draft.canGrant)
                    .accessibilityIdentifier("access.grant")
            }
        }
    }

    @ViewBuilder private func itemScope(_ draft: AccessRequest) -> some View {
        if draft.items.isEmpty {
            Text(L10n.tr("此客户端还没有创建待办。可先授权新建，再到“管理权限”中选择记录。"))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            HStack {
                Text(L10n.tr("本地清单 · 允许访问的待办"))
                Spacer()
                SettingsDropdownPicker(selection: Binding(
                    get: { draft.grant.item?.id ?? "" },
                    set: { key in model.update(draft.id) { $0.item = draft.items.first { $0.id == key } } }),
                    options: [SettingsPickerOption("", L10n.tr("所有由该客户端创建的待办（需确认）"))] + draft.items.map {
                        SettingsPickerOption($0.id, String($0.id.prefix(6)) + " · " + $0.title)
                    }, width: 290, compact: true)
            }
        }
    }

    private func toolRow(_ tool: AccessTool, _ draft: AccessRequest) -> some View {
        HStack(spacing: 12) {
            Toggle(tool.title, isOn: Binding(
                get: { draft.grant.tools.contains(tool) },
                set: { selected in
                    model.update(draft.id) {
                        if selected { $0.tools.insert(tool) } else { $0.tools.remove(tool) }
                    }
                }))
                .toggleStyle(.checkbox).labelsHidden()
                .accessibilityIdentifier("access.tool." + tool.rawValue)
            Image(systemName: tool.icon).foregroundStyle(SettingsPalette.accent).frame(width: 22)
            Text(tool.title).fontWeight(.medium)
            Text(tool.details).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if (tool == .create && !draft.grant.rememberCreation) || tool == .read {
                Text(L10n.tr("首次确认")).font(.caption).foregroundStyle(.secondary)
            } else if tool == .complete {
                Text(L10n.tr("逐次确认")).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 7)
    }

    func confirmationCard(_ call: AccessConfirmation) -> some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    SettingsBadgeIcon(
                        symbol: call.client.verified ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: call.client.verified ? SettingsPalette.accent : SettingsPalette.warning,
                        size: 34
                    )
                    clientLabel(call.client)
                    Spacer()
                    countdown(call.expires)
                }
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: call.tool.icon)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(SettingsPalette.accent)
                        .frame(width: 28, height: 28)
                        .background(SettingsPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    heading(call.tool == .read
                            ? L10n.tr("读取 1 条待办")
                            : (call.tool == .create
                               ? L10n.tr("新建 1 条待办")
                               : (call.tool == .complete
                                  ? (call.completed.map { $0 ? L10n.tr("将 1 条待办标为已完成") : L10n.tr("将 1 条待办改为未完成") }
                                     ?? L10n.tr("更改完成状态"))
                                  : call.tool.title)))
                    Spacer()
                    Text(call.canRemember ? L10n.tr("需确认") : L10n.tr("高风险"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(call.canRemember ? Color.secondary : SettingsPalette.warning)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (call.canRemember ? SettingsPalette.hover : SettingsPalette.warning.opacity(0.12)),
                            in: Capsule()
                        )
                }
                confirmationPreview(call)
                HStack(spacing: 8) {
                    Label(
                        call.tool == .read
                            ? L10n.tr("所选待办内容将返回给该客户端。")
                            : ((call.tool == .create || call.tool == .complete)
                               ? (call.sync ? L10n.tr("已开启提醒事项同步，变更可能同步到其他设备。") : L10n.tr("写入本地待办清单。"))
                               : (call.canRemember ? L10n.tr("可在本次连接内记住此操作。") : L10n.tr("此操作属于敏感或高危操作，仅本次允许。"))),
                        systemImage: call.canRemember ? "info.circle" : "exclamationmark.triangle"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    Spacer(minLength: 10)
                    HStack(spacing: 8) {
                        Button(L10n.tr("拒绝")) { model.resolve(call.id, allow: false) }
                            .buttonStyle(SettingsActionStyle(prominent: false))
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("access.refuse")
                        if call.canRemember {
                            Button(L10n.tr("本次连接记住")) { model.resolve(call.id, allow: true, rememberSession: true) }
                                .buttonStyle(SettingsActionStyle(prominent: false))
                                .accessibilityIdentifier("access.allowSession")
                        }
                        Button(L10n.tr("允许一次")) { model.resolve(call.id, allow: true) }
                            .buttonStyle(SettingsActionStyle(prominent: true))
                            .accessibilityIdentifier("access.allowOnce")
                    }
                    .fixedSize()
                }
            }.padding(16)
        }
    }

    @ViewBuilder
    private func confirmationPreview(_ call: AccessConfirmation) -> some View {
        ScrollView {
            if !call.details.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(call.details) { field in
                        if field.isPath {
                            let url = URL(fileURLWithPath: field.value)
                            let name = url.lastPathComponent.isEmpty ? field.value : url.lastPathComponent
                            let parent = url.deletingLastPathComponent().path
                            HStack(alignment: .top, spacing: 10) {
                                Text(field.label)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .trailing)
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "doc")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(SettingsPalette.accent)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: name)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                        if !parent.isEmpty && parent != "." && parent != field.value {
                                            Text(verbatim: parent)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .textSelection(.enabled)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            HStack(alignment: .top, spacing: 10) {
                                Text(field.label)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .trailing)
                                Text(verbatim: field.value)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: call.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
            }
        }
        .frame(maxHeight: 160)
        .hideAppKitScrollIndicators()
        .background(SettingsPalette.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(SettingsPalette.border, lineWidth: 1)
        )
    }
}

private extension AccessTool {
    var icon: String {
        switch self {
        case .format, .textTransform, .textOpenTool: "curlybraces"
        case .plugins: "puzzlepiece.extension"
        case .read, .todoList: "list.bullet"
        case .create: "plus.circle"
        case .complete: "checkmark.circle"
        case .calendarInfo, .calendarOpen: "calendar"
        case .clipboardSearch, .clipboardOpen: "doc.on.clipboard"
        case .screenshotOCR, .screenshotCapture, .screenshotTranslate: "camera.viewfinder"
        case .fileArchiveList, .fileProcessOpen: "doc.zipper"
        case .stagingOpen, .transferOpen: "tray.and.arrow.up"
        case .finderStatus: "folder"
        case .launcherSearch, .launcherOpen: "magnifyingglass"
        case .knowledgeSearch, .knowledgeOpen: "books.vertical"
        case .screenMemoryStatus, .screenMemoryOpen: "clock.arrow.circlepath"
        case .aiStatus, .aiOpen: "sparkles"
        case .systemStatus: "cpu"
        case .themeList, .themeOpen: "paintbrush"
        case .appsList, .appsOpen: "app.badge"
        case .gatewayStatus, .gatewayOpen: "network"
        case .captureStatus, .captureOpen: "waveform.path.ecg"
        case .remoteStatus, .remoteOpen: "desktopcomputer"
        case .scrollingStatus, .scrollingSetEnabled: "computermouse"
        case .textCapabilities: "text.alignleft"
        case .textQR: "qrcode"
        case .weatherPlaces, .weatherForecast: "cloud.sun"
        case .stagingAdd: "tray.and.arrow.down"
        case .transferStatus: "arrow.left.arrow.right"
        case .systemMetrics, .systemPanel: "cpu"
        case .screenMemoryState: "clock.arrow.circlepath"
        case .gatewayHealth: "network"
        case .captureState: "waveform.path.ecg"
        case .remoteState: "desktopcomputer"
        case .accessSelf, .settingsPages, .shortcutsList, .menuLayout, .servicesHealth, .storageSummary, .updatesState, .syncState, .pluginDetail, .shortcutCheck: "slider.horizontal.3"
        case .jobStatus, .jobCancel: "hourglass"
        default: "slider.horizontal.3"
        }
    }
    var details: String {
        switch self {
        case .format: L10n.tr("整理客户端提交的文本")
        case .plugins: L10n.tr("返回已安装插件的标识、版本和启用状态")
        case .read: L10n.tr("返回所选待办的内容、编号、状态和版本")
        case .create: L10n.tr("在本地清单中添加一项")
        case .complete: L10n.tr("更改所选待办的完成状态")
        default: title
        }
    }
}
