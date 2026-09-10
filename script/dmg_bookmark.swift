import Foundation

let arguments = CommandLine.arguments
if arguments[1] == "create" {
    let image = URL(fileURLWithPath: arguments[2])
    let data = try image.bookmarkData(options: [.minimalBookmark, .withoutImplicitSecurityScope])
    try data.write(to: URL(fileURLWithPath: arguments[3]))
} else {
    let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
    var stale = false
    let resolved = try URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                           relativeTo: nil, bookmarkDataIsStale: &stale)
    let expected = URL(fileURLWithPath: arguments[3]).resolvingSymlinksInPath()
    guard resolved.resolvingSymlinksInPath() == expected,
          FileManager.default.fileExists(atPath: resolved.path) else {
        throw NSError(domain: "OneBoard.DMG", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Finder background bookmark does not resolve to the packaged image"])
    }
    print("Verified: Finder background bookmark resolves on the mounted image.")
}
