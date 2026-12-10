import SwiftUI

struct ProtoLeftoverItem: Identifiable {
    let id: String
    let group: String
    let title: String
    let path: String
    let sizeText: String
    let sizeMB: Double
    let isSystemLevel: Bool
    var isSelected: Bool
}

struct ProtoPermissionItem: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let scopeLabel: String
    let canAutoReset: Bool
    var isSelected: Bool
}

struct AppUninstallerPrototypeView: View {
    @ObservedObject var state: PrototypeState

    @State private var selectedPreset = "Notion"
    @State private var sentinelEnabled = true
    @State private var autoResetTCC = true
    @State private var includeSystemLibrary = false
    @State private var cleanedMessage: String? = nil

    @State private var leftovers: [ProtoLeftoverItem] = [
        .init(
            id: "l1",
            group: "应用数据",
            title: "Application Support",
            path: "~/Library/Application Support/Notion",
            sizeText: "312.4 MB",
            sizeMB: 312.4,
            isSystemLevel: false,
            isSelected: true
        ),
        .init(
            id: "l2",
            group: "应用数据",
            title: "Preferences",
            path: "~/Library/Preferences/notion.id.plist",
            sizeText: "44 KB",
            sizeMB: 0.04,
            isSystemLevel: false,
            isSelected: true
        ),
        .init(
            id: "l3",
            group: "缓存与日志",
            title: "Caches",
            path: "~/Library/Caches/notion.id.ShipIt",
            sizeText: "96.2 MB",
            sizeMB: 96.2,
            isSystemLevel: false,
            isSelected: true
        ),
        .init(
            id: "l4",
            group: "缓存与日志",
            title: "Logs & HTTPStorages",
            path: "~/Library/Logs/Notion",
            sizeText: "18.4 MB",
            sizeMB: 18.4,
            isSystemLevel: false,
            isSelected: true
        ),
        .init(
            id: "l5",
            group: "启动项与后台代理",
            title: "LaunchAgent（自动 bootout）",
            path: "~/Library/LaunchAgents/notion.id.helper.plist",
            sizeText: "4 KB",
            sizeMB: 0.004,
            isSystemLevel: false,
            isSelected: true
        ),
    ]

    @State private var permissions: [ProtoPermissionItem] = [
        .init(id: "p1", name: "文件与文件夹（桌面 / 文稿）", symbol: "folder.badge.person.crop", scopeLabel: "tccutil 自动重置", canAutoReset: true, isSelected: true),
        .init(id: "p2", name: "摄像头与麦克风", symbol: "camera.fill", scopeLabel: "tccutil 自动重置", canAutoReset: true, isSelected: true),
        .init(id: "p3", name: "辅助功能", symbol: "accessibility", scopeLabel: "系统级 · 前往系统设置", canAutoReset: false, isSelected: false),
    ]

    private var selectedFilesCount: Int {
        leftovers.filter(\.isSelected).count
    }

    private var selectedTotalMB: Double {
        leftovers.filter(\.isSelected).reduce(0) { $0 + $1.sizeMB }
    }

    private var selectedPermissionsCount: Int {
        permissions.filter { $0.canAutoReset && $0.isSelected }.count
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            // 左侧：废纸篓卸载触发的独立浮窗卡片（1:1 真实弹窗尺寸与紧凑密度）
            uninstallSentinelPopupCard
                .frame(width: 560)
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)

            // 右侧：设置页中的「应用卸载清理」配置卡片
            uninstallSettingsCard
                .frame(maxWidth: .infinity)
                .prototypeStatus(.launched, highlightIterating: state.highlightIteratingOnly)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var uninstallSentinelPopupCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部应用头信息
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(colors: [Color.primary.opacity(0.12), Color.primary.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: selectedPreset == "Notion" ? "doc.richtext.fill" : "cursorarrow.rays")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(SettingsPalette.accent)
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(selectedPreset).app")
                            .font(.system(size: 14.5, weight: .semibold))
                        Text("已移入废纸篓")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                    Text(selectedPreset == "Notion" ? "notion.id · 检测到 \(leftovers.count) 处残留文件与 \(permissions.count) 项权限" : "com.todesktop.230313mzl4w4u92 · 检测到 \(leftovers.count) 处残留文件与 \(permissions.count) 项权限")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(String(format: "%.1f MB", selectedTotalMB))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(SettingsPalette.accent)
                    Text("可释放空间")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider().opacity(0.5)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(["应用数据", "缓存与日志", "启动项与后台代理"], id: \.self) { group in
                        let groupItems = leftovers.indices.filter { leftovers[$0].group == group }
                        if !groupItems.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(group)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(groupItems.count) 项")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                }
                                VStack(spacing: 0) {
                                    ForEach(Array(groupItems.enumerated()), id: \.element) { offset, idx in
                                        if offset > 0 { Divider().opacity(0.35).padding(.leading, 30) }
                                        leftoverRow(index: idx)
                                    }
                                }
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(FeaturePalette.border))
                            }
                        }
                    }

                    // 系统隐私权限区块
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("系统隐私权限（TCC）")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(permissions.count) 项")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(permissions.indices), id: \.self) { idx in
                                if idx > 0 { Divider().opacity(0.35).padding(.leading, 30) }
                                permissionRow(index: idx)
                            }
                        }
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(FeaturePalette.border))
                    }

                    if let msg = cleanedMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(msg)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.primary)
                            Spacer()
                            Button("重置演示") {
                                cleanedMessage = nil
                                for i in leftovers.indices { leftovers[i].isSelected = true }
                            }
                            .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()

            Divider().opacity(0.5)

            // 底部操作栏
            HStack(spacing: 8) {
                Button(selectedFilesCount == leftovers.count ? "取消全选" : "全选文件") {
                    let target = selectedFilesCount != leftovers.count
                    for i in leftovers.indices { leftovers[i].isSelected = target }
                }
                .font(.system(size: 11.5))

                Text("已选 \(selectedFilesCount) 文件 · \(selectedPermissionsCount) 权限")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("忽略") {
                    cleanedMessage = "已忽略本次残留清理，文件保持原状"
                }
                .buttonStyle(SettingsActionStyle())

                Button("移入废纸篓并重置权限") {
                    cleanedMessage = String(format: "已将 %d 处残留（%.1f MB）移入废纸篓，并重置 %d 项用户级隐私权限", selectedFilesCount, selectedTotalMB, selectedPermissionsCount)
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .disabled(selectedFilesCount == 0 && selectedPermissionsCount == 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .frame(height: 600)
        .featurePanelStyle()
        .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
    }

    private func leftoverRow(index: Int) -> some View {
        let item = leftovers[index]
        return HStack(spacing: 8) {
            Toggle("", isOn: $leftovers[index].isSelected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(item.path)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(item.sizeText)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)

            Image(systemName: "arrow.up.forward.square")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .help("在访达中显示")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func permissionRow(index: Int) -> some View {
        let item = permissions[index]
        return HStack(spacing: 8) {
            if item.canAutoReset {
                Toggle("", isOn: $permissions[index].isSelected)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            } else {
                Image(systemName: "lock.shield")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .frame(width: 14)
            }

            Image(systemName: item.symbol)
                .font(.system(size: 11.5))
                .foregroundStyle(item.canAutoReset ? SettingsPalette.accent : .orange)
                .frame(width: 16)

            Text(item.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(item.scopeLabel)
                .font(.system(size: 10))
                .foregroundStyle(item.canAutoReset ? Color.secondary : Color.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((item.canAutoReset ? Color.primary.opacity(0.06) : Color.orange.opacity(0.12)), in: Capsule())

            if !item.canAutoReset {
                Button("打开设置") {}
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(SettingsPalette.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var uninstallSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("应用卸载清理（设置 → 文件与 Finder）", systemImage: "trash.slash.fill")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                SettingsSegmentedPicker(
                    selection: $selectedPreset,
                    options: [
                        SettingsPickerOption("Notion", "示例：Notion"),
                        SettingsPickerOption("Cursor", "示例：Cursor"),
                    ],
                    compact: true
                )
            }

            VStack(spacing: 0) {
                settingToggleRow("废纸篓监听自动检测应用残留", isOn: $sentinelEnabled)
                Divider().opacity(0.4)
                settingToggleRow("自动检测并一键重置系统隐私权限（TCC）", isOn: $autoResetTCC)
                Divider().opacity(0.4)
                settingToggleRow("扫描 /Library 系统级目录（删除需管理员授权）", isOn: $includeSystemLibrary)
            }
            .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(FeaturePalette.border))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("权限与安全边界")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("完全磁盘访问已授权")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.green)
                    }
                }
                HStack(spacing: 8) {
                    badgeChip("仅移入废纸篓 · 可还原", icon: "arrow.uturn.backward.circle")
                    badgeChip("自动忽略 OneBoard 覆盖更新", icon: "checkmark.shield")
                    badgeChip("无残留时静默不弹窗", icon: "bell.slash")
                }
            }
            .padding(12)
            .featureCardStyle()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("忽略列表（不触发残留检测）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("添加应用…") {}
                        .font(.system(size: 11))
                }
                HStack(spacing: 6) {
                    ForEach(["OneBoard", "Xcode", "Docker"], id: \.self) { name in
                        HStack(spacing: 4) {
                            Text(name).font(.system(size: 11, weight: .medium))
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
            }
            .padding(12)
            .featureCardStyle()

            Spacer(minLength: 0)
        }
        .padding(16)
        .featureCardStyle()
    }

    private func settingToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func badgeChip(_ text: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(SettingsPalette.accent)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(SettingsPalette.accent.opacity(0.09), in: Capsule())
    }
}
