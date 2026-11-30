import Foundation
import WidgetKit

@MainActor
final class WidgetSnapshotPublisher {
    static let shared = WidgetSnapshotPublisher()

    private var pendingQuotaPublish: Task<Void, Never>?

    private init() {}

    func publishBattery(from devices: [DeviceBatterySnapshot]) {
        let sorted = devices.sorted {
            if $0.kind.sortPriority != $1.kind.sortPriority {
                return $0.kind.sortPriority < $1.kind.sortPriority
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let items = sorted.map { device in
            WidgetBatteryDevice(
                id: device.id,
                name: device.name,
                kindRaw: device.kind.rawValue,
                percent: device.level,
                isCharging: device.isCharging,
                detailText: device.airPods?.summaryText ?? (device.source == .localMac ? nil : device.freshnessLabel()),
                sourceLabel: device.freshnessLabel()
            )
        }
        let snapshot = WidgetBatterySnapshot(
            devices: items,
            uptimeText: MacStatusModel.uptimeText(ProcessInfo.processInfo.systemUptime),
            updatedAt: Date()
        )
        WidgetSnapshotStore.saveBattery(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: "OneBoardDeviceBatteryWidget")
    }

    /// 异步防抖发布额度快照，且直接读取 Store，避免 ViewModel.shared 初始化期 dispatch_once 死锁。
    func publishQuotas() {
        pendingQuotaPublish?.cancel()
        pendingQuotaPublish = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, self != nil else { return }
            Self.writeQuotaSnapshotNow()
        }
    }

    private static func writeQuotaSnapshotNow() {
        var items: [WidgetQuotaVendorItem] = []

        // OpenAI / Codex
        let codexStore = CodexAccountStore.shared
        for account in codexStore.profiles {
            var rings: [WidgetQuotaRingItem] = []
            if let five = account.status?.fiveHour {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-5h",
                    label: "5 小时",
                    percent: five.remainingPercent,
                    isDisabled: five.remainingPercent == 0,
                    resetText: five.resetAt.map { shortReset($0) }
                ))
            }
            if let weekly = account.status?.weekly {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-1w",
                    label: "7 天",
                    percent: weekly.remainingPercent,
                    isDisabled: weekly.remainingPercent == 0,
                    resetText: weekly.resetAt.map { shortReset($0) }
                ))
            }
            items.append(WidgetQuotaVendorItem(
                id: "codex-\(account.id.uuidString)",
                vendorKey: "codex",
                vendorTitle: "OpenAI",
                accountTitle: account.title,
                isActive: codexStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.planType,
                balanceText: nil
            ))
        }

        // Google / Antigravity
        let geminiStore = GeminiAccountStore.shared
        for account in geminiStore.profiles {
            let buckets = account.status?.antigravityBuckets ?? []
            let rings = buckets.prefix(4).map { bucket in
                WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-\(bucket.id)",
                    label: bucket.groupName.contains("Gemini")
                        ? "Gemini \(bucket.window.lowercased() == "5h" ? "5h" : "7d")"
                        : "Claude \(bucket.window.lowercased() == "5h" ? "5h" : "7d")",
                    percent: bucket.remainingPercent,
                    isDisabled: bucket.isDisabled,
                    resetText: bucket.resetAt.map { shortReset($0) }
                )
            }
            items.append(WidgetQuotaVendorItem(
                id: "gemini-\(account.id.uuidString)",
                vendorKey: "gemini",
                vendorTitle: "Google",
                accountTitle: account.primaryDisplayTitle,
                isActive: geminiStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.tierBadgeText,
                balanceText: nil
            ))
        }

        // WorkBuddy
        let workbuddyStore = WorkBuddyAccountStore.shared
        for account in workbuddyStore.profiles {
            var rings: [WidgetQuotaRingItem] = []
            if let sub = account.quotaSnapshot?.subscriptionPackages.first {
                rings.append(WidgetQuotaRingItem(
                    id: "\(account.id.uuidString)-\(sub.id)",
                    label: sub.packageName,
                    percent: sub.remainingPercent,
                    isDisabled: false,
                    resetText: sub.resetAt.map { shortReset($0) }
                ))
            }
            let fixed = account.quotaSnapshot?.fixedRemainingCredits.map { "固定积分 \(Int($0))" }
            let checkin = account.checkinStatus.map {
                $0.todayCheckedIn ? "今日已签 +\($0.todayCredit)" : "今日待签"
            }
            let summary = [fixed, checkin].compactMap { $0 }.joined(separator: " · ")
            items.append(WidgetQuotaVendorItem(
                id: "workbuddy-\(account.id.uuidString)",
                vendorKey: "workbuddy",
                vendorTitle: "WorkBuddy",
                accountTitle: account.displayTitle,
                isActive: workbuddyStore.activeAccountID == account.id,
                rings: rings,
                badgeText: account.planName ?? account.enterpriseName,
                balanceText: summary.isEmpty ? nil : summary
            ))
        }

        // DeepSeek
        let deepseekStore = DeepSeekAccountStore.shared
        for account in deepseekStore.profiles {
            let balance = account.status?.balanceInfos.first.map { $0.formatted($0.totalBalance) }
            items.append(WidgetQuotaVendorItem(
                id: "deepseek-\(account.id.uuidString)",
                vendorKey: "deepseek",
                vendorTitle: "DeepSeek",
                accountTitle: account.title,
                isActive: true,
                rings: [],
                badgeText: nil,
                balanceText: balance ?? account.statusError
            ))
        }

        WidgetSnapshotStore.saveQuota(WidgetQuotaSnapshot(items: items, updatedAt: Date()))
        WidgetCenter.shared.reloadTimelines(ofKind: "OneBoardAIQuotaWidget")
    }

    private static func shortReset(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        return formatter.string(from: date)
    }
}
