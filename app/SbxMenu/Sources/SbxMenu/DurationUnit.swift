import Foundation

// 時間（分）を、値（整数）と単位（分、時間、日）で、扱うための、共通の部品。
// 承認ウィンドウと、「AWS の認証情報の付与」の画面で、同じ入力の形に、そろえる
enum DurationUnit: Int, CaseIterable {
    // rawValue は、分に直すときの倍率
    case minute = 1
    case hour = 60
    case day = 1440

    var title: String {
        switch self {
        case .minute: return "分"
        case .hour: return "時間"
        case .day: return "日"
        }
    }

    // 分を、割り切れる、最も大きい単位に直す（120 → 2 時間、90 → 90 分）
    static func split(minutes: Int) -> (value: Int, unit: DurationUnit) {
        if minutes % DurationUnit.day.rawValue == 0 { return (minutes / DurationUnit.day.rawValue, .day) }
        if minutes % DurationUnit.hour.rawValue == 0 { return (minutes / DurationUnit.hour.rawValue, .hour) }
        return (minutes, .minute)
    }

    static func label(minutes: Int) -> String {
        let parts = split(minutes: minutes)
        return "\(parts.value) \(parts.unit.title)"
    }

    // 値と単位から、分を、求める。値が 1 未満、または、計算が、あふれるときは、nil
    static func minutes(value: Int, unit: DurationUnit) -> Int? {
        guard value >= 1 else { return nil }
        let result = value.multipliedReportingOverflow(by: unit.rawValue)
        return result.overflow ? nil : result.partialValue
    }
}
