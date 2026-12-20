import AppKit
import AVFoundation
import Carbon.HIToolbox
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 3. 录屏按键回显监视器（零 Input Monitoring，仅在录制期按需挂载 + 自动隐私屏蔽）

struct KeystrokeBadge: Equatable, Identifiable, Sendable {
    let id: UUID
    let label: String
    var repeatCount: Int
    var updatedAt: Date

    var displayText: String {
        repeatCount > 1 ? "\(label) ×\(repeatCount)" : label
    }
}

/// 纯函数按键格式化与连续重复折叠器，便于单元测试与安全输入屏蔽逻辑验证。
enum KeystrokeDisplayFormatter {
    static func format(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> String? {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }

        let keyName = specialKeySymbol(for: keyCode)
            ?? characters?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let keyName, !keyName.isEmpty else { return nil }
        parts.append(keyName)
        return parts.joined()
    }

    static func appendBadge(
        label: String,
        to existing: [KeystrokeBadge],
        now: Date = Date(),
        collapseWindow: TimeInterval = 0.9,
        maxVisible: Int = 4
    ) -> [KeystrokeBadge] {
        var list = existing
        if var last = list.last,
           last.label == label,
           now.timeIntervalSince(last.updatedAt) <= collapseWindow {
            last.repeatCount += 1
            last.updatedAt = now
            list[list.count - 1] = last
            return list
        }
        list.append(KeystrokeBadge(id: UUID(), label: label, repeatCount: 1, updatedAt: now))
        if list.count > maxVisible {
            list.removeFirst(list.count - maxVisible)
        }
        return list
    }

    private static func specialKeySymbol(for keyCode: UInt16) -> String? {
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "␣"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default: return nil
        }
    }
}

/// 仅在录屏进行中且用户已授辅助功能权限时按需开启；当检测到 Secure Event Input 锁定时自动暂停采集并清空浮层。
@MainActor
final class KeystrokeOverlayMonitor: ObservableObject {
    static let shared = KeystrokeOverlayMonitor()

    @Published private(set) var badges: [KeystrokeBadge] = []
    @Published private(set) var isPausedForSecureInput = false
    @Published private(set) var isRunning = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cleanupTimer: Timer?

    private init() {}

    /// 开始录屏期按键回显；若无辅助功能权限则静默降级不弹系统 Input Monitoring 权限框。
    func startIfAuthorized() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard !isRunning else { return }
        guard AXIsProcessTrusted() else {
            AppLogger.shared.info("[KeystrokeOverlay] 未授予辅助功能权限，跳过按键回显挂载")
            return
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let monitor = Unmanaged<KeystrokeOverlayMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    let trusted = AXIsProcessTrusted()
                    if type == .tapDisabledByUserInput || !trusted {
                        if let tap = monitor.eventTap {
                            CGEvent.tapEnable(tap: tap, enable: false)
                        }
                        Task { @MainActor in
                            monitor.stop()
                        }
                    } else {
                        Task { @MainActor in
                            monitor.reEnableTapIfNeeded()
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown else {
                    return Unmanaged.passUnretained(event)
                }
                let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                let nsFlags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
                let chars = NSEvent(cgEvent: event)?.charactersIgnoringModifiers
                Task { @MainActor in
                    monitor.handleKeyDown(keyCode: keyCode, modifiers: nsFlags, characters: chars)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ) else {
            AppLogger.shared.warning("[KeystrokeOverlay] CGEventTap 创建失败，已自动降级")
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        isRunning = true

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pruneExpiredBadges() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        cleanupTimer = timer
        #endif
    }

    func stop() {
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
        isPausedForSecureInput = false
        badges.removeAll()
    }

    private func reEnableTapIfNeeded() {
        #if ONEBOARD_MAC_APP_STORE
        return
        #else
        guard isRunning, AXIsProcessTrusted(), let tap = eventTap else {
            stop()
            return
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        #endif
    }

    private func handleKeyDown(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) {
        // 隐私硬约束：检测到安全输入（密码框）立即暂停回显并清空已有按键，避免泄露任何击键。
        if SecureInputMonitor.inspectSystemState().isLocked {
            isPausedForSecureInput = true
            badges.removeAll()
            return
        }
        isPausedForSecureInput = false

        guard let label = KeystrokeDisplayFormatter.format(keyCode: keyCode, modifiers: modifiers, characters: characters) else {
            return
        }
        badges = KeystrokeDisplayFormatter.appendBadge(label: label, to: badges)
    }

    private func pruneExpiredBadges() {
        let now = Date()
        badges.removeAll { now.timeIntervalSince($0.updatedAt) > 1.8 }
    }
}
