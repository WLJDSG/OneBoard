import SwiftUI

struct ClipboardAndShelfPrototypeView: View {
    @ObservedObject var state: PrototypeState

    var body: some View {
        VStack(spacing: 20) {
            SettingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索剪贴板（同时匹配文本与图片 OCR 文字）", text: $state.clipboardSearch)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                        Spacer()
                        SettingsSegmentedPicker(
                            selection: $state.clipboardFilter,
                            options: ["全部", "图片", "文本", "收藏", "模板"].map { SettingsPickerOption($0, $0) },
                            compact: true
                        )
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("图片 · OCR 已索引")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.indigo)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Color.indigo.opacity(0.12), in: Capsule())
                                Spacer()
                                Text("刚刚 · 终端").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Error: connect ECONNREFUSED 127.0.0.1:5432")
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.white)
                                Text("at TCPConnectWrap.afterConnect (net.js:1141)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 8))

                            HStack(spacing: 6) {
                                Button("贴图") { state.clipboardActionToast = "已以原图位图创建置顶贴图窗口" }
                                Button("二次标注") { state.clipboardActionToast = "已载入截图标注画布继续编辑" }
                                Button("复制文字") { state.clipboardActionToast = "已复制图中 OCR 文本" }
                                Button("AI 解释报错") { state.clipboardActionToast = "已携带原图打开工具箱 · AI 解释报错" }
                                    .buttonStyle(SettingsActionStyle(prominent: true))
                            }
                        }
                        .padding(12)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.accent.opacity(0.45)))
                        .newFeatureHighlight(state.highlightNewFeatures, badge: "模块二 · OCR 联动")

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("变量模板")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Color.orange.opacity(0.12), in: Capsule())
                                Spacer()
                                Text("永久保留").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Text("发布 {{版本号}} · 日期 {{date}}\n双击填写变量并粘贴至原应用")
                                .font(.system(size: 12, design: .monospaced))
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                            Divider().opacity(0.45)
                            Text("反馈：\(state.clipboardActionToast)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(width: 280, alignment: .leading)
                        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SettingsPalette.border))
                    }
                }
                .padding(16)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("顶部刘海文件暂存区（保留深色外壳与内凹肩线）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Text("全后台执行 · 不修改原文件 · 产物自动入暂存")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.65))
                }

                HStack(spacing: 10) {
                    ForEach(Array(state.shelfFiles.enumerated()), id: \.offset) { _, file in
                        shelfTile(name: file.name, meta: file.meta, isOutput: file.isOutput)
                    }
                }

                Divider().background(Color.white.opacity(0.15))

                HStack(spacing: 8) {
                    Button("一键打包 ZIP") {
                        state.shelfFiles = Array(state.shelfFiles.prefix(3)) + [("OneBoard_打包.zip", "打包产物 · 可直接拖出", true)]
                    }
                    Button("图片压缩 / 转 WebP") {
                        state.shelfFiles = Array(state.shelfFiles.prefix(3)) + [("2 张 WebP (75%)", "12.4 MB → 2.1 MB (-83%)", true)]
                    }
                    Button("批量清除 EXIF") {
                        state.shelfFiles = Array(state.shelfFiles.prefix(3)) + [("2 张去 EXIF 图", "已清除 GPS/相机元数据", true)]
                    }
                    Spacer()
                    Button("AirDrop") {}
                }
                .environment(\.colorScheme, .dark)
            }
            .padding(18)
            .background(Color(red: 0.10, green: 0.11, blue: 0.14), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.12)))
            .newFeatureHighlight(state.highlightNewFeatures, badge: "模块五 · 暂存批处理")
        }
        .padding(24)
    }

    private func shelfTile(name: String, meta: String, isOutput: Bool) -> some View {
        let accentGreen = Color(red: 0.43, green: 0.76, blue: 0.69)
        let titleColor: Color = isOutput ? accentGreen : .white
        let bgColor: Color = isOutput ? accentGreen.opacity(0.15) : Color.white.opacity(0.06)
        let strokeColor: Color = isOutput ? accentGreen.opacity(0.6) : Color.white.opacity(0.10)
        return VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
            Text(meta)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.72))
                .lineLimit(2)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(strokeColor))
    }
}
