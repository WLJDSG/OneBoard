import SwiftUI

struct CaptureStatusBadge: View {
    let flow: CaptureFlow
    var selected = false
    private var failed: Bool { flow.hasFailure }
    var body: some View {
        Label(L10n.tr(flow.statusLabel), systemImage: flow.statusSymbol)
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(failed ? Color.orange : flow.completed == false || flow.isUnexecutedDraft ? SettingsPalette.muted : SettingsPalette.accent))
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
        if flow.replayOf != nil { return L10n.tr("重放") }
        return L10n.tr(flow.error == CaptureFlow.unexecutedDraftMarker ? "导入草稿" : "捕获")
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
                            Capsule().fill(SettingsPalette.accent.opacity(0.25))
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
    let flows: [CaptureFlow]
    @State private var differencesOnly = true
    var body: some View {
        if flows.count == 2 {
            let fields = CaptureComparison.fields(flows[0], flows[1])
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("\(fields.filter { $0.left != $0.right }.count) 项不同").foregroundStyle(.secondary)
                    Spacer()
                    Toggle("只看差异", isOn: $differencesOnly).toggleStyle(.switch).controlSize(.small)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(fields.filter { !differencesOnly || $0.left != $0.right }) { field in
                            VStack(alignment: .leading, spacing: 8) {
                                Label(field.name, systemImage: field.left == field.right ? "equal" : "arrow.left.arrow.right")
                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(field.left == field.right ? SettingsPalette.muted : SettingsPalette.accent)
                                HStack(alignment: .top, spacing: 16) {
                                    value(field.left)
                                    Divider()
                                    value(field.right)
                                }
                            }.padding(12).featureCardStyle()
                        }
                        if differencesOnly && fields.allSatisfy({ $0.left == $0.right }) { Text("请求与响应内容一致").foregroundStyle(.secondary).padding(24) }
                    }
                }
            }
        }
    }
    private func value(_ text: String) -> some View {
        Text(text.isEmpty ? "∅" : text).font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// 正文中的 JSON 先规范化，避免仅因格式和键顺序不同而产生伪差异。
enum CaptureComparison {
    struct Field: Identifiable {
        var name: String
        var left: String
        var right: String
        var id: String { name }
    }
    static func fields(_ a: CaptureFlow, _ b: CaptureFlow) -> [Field] {
        func header(_ values: [CaptureHeader]) -> String {
            // 同名 Header 的顺序和重复值保留。
            values.enumerated().sorted {
                let left = $0.element.name.lowercased(), right = $1.element.name.lowercased()
                return left == right ? $0.offset < $1.offset : left < right
            }.map { "\($0.element.name.lowercased()): \($0.element.value)" }.joined(separator: "\n")
        }
        return [
            Field(name: "方法", left: a.method, right: b.method),
            Field(name: "URL", left: a.url, right: b.url),
            Field(name: "状态", left: a.completed == false ? "进行中" : String(a.status), right: b.completed == false ? "进行中" : String(b.status)),
            Field(name: "耗时", left: "\(Int(a.duration)) ms", right: "\(Int(b.duration)) ms"),
            Field(name: "请求头", left: header(a.requestHeaders), right: header(b.requestHeaders)),
            Field(name: "请求正文", left: body(a.requestDecoded ?? a.requestBody), right: body(b.requestDecoded ?? b.requestBody)),
            Field(name: "响应头", left: header(a.responseHeaders), right: header(b.responseHeaders)),
            Field(name: "响应正文", left: body(a.responseDecoded ?? a.responseBody), right: body(b.responseDecoded ?? b.responseBody)),
            Field(name: "错误", left: a.error, right: b.error),
            Field(name: "正文完整性", left: a.truncated ? "已截断" : "完整", right: b.truncated ? "已截断" : "完整")
        ]
    }
    static func body(_ data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           let output = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]) {
            return String(decoding: output, as: UTF8.self)
        }
        // 二进制也保留完整区别，不将不同内容折叠成相同的占位文案。
        return String(data: data, encoding: .utf8) ?? "Base64\n" + data.base64EncodedString()
    }
}
