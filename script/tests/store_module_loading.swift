import Foundation
import ObjectiveC

// Exercise dyld and ObjC lookup in one process. Never instantiate or activate plugins.
@main
struct StoreModuleLoading {
    static func main() {
        do {
            var seen = Set<String>()
            var loaded = [Bundle]()
            for path in CommandLine.arguments.dropFirst() {
                let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                guard let bundle = Bundle(url: url),
                      let name = bundle.object(forInfoDictionaryKey: "NSPrincipalClass") as? String,
                      seen.insert(name).inserted else { throw CocoaError(.fileReadCorruptFile) }
                try bundle.loadAndReturnError()
                guard let entry = bundle.principalClass as? NSObject.Type,
                      NSStringFromClass(entry) == name,
                      Bundle(for: entry).bundleURL.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path,
                      ["configureWithHost:", "activate", "deactivate"].allSatisfy({
                          class_getInstanceMethod(entry, NSSelectorFromString($0)) != nil
                      }) else {
                    FileHandle.standardError.write(Data("入口类或生命周期不匹配 \(name)\n".utf8))
                    exit(1)
                }
                loaded.append(bundle)
                print("已加载", url.lastPathComponent, name)
            }
            guard !loaded.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            withExtendedLifetime(loaded) { print("同进程入口校验通过", loaded.count) }
        } catch {
            FileHandle.standardError.write(Data("模块加载失败 \(error)\n".utf8))
            exit(1)
        }
    }
}
