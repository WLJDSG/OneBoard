import OneBoardCore
import OneBoardPersistence
import OneBoardDesignSystem
import SwiftUI

struct CryptoKeyRecordsView: View {
    let apply: (SavedCryptoKey, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var records: [SavedCryptoKey] = []
    @State private var selected: SavedCryptoKey?
    @State private var deleting: SavedCryptoKey?
    @State private var search = ""
    @State private var error: String?
    @State private var loading = true
    @State private var limit = CryptoKeyStore.retentionLimit()
    private let store = CryptoKeyStore()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.tr("密钥记录")).font(.headline)
                Text("\(records.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(L10n.tr("生成的密钥自动保存在本机数据库，私钥默认隐藏；不参与 iCloud 配置备份。"))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(L10n.tr("搜索名称或算法"), text: $search).textFieldStyle(.roundedBorder)
                Text(L10n.tr("保留上限")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                SettingsDropdownPicker(
                    selection: $limit,
                    options: [SettingsPickerOption(0, L10n.tr("关闭自动记录"))]
                        + CryptoKeyStore.limits.filter { $0 > 0 }.map { SettingsPickerOption($0, L10n.format("%@ 条", String($0))) },
                    width: nil,
                    compact: true
                )
                .disabled(loading)
            }
            Text(L10n.tr("超出上限自动清理最早记录；关闭自动记录会保留已有记录。"))
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).font(.caption).textSelection(.enabled) }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(records.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.algorithm.localizedCaseInsensitiveContains(search) }) { record in
                        HStack(spacing: 12) {
                            Image(systemName: record.publicKey.isEmpty ? "key" : "key.horizontal").foregroundStyle(FeaturePalette.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.name).font(.system(size: 12, weight: .medium)).lineLimit(1).help(record.name)
                                Text(record.summary + " · " + record.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L10n.tr("查看与使用")) { selected = record }
                            Button { deleting = record } label: { Image(systemName: "trash") }
                                .accessibilityLabel(L10n.tr("删除记录"))
                        }.padding(12).background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
                    }
                    if loading { ProgressView().padding() }
                    else if records.isEmpty { Text(L10n.tr("生成密钥后，记录会显示在这里")).foregroundStyle(.secondary).padding(30) }
                }
            }.frame(height: 300)
        }.padding(20).frame(width: 660).background(FeaturePalette.surface)
            .buttonStyle(SettingsActionStyle())
            .task { await reload() }
            .onChange(of: limit) { _, value in
                Task {
                    loading = true
                    do {
                        try await store.applyLimit(value)
                        UserDefaults.standard.set(value, forKey: CryptoKeyStore.retentionKey)
                        await reload()
                    } catch { self.error = error.localizedDescription; loading = false }
                }
            }
            .sheet(item: $selected, onDismiss: { Task { await reload() } }) { record in
                CryptoKeyDetailView(record: record, isSaved: true) { value in
                    apply(record, value)
                    dismiss()
                }
            }
            .alert(L10n.tr("删除密钥记录？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button(L10n.tr("取消"), role: .cancel) { deleting = nil }
                Button(L10n.tr("删除"), role: .destructive) {
                    guard let record = deleting else { return }
                    deleting = nil
                    Task {
                        do { try await store.delete(record.id); await reload() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            } message: { Text(L10n.tr("删除后无法从记录恢复，请确认已不再需要此密钥。")) }
    }

    private func reload() async {
        do { records = try await store.all(); error = nil }
        catch { self.error = error.localizedDescription }
        loading = false
    }
}

struct CryptoKeyDetailView: View {
    let record: SavedCryptoKey
    @State var isSaved: Bool
    var initialError: String? = nil
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var showsPrivateKey = false
    @State private var copied: String?
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(record.publicKey.isEmpty ? L10n.tr("密钥") : L10n.tr("密钥对")).font(.headline)
                Text(record.summary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField(L10n.tr("记录名称"), text: $name).textFieldStyle(.roundedBorder)
                Button(L10n.tr(isSaved ? "保存名称" : "保存记录")) {
                    saving = true
                    Task {
                        var value = record
                        value.name = name
                        do {
                            let limit = CryptoKeyStore.retentionLimit()
                            try await CryptoKeyStore().save(value, limit: limit == 0 ? 500 : limit)
                            isSaved = true
                            error = nil
                        } catch { self.error = error.localizedDescription }
                        saving = false
                    }
                }.disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)
            }
            Text(L10n.tr(isSaved ? "已保存在本机密钥记录" : "尚未保存，可命名后保存到本机"))
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            if !record.publicKey.isEmpty { keyCard(title: "公钥", value: record.publicKey, secret: false) }
            keyCard(title: record.publicKey.isEmpty ? "密钥" : "私钥", value: record.privateKey, secret: true)
        }.padding(20).frame(width: 620).background(FeaturePalette.surface)
            .buttonStyle(SettingsActionStyle())
            .onAppear { name = record.name; error = initialError }
    }

    private func keyCard(title: String, value: String, secret: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.tr(title)).font(.system(size: 12, weight: .semibold))
                Spacer()
                if secret {
                    Button { showsPrivateKey.toggle() } label: { Image(systemName: showsPrivateKey ? "eye.slash" : "eye") }
                        .accessibilityLabel(L10n.tr(showsPrivateKey ? "隐藏密钥" : "显示密钥"))
                }
                Button(L10n.tr(copied == title ? "已复制" : "复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                    copied = title
                }
                Button(L10n.tr(title == "公钥" ? "填入公钥" : title == "私钥" ? "填入私钥" : "填入密钥")) { apply(value); dismiss() }
            }
            Group {
                if secret && !showsPrivateKey {
                    Text(L10n.tr("密钥已隐藏，可直接复制或填入")).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(value).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(height: record.publicKey.isEmpty ? 100 : 120).padding(10)
                .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 8))
        }.padding(12).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(FeaturePalette.border))
    }
}
