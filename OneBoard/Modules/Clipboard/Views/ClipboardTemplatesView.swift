import SwiftUI

struct ClipboardTemplatesView: View {
    @ObservedObject var clipboard: ClipboardListViewModel
    let search: String
    @State private var templates: [ClipboardTemplate] = []
    @State private var draft: ClipboardTemplate?
    @State private var selected: ClipboardTemplate?
    @State private var values: [String: String] = [:]
    @State private var error: String?
    @State private var group = L10n.tr("全部")
    private let store = ClipboardTemplateStore()
    private var filtered: [ClipboardTemplate] {
        templates.filter { (group == L10n.tr("全部") || $0.groupName == group) && (search.isEmpty || ($0.title + $0.groupName + $0.content).localizedCaseInsensitiveContains(search)) }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(L10n.tr("分组")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                SettingsDropdownPicker(
                    selection: $group,
                    options: [SettingsPickerOption(L10n.tr("全部"), L10n.tr("全部"))]
                        + Array(Set(templates.map(\.groupName))).sorted().map { SettingsPickerOption($0, $0) },
                    width: 160
                )
                Spacer()
                Button(L10n.tr("新建模板")) { draft = ClipboardTemplate(title: "", content: "") }
            }
            HSplitView {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            Button { selected = item; values = [:] } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.headline)
                                    Text(item.groupName).font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }.buttonStyle(FeatureSelectionStyle(selected: selected?.id == item.id))
                        }
                        if filtered.isEmpty { Text(L10n.tr("暂无模板，点击新建开始")).foregroundStyle(.secondary).padding() }
                    }
                }.frame(minWidth: 200, idealWidth: 230)
                if let item = selected {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(item.title).font(.headline)
                            Spacer()
                            Button(L10n.tr("编辑")) { draft = item }
                            Button(L10n.tr("删除")) {
                                Task {
                                    do { try await store.delete(item.id); selected = nil; await reload() }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(item.variables.filter { ![L10n.tr("日期"), L10n.tr("时间")].contains($0) }, id: \.self) { name in
                                    TextField(name, text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                                }
                                Text(preview(item)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(8)
                        }.featureCardStyle()
                        HStack {
                            Spacer()
                            Button(L10n.tr("复制")) { use(item, paste: false) }
                            Button(L10n.tr("粘贴到原应用")) { use(item, paste: true) }.buttonStyle(SettingsActionStyle(prominent: true))
                        }
                    }.padding(.leading, 12).frame(minWidth: 330)
                } else {
                    FeatureEmptyState(title: L10n.tr("常用模板"), subtitle: L10n.tr("支持 {{项目名}} 等自定义变量；{{日期}} 和 {{时间}} 自动填写"), icon: "text.badge.star")
                }
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
        }.padding(14)
        .task { await reload() }
        .sheet(item: $draft) { item in ClipboardTemplateEditor(template: item) { await reload() } }
    }

    private func preview(_ item: ClipboardTemplate) -> String { (try? item.render(values: values)) ?? item.content }
    private func use(_ item: ClipboardTemplate, paste: Bool) {
        do {
            let text = try item.render(values: values)
            let entry = ClipboardEntry(contentType: "text", plainText: text, data: Data(text.utf8))
            if paste { clipboard.selectAndPaste(entry) } else { clipboard.copy(entry) }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func reload() async {
        do {
            templates = try await store.all()
            if let id = selected?.id { selected = templates.first { $0.id == id } }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct ClipboardTemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var template: ClipboardTemplate
    var onSaved: () async -> Void = {}
    @State private var error: String?
    @State private var saving = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("常用模板")).font(.headline)
            TextField(L10n.tr("模板名称"), text: $template.title)
            TextField(L10n.tr("分组"), text: $template.groupName)
            Text(L10n.tr("使用 {{变量名}} 插入待填写内容；{{日期}}、{{时间}} 自动生成")).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $template.content).font(.system(.body, design: .monospaced)).frame(minHeight: 200)
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button(L10n.tr("取消")) { dismiss() }.disabled(saving)
                Button(L10n.tr("保存")) {
                    saving = true
                    Task {
                        do { try await ClipboardTemplateStore().save(template); await onSaved(); dismiss() }
                        catch { self.error = error.localizedDescription; saving = false }
                    }
                }.buttonStyle(SettingsActionStyle(prominent: true)).disabled(saving)
            }
        }.padding(20).frame(width: 520).featurePanelStyle()
    }
}
