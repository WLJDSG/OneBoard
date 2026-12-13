import Foundation

public struct TextDiffSegment: Equatable, Sendable {
    public let text: String
    public let changed: Bool
}

public struct TextDiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case context
        case removed
        case added
    }

    public let id: Int
    public let kind: Kind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let text: String
    public var segments: [TextDiffSegment] = []
}

public struct TextDiffResult: Equatable, Sendable {
    public let lines: [TextDiffLine]
    public let addedCount: Int
    public let removedCount: Int
    public let unifiedText: String
}

public enum TextDiffService {
    public static func diff(
        original: String,
        modified: String,
        ignoreCase: Bool = false,
        ignoreBlankLines: Bool = false
    ) -> TextDiffResult {
        var oldLines = original.components(separatedBy: "\n")
        var newLines = modified.components(separatedBy: "\n")
        if ignoreBlankLines {
            oldLines = oldLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            newLines = newLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }

        let normOld = ignoreCase ? oldLines.map { $0.lowercased() } : oldLines
        let normNew = ignoreCase ? newLines.map { $0.lowercased() } : newLines
        let difference = normNew.difference(from: normOld)

        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }

        var resultLines: [TextDiffLine] = []
        var unified: [String] = []
        var idCounter = 0
        var oldIdx = 0
        var newIdx = 0
        var addedCount = 0
        var removedCount = 0

        while oldIdx < oldLines.count || newIdx < newLines.count {
            if oldIdx < oldLines.count, removedOffsets.contains(oldIdx) {
                let text = oldLines[oldIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .removed, oldLineNumber: oldIdx + 1, newLineNumber: nil, text: text))
                unified.append("- \(text)")
                idCounter += 1
                oldIdx += 1
                removedCount += 1
            } else if newIdx < newLines.count, insertedOffsets.contains(newIdx) {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .added, oldLineNumber: nil, newLineNumber: newIdx + 1, text: text))
                unified.append("+ \(text)")
                idCounter += 1
                newIdx += 1
                addedCount += 1
            } else if oldIdx < oldLines.count, newIdx < newLines.count {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .context, oldLineNumber: oldIdx + 1, newLineNumber: newIdx + 1, text: text))
                unified.append("  \(text)")
                idCounter += 1
                oldIdx += 1
                newIdx += 1
            } else if oldIdx < oldLines.count {
                let text = oldLines[oldIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .removed, oldLineNumber: oldIdx + 1, newLineNumber: nil, text: text))
                unified.append("- \(text)")
                idCounter += 1
                oldIdx += 1
                removedCount += 1
            } else {
                let text = newLines[newIdx]
                resultLines.append(TextDiffLine(id: idCounter, kind: .added, oldLineNumber: nil, newLineNumber: newIdx + 1, text: text))
                unified.append("+ \(text)")
                idCounter += 1
                newIdx += 1
                addedCount += 1
            }
        }

        return TextDiffResult(
            lines: resultLines,
            addedCount: addedCount,
            removedCount: removedCount,
            unifiedText: unified.joined(separator: "\n")
        )
    }
}
