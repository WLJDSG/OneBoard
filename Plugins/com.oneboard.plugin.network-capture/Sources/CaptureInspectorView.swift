import SwiftUI

struct CaptureStatusBadge: View {
    let flow: CaptureFlow
    var selected = false
    private var failed: Bool { flow.hasFailure }
    var body: some View {
        Label(PluginHostBridge.localize(flow.statusLabel), systemImage: flow.statusSymbol)
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(failed ? Color.orange : flow.completed == false || flow.isUnexecutedDraft ? PluginPalette.muted : PluginPalette.accent))
    }
}

struct CaptureHeaderGrid: View {
    let headers: [CaptureHeader]
    var body: some View {
        if headers.isEmpty { Text("无").foregroundStyle(.tertiary) }
        else {
            Grid(alignment: .topLeading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    GridRow {
                        Text(header.name).foregroundStyle(.secondary).frame(width: 155, alignment: .leading)
                        Text(header.value).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        }
    }
}

struct CaptureMessageInspector: NSViewRepresentable, Equatable {
    let flow: CaptureFlow
    let request: Bool
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.flow == rhs.flow && lhs.request == rhs.request }
    func makeNSView(context: Context) -> CaptureMessageInspectorView { CaptureMessageInspectorView() }
    func updateNSView(_ view: CaptureMessageInspectorView, context: Context) { view.update(flow: flow, request: request) }
}

struct CaptureOverview: View {
    let flow: CaptureFlow
    var sourceLabel: String {
        if flow.replayOf != nil { return PluginHostBridge.localize("重放") }
        return PluginHostBridge.localize(flow.error == CaptureFlow.unexecutedDraftMarker ? "导入草稿" : "捕获")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 28) {
                metric("状态") { CaptureStatusBadge(flow: flow) }
                metric("总耗时") { Text("\(Int(flow.duration)) ms").monospacedDigit() }
                metric("响应大小") { Text(ByteCountFormatter.string(fromByteCount: Int64(flow.responseBytes), countStyle: .file)) }
                metric("协议") { Text(flow.protocol) }
            }
            Divider()
            CaptureHeaderGrid(headers: [
                .init(name: "时间", value: Date(timeIntervalSince1970: flow.timestamp).formatted()),
                .init(name: "来源", value: sourceLabel),
                .init(name: "Content-Type", value: flow.contentType.isEmpty ? "未提供" : flow.contentType)
            ])
            if !flow.error.isEmpty {
                Label(flow.error, systemImage: flow.isUnexecutedDraft ? "doc.text" : "exclamationmark.circle")
                    .foregroundStyle(flow.isUnexecutedDraft ? Color.secondary : Color.orange).textSelection(.enabled)
            }
            if let timings = flow.timings, !timings.isEmpty {
                Divider()
                Text("连接与传输耗时").fontWeight(.semibold)
                ForEach(timings.keys.sorted(), id: \.self) { key in
                    HStack(spacing: 12) {
                        Text(key).frame(width: 120, alignment: .leading).foregroundStyle(.secondary)
                        GeometryReader { geometry in
                            Capsule().fill(PluginPalette.accent.opacity(0.25))
                                .frame(width: max(2, geometry.size.width * min(1, max(0, timings[key] ?? 0) / max(1, timings.values.max() ?? 1))))
                        }.frame(height: 5)
                        Text("\(Int(timings[key] ?? 0)) ms").monospacedDigit().frame(width: 70, alignment: .trailing)
                    }.font(.system(size: 11))
                }
            }
        }
    }
    private func metric<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            content().font(.system(size: 12, weight: .medium))
        }
    }
}

struct CaptureComparisonView: View {
    enum DiffTab: String, CaseIterable, Identifiable {
        case responseBody = "响应正文"
        case requestBody = "请求正文"
        case headers = "请求/响应头"
        case overview = "概览对比"
        var id: String { rawValue }
    }

    let flows: [CaptureFlow]
    var onExplainWithAI: ((String) -> Void)? = nil
    @State private var selectedTab: DiffTab = .responseBody
    @State private var ignoreNoiseFields = true
    @State private var changesOnly = false
    @State private var copiedUnified = false

    var body: some View {
        if flows.count == 2 {
            let leftFlow = flows[0]
            let rightFlow = flows[1]
            let pair = formattedTexts(left: leftFlow, right: rightFlow)
            let diffResult = TextDiffService.diff(original: pair.left, modified: pair.right)
            let visibleLines = changesOnly ? diffResult.lines.filter { $0.kind != .context } : diffResult.lines

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    flowPill(label: "A", flow: leftFlow, accent: Color.red)
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    flowPill(label: "B", flow: rightFlow, accent: Color.green)
                }

                HStack(spacing: 10) {
                    PluginSegmentedPicker(
                        selection: $selectedTab,
                        options: DiffTab.allCases.map { PluginPickerOption($0, PluginHostBridge.localize($0.rawValue)) },
                        compact: true
                    )

                    Spacer(minLength: 4)

                    if selectedTab != .overview {
                        Toggle(PluginHostBridge.localize("忽略动态噪点"), isOn: $ignoreNoiseFields)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help(PluginHostBridge.localize("自动屏蔽 timestamp / ts / requestId / traceId / Date / ETag 等动态字段"))
                        Toggle(PluginHostBridge.localize("仅看差异行"), isOn: $changesOnly)
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                    }
                }

                if selectedTab == .overview {
                    overviewDiffView(left: leftFlow, right: rightFlow)
                } else {
                    HStack(spacing: 8) {
                        Text("+\(diffResult.addedCount)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.green.opacity(0.12), in: Capsule())
                        Text("-\(diffResult.removedCount)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.red.opacity(0.12), in: Capsule())
                        if diffResult.addedCount == 0 && diffResult.removedCount == 0 {
                            Text(PluginHostBridge.localize("当前视图完全一致"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(copiedUnified ? PluginHostBridge.localize("已复制 Diff") : PluginHostBridge.localize("复制 Unified Diff")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(diffResult.unifiedText, forType: .string)
                            copiedUnified = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedUnified = false }
                        }
                        if let onExplainWithAI {
                            Button {
                                onExplainWithAI(diffResult.unifiedText)
                            } label: {
                                Label(PluginHostBridge.localize("AI 解释变化"), systemImage: "sparkles")
                            }
                            .buttonStyle(PluginActionStyle(prominent: true))
                            .disabled(diffResult.addedCount == 0 && diffResult.removedCount == 0)
                        }
                    }

                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if visibleLines.isEmpty {
                                Text(PluginHostBridge.localize("没有差异行"))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .padding(24)
                            } else {
                                ForEach(visibleLines) { line in
                                    HStack(spacing: 8) {
                                        Text(line.oldLineNumber.map(String.init) ?? "")
                                            .frame(width: 34, alignment: .trailing)
                                            .foregroundStyle(.tertiary)
                                        Text(line.newLineNumber.map(String.init) ?? "")
                                            .frame(width: 34, alignment: .trailing)
                                            .foregroundStyle(.tertiary)
                                        Text(prefix(for: line.kind))
                                            .frame(width: 12, alignment: .center)
                                            .foregroundStyle(foreground(for: line.kind))
                                        Text(line.text)
                                            .foregroundStyle(line.kind == .context ? .primary : foreground(for: line.kind))
                                            .textSelection(.enabled)
                                    }
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(background(for: line.kind))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PluginPalette.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(PluginPalette.border))
                }
            }
        }
    }

    private func flowPill(label: String, flow: CaptureFlow, accent: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(accent.opacity(0.85), in: Circle())
            Text(flow.method)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(PluginPalette.accent)
            Text(flow.path.isEmpty ? flow.url : flow.path)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(flow.completed == false ? "—" : "\(flow.status)")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(flow.hasFailure ? .orange : PluginPalette.teal)
            Text("\(Int(flow.duration))ms")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .featureCardStyle()
    }

    private func overviewDiffView(left: CaptureFlow, right: CaptureFlow) -> some View {
        let fields = CaptureComparison.fields(left, right)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(fields) { field in
                    VStack(alignment: .leading, spacing: 6) {
                        Label(PluginHostBridge.localize(field.name), systemImage: field.left == field.right ? "equal" : "arrow.left.arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(field.left == field.right ? PluginPalette.muted : PluginPalette.accent)
                        HStack(alignment: .top, spacing: 12) {
                            Text(field.left.isEmpty ? "∅" : field.left)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            Divider()
                            Text(field.right.isEmpty ? "∅" : field.right)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                    .padding(10)
                    .featureCardStyle()
                }
            }
        }
    }

    private func formattedTexts(left: CaptureFlow, right: CaptureFlow) -> (left: String, right: String) {
        switch selectedTab {
        case .responseBody:
            return (
                CaptureComparison.body(left.responseDecoded ?? left.responseBody, stripNoise: ignoreNoiseFields),
                CaptureComparison.body(right.responseDecoded ?? right.responseBody, stripNoise: ignoreNoiseFields)
            )
        case .requestBody:
            return (
                CaptureComparison.body(left.requestDecoded ?? left.requestBody, stripNoise: ignoreNoiseFields),
                CaptureComparison.body(right.requestDecoded ?? right.requestBody, stripNoise: ignoreNoiseFields)
            )
        case .headers:
            let l = CaptureComparison.formatHeaders(request: left.requestHeaders, response: left.responseHeaders, stripNoise: ignoreNoiseFields)
            let r = CaptureComparison.formatHeaders(request: right.requestHeaders, response: right.responseHeaders, stripNoise: ignoreNoiseFields)
            return (l, r)
        case .overview:
            return ("", "")
        }
    }

    private func prefix(for kind: TextDiffLine.Kind) -> String {
        switch kind {
        case .added: return "+"
        case .removed: return "-"
        case .context: return " "
        }
    }

    private func foreground(for kind: TextDiffLine.Kind) -> Color {
        switch kind {
        case .added: return .green
        case .removed: return .red
        case .context: return .secondary
        }
    }

    private func background(for kind: TextDiffLine.Kind) -> Color {
        switch kind {
        case .added: return Color.green.opacity(0.10)
        case .removed: return Color.red.opacity(0.10)
        case .context: return .clear
        }
    }
}

/// 正文中的 JSON 先规范化（键排序 + 可选动态噪点字段屏蔽），避免因键顺序或时间戳产生伪差异。
enum CaptureComparison {
    struct Field: Identifiable {
        var name: String
        var left: String
        var right: String
        var id: String { name }
    }

    private static let noiseJSONKeys: Set<String> = [
        "timestamp", "ts", "time", "requestid", "request_id", "traceid", "trace_id", "spanid", "span_id", "nonce"
    ]

    private static let noiseHeaderKeys: Set<String> = [
        "date", "etag", "x-request-id", "x-trace-id", "x-amzn-trace-id", "cf-ray", "age", "expires"
    ]

    static func fields(_ a: CaptureFlow, _ b: CaptureFlow) -> [Field] {
        return [
            Field(name: "方法", left: a.method, right: b.method),
            Field(name: "URL", left: a.url, right: b.url),
            Field(name: "状态", left: a.completed == false ? "进行中" : String(a.status), right: b.completed == false ? "进行中" : String(b.status)),
            Field(name: "耗时", left: "\(Int(a.duration)) ms", right: "\(Int(b.duration)) ms"),
            Field(name: "请求头", left: formatHeaderList(a.requestHeaders, stripNoise: false), right: formatHeaderList(b.requestHeaders, stripNoise: false)),
            Field(name: "请求正文", left: body(a.requestDecoded ?? a.requestBody), right: body(b.requestDecoded ?? b.requestBody)),
            Field(name: "响应头", left: formatHeaderList(a.responseHeaders, stripNoise: false), right: formatHeaderList(b.responseHeaders, stripNoise: false)),
            Field(name: "响应正文", left: body(a.responseDecoded ?? a.responseBody), right: body(b.responseDecoded ?? b.responseBody)),
            Field(name: "错误", left: a.error, right: b.error),
            Field(name: "正文完整性", left: a.truncated ? "已截断" : "完整", right: b.truncated ? "已截断" : "完整")
        ]
    }

    static func formatHeaders(request: [CaptureHeader], response: [CaptureHeader], stripNoise: Bool) -> String {
        let reqText = formatHeaderList(request, stripNoise: stripNoise)
        let resText = formatHeaderList(response, stripNoise: stripNoise)
        return "[Request Headers]\n\(reqText)\n\n[Response Headers]\n\(resText)"
    }

    private static func formatHeaderList(_ values: [CaptureHeader], stripNoise: Bool) -> String {
        values.enumerated()
            .filter { !stripNoise || !noiseHeaderKeys.contains($0.element.name.lowercased()) }
            .sorted {
                let left = $0.element.name.lowercased(), right = $1.element.name.lowercased()
                return left == right ? $0.offset < $1.offset : left < right
            }
            .map { "\($0.element.name.lowercased()): \($0.element.value)" }
            .joined(separator: "\n")
    }

    static func body(_ data: Data, stripNoise: Bool = false) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            let normalized = stripNoise ? stripNoiseFromJSON(object) : object
            if let output = try? JSONSerialization.data(withJSONObject: normalized, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]) {
                return String(decoding: output, as: UTF8.self)
            }
        }
        // 二进制也保留完整区别，不将不同内容折叠成相同的占位文案。
        return String(data: data, encoding: .utf8) ?? "Base64\n" + data.base64EncodedString()
    }

    private static func stripNoiseFromJSON(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var filtered: [String: Any] = [:]
            for (k, v) in dict {
                if noiseJSONKeys.contains(k.lowercased()) {
                    filtered[k] = "<ignored>"
                } else {
                    filtered[k] = stripNoiseFromJSON(v)
                }
            }
            return filtered
        }
        if let array = value as? [Any] {
            return array.map { stripNoiseFromJSON($0) }
        }
        return value
    }
}
