import Foundation

/// Shared policy reader for the Screen Time extensions (projection v2).
///
/// The main app writes the native policy projection (derived in Dart
/// `lib/data/policy_adapter.dart`, the ONE adapter) into the App Group
/// container (`group.com.military.proton`, key `policy_json`) whenever the
/// contract is signed, tightened, or the app launches. Extensions only
/// ever read it — on iOS as on Android, enforcement code has no path that
/// weakens a signed contract.
struct MilitaryProtonPolicy: Decodable {
    struct LockedWindow: Decodable {
        var startMinute: Int = 0
        var endMinute: Int = 0
        var label: String = ""
        /// "anchor" (prayer/spiritual window) or "deep_work".
        var kind: String = ""
    }

    var projectionVersion: Int = 0
    var signed: Bool = false
    var contractDay: Int = 0
    var anchorName: String = ""
    var strictness: Int = 0
    /// Epoch ms when day 90 ends; enforcement stops after it even if the
    /// app is never opened again. 0 = unknown, never expires (fail closed).
    var contractEndEpochMs: Double = 0
    var gamingDailyLimitMinutes: Int = 0
    var gamingWeeklyLimitMinutes: Int = 0
    var blockShortVideo: Bool = false
    var lockedWindows: [LockedWindow] = []

    var isExpired: Bool {
        contractEndEpochMs > 0
            && Date().timeIntervalSince1970 * 1000 >= contractEndEpochMs
    }

    /// Signed and still inside the 90 days.
    var isEnforcing: Bool { signed && !isExpired }

    /// The locked window containing `date` (device-local), if any.
    /// Windows may wrap past midnight (endMinute <= startMinute).
    func activeLockedWindow(at date: Date = Date()) -> LockedWindow? {
        let cal = Calendar.current
        let minute = cal.component(.hour, from: date) * 60
            + cal.component(.minute, from: date)
        return lockedWindows.first { w in
            if w.startMinute == w.endMinute { return true } // full day
            if w.startMinute < w.endMinute {
                return minute >= w.startMinute && minute < w.endMinute
            }
            return minute >= w.startMinute || minute < w.endMinute
        }
    }

    /// Minutes until the active locked window ends (0 when none active).
    func minutesRemainingInActiveWindow(at date: Date = Date()) -> Int {
        guard let w = activeLockedWindow(at: date) else { return 0 }
        let cal = Calendar.current
        let minute = cal.component(.hour, from: date) * 60
            + cal.component(.minute, from: date)
        var remaining = w.endMinute - minute
        if remaining <= 0 { remaining += 1440 }
        return remaining
    }

    static let appGroup = "group.com.military.proton"
    static let policyKey = "policy_json"
    static let contractKey = "contract_json"
    static let blockedSelectionKey = "family_activity_selection"
    static let gamingSelectionKey = "family_activity_selection_gaming"

    static func load() -> MilitaryProtonPolicy? {
        guard let defaults = UserDefaults(suiteName: appGroup),
              let json = defaults.string(forKey: policyKey),
              let data = json.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(MilitaryProtonPolicy.self, from: data)
    }
}
