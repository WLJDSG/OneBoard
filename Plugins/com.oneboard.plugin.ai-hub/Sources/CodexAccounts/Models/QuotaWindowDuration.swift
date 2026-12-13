import Foundation

enum QuotaWindowDuration {
    static func label(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return L10n.tr("额度窗口") }
        return label(minutes: minutes)
    }

    static func label(minutes: Int) -> String {
        let days = minutes > 24 * 60
        let value = Double(minutes) / (days ? 1440 : 60)
        let number = value.formatted(.number.precision(.fractionLength(0...2)))
        return number + (L10n.language == "en" ? (days ? " days" : " hours") : (days ? " 天" : " 小时"))
    }
}
