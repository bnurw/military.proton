import Darwin
import Foundation

/// Shared policy reader for the Screen Time extensions (projection v2).
///
/// The main app writes the native policy projection (derived in Dart
/// `lib/data/policy_adapter.dart`, the ONE adapter) into the App Group
/// container (`group.com.military.proton`, key `policy_json`) whenever the
/// contract is signed, tightened, or the app launches. Extensions only
/// ever read it — on iOS as on Android, enforcement code has no path that
/// weakens a signed contract (OS-02 ratchet comparison in the bridge).
///
/// Authoritative time (OS-01): effective now derives only from the
/// server-time anchor + `mach_continuous_time`. The wall clock is never
/// an enforcement input. After a reboot (boot time changed / monotonic
/// reset) without a fresh Dart sync, time is unknown and enforcement
/// FAILS CLOSED (locked) until the app re-syncs. Apple DeviceActivity
/// schedules themselves are wall-clock based — a platform limit; the
/// shield state checks here still fail closed on unknown time.
///
/// Corrupt policy (OS-05): a separate signed marker survives policy
/// corruption. Marker present + policy unreadable = synthetic
/// fail-closed policy + restoreRequired, never silently "no contract".
/// (Deleting the app deletes the marker too — honest platform limit,
/// covered by the Dart restore gate + server contract on login.)
struct MilitaryProtonPolicy: Decodable {
    struct Window: Decodable {
        var startMinute: Int = 0
        var endMinute: Int = 0
        var label: String = ""

        private enum CodingKeys: String, CodingKey {
            case startMinute, endMinute, label
        }

        init(startMinute: Int = 0, endMinute: Int = 0, label: String = "") {
            self.startMinute = startMinute
            self.endMinute = endMinute
            self.label = label
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? 0
            endMinute = try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? 0
            label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        }
    }

    struct LockedWindow: Decodable {
        var startMinute: Int = 0
        var endMinute: Int = 0
        var label: String = ""
        /// "anchor" (prayer/spiritual window) or "deep_work".
        var kind: String = ""

        private enum CodingKeys: String, CodingKey {
            case startMinute, endMinute, label, kind
        }

        init(startMinute: Int = 0, endMinute: Int = 0,
             label: String = "", kind: String = "") {
            self.startMinute = startMinute
            self.endMinute = endMinute
            self.label = label
            self.kind = kind
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? 0
            endMinute = try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? 0
            label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
            kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        }
    }

    struct ServerTimeAnchor: Decodable {
        var serverEpochMs: Double = 0
        var monotonicMs: Double = -1
        var bootCount: Int = -1
        /// iOS boot identifier (kern.boottime epoch seconds), stamped
        /// natively at save; 0 = unknown.
        var bootTimeEpochSec: Double = 0

        var isValid: Bool { serverEpochMs > 0 && monotonicMs >= 0 }

        private enum CodingKeys: String, CodingKey {
            case serverEpochMs, monotonicMs, bootCount, bootTimeEpochSec
        }

        init(serverEpochMs: Double = 0, monotonicMs: Double = -1,
             bootCount: Int = -1, bootTimeEpochSec: Double = 0) {
            self.serverEpochMs = serverEpochMs
            self.monotonicMs = monotonicMs
            self.bootCount = bootCount
            self.bootTimeEpochSec = bootTimeEpochSec
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            serverEpochMs =
                try c.decodeIfPresent(Double.self, forKey: .serverEpochMs) ?? 0
            monotonicMs =
                try c.decodeIfPresent(Double.self, forKey: .monotonicMs) ?? -1
            bootCount = try c.decodeIfPresent(Int.self, forKey: .bootCount) ?? -1
            bootTimeEpochSec =
                try c.decodeIfPresent(Double.self, forKey: .bootTimeEpochSec) ?? 0
        }
    }

    struct EmergencyContact: Decodable {
        var name: String = ""
        var phone: String = ""
        var package: String = ""

        private enum CodingKeys: String, CodingKey {
            case name, phone, package
        }

        init(name: String = "", phone: String = "", package: String = "") {
            self.name = name
            self.phone = phone
            self.package = package
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
            package =
                try c.decodeIfPresent(String.self, forKey: .package) ?? ""
        }
    }

    var projectionVersion: Int = 0
    var signed: Bool = false
    var contractId: String = ""
    var contractDay: Int = 0
    var anchorName: String = ""
    var timezoneId: String = ""
    var strictness: Int = 0
    /// Epoch ms when day 90 ends; enforcement stops after it even if the
    /// app is never opened again. 0 = unknown, never expires (fail closed).
    var contractStartEpochMs: Double = 0
    var contractEndEpochMs: Double = 0
    var blockedPackages: [String] = []
    var gamingPackages: [String] = []
    var whitelistPackages: [String] = []
    var blockWindows: [Window] = []
    var notificationBlockWindows: [Window] = []
    var gamingDailyLimitMinutes: Int = 0
    var gamingWeeklyLimitMinutes: Int = 0
    var blockShortVideo: Bool = false
    var scrollPlan: String = "blockAll"
    var blockedWebsites: [String] = []
    var unlockTask: String = "none"
    /// Delay-to-open seconds: 0 = hard block, else 10/30/60.
    /// Only rises after signing (ratchet below). iOS shields
    /// cannot count down or open anyway (ManagedSettings), so
    /// on iOS this stays a hard shield with breathing wording;
    /// the value is still ratchet-locked exactly like Android.
    var delaySeconds: Int = 0
    var reelsDailyLimit: Int = 0
    var socialDailyLimitMinutes: Int = 0
    var lockedWindows: [LockedWindow] = []
    var emergencyContacts: [EmergencyContact] = []
    /// Emergency keys (Nur): 3 for the 90 days, no refill.
    /// keysUsed only ever increases (ratchet below).
    var keysUsed: Int = 0
    var keyUseEpochsMs: [Double] = []
    var keyUnlockUntilEpochMs: Double = 0
    var serverTimeAnchor: ServerTimeAnchor?
    /// True only for the native synthetic fail-closed placeholder
    /// (P0-4). Never decoded from projection JSON.
    var synthetic: Bool = false

    private enum CodingKeys: String, CodingKey {
        case projectionVersion, signed, contractId, contractDay, anchorName
        case timezoneId, strictness, contractStartEpochMs, contractEndEpochMs
        case blockedPackages
        case gamingPackages, whitelistPackages, blockWindows
        case notificationBlockWindows, gamingDailyLimitMinutes
        case gamingWeeklyLimitMinutes, blockShortVideo, scrollPlan, lockedWindows
        case blockedWebsites, unlockTask, delaySeconds, reelsDailyLimit
        case socialDailyLimitMinutes
        case emergencyContacts, serverTimeAnchor
        case keysUsed, keyUseEpochsMs, keyUnlockUntilEpochMs
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectionVersion = try c.decodeIfPresent(Int.self, forKey: .projectionVersion) ?? 0
        signed = try c.decodeIfPresent(Bool.self, forKey: .signed) ?? false
        contractId = try c.decodeIfPresent(String.self, forKey: .contractId) ?? ""
        contractDay = try c.decodeIfPresent(Int.self, forKey: .contractDay) ?? 0
        anchorName = try c.decodeIfPresent(String.self, forKey: .anchorName) ?? ""
        timezoneId = try c.decodeIfPresent(String.self, forKey: .timezoneId) ?? ""
        strictness = try c.decodeIfPresent(Int.self, forKey: .strictness) ?? 0
        contractStartEpochMs =
            try c.decodeIfPresent(Double.self, forKey: .contractStartEpochMs) ?? 0
        contractEndEpochMs =
            try c.decodeIfPresent(Double.self, forKey: .contractEndEpochMs) ?? 0
        blockedPackages =
            try c.decodeIfPresent([String].self, forKey: .blockedPackages) ?? []
        gamingPackages =
            try c.decodeIfPresent([String].self, forKey: .gamingPackages) ?? []
        whitelistPackages =
            try c.decodeIfPresent([String].self, forKey: .whitelistPackages) ?? []
        blockWindows = try c.decodeIfPresent([Window].self, forKey: .blockWindows) ?? []
        notificationBlockWindows =
            try c.decodeIfPresent([Window].self, forKey: .notificationBlockWindows)
            ?? blockWindows
        gamingDailyLimitMinutes =
            try c.decodeIfPresent(Int.self, forKey: .gamingDailyLimitMinutes) ?? 0
        gamingWeeklyLimitMinutes =
            try c.decodeIfPresent(Int.self, forKey: .gamingWeeklyLimitMinutes)
            ?? gamingDailyLimitMinutes * 7
        blockShortVideo =
            try c.decodeIfPresent(Bool.self, forKey: .blockShortVideo) ?? false
        scrollPlan =
            try c.decodeIfPresent(String.self, forKey: .scrollPlan) ?? "blockAll"
        blockedWebsites =
            try c.decodeIfPresent([String].self, forKey: .blockedWebsites) ?? []
        unlockTask =
            try c.decodeIfPresent(String.self, forKey: .unlockTask) ?? "none"
        // Unknown values decode to the hard block, never a delay
        // the contract did not sign.
        let rawDelay =
            try c.decodeIfPresent(Int.self, forKey: .delaySeconds) ?? 0
        delaySeconds = [0, 10, 30, 60].contains(rawDelay) ? rawDelay : 0
        reelsDailyLimit =
            try c.decodeIfPresent(Int.self, forKey: .reelsDailyLimit) ?? 0
        socialDailyLimitMinutes =
            try c.decodeIfPresent(Int.self, forKey: .socialDailyLimitMinutes) ?? 0
        lockedWindows =
            try c.decodeIfPresent([LockedWindow].self, forKey: .lockedWindows) ?? []
        emergencyContacts =
            try c.decodeIfPresent([EmergencyContact].self,
                                  forKey: .emergencyContacts) ?? []
        serverTimeAnchor =
            try c.decodeIfPresent(ServerTimeAnchor.self, forKey: .serverTimeAnchor)
        keysUsed = try c.decodeIfPresent(Int.self, forKey: .keysUsed) ?? 0
        keyUseEpochsMs =
            try c.decodeIfPresent([Double].self, forKey: .keyUseEpochsMs) ?? []
        keyUnlockUntilEpochMs =
            try c.decodeIfPresent(Double.self,
                                  forKey: .keyUnlockUntilEpochMs) ?? 0
    }

    /// Key unlock live now (this lock session only, until it
    /// would have ended). Unknown time grants nothing. Prayer/
    /// anchor lock always wins: a key never opens it.
    var keyUnlockActive: Bool {
        guard signed, let now = effectiveNowMs else { return false }
        if activeLockedWindow()?.kind == "anchor" { return false }
        return keyUnlockUntilEpochMs > now
    }

    // MARK: - Authoritative time (OS-01)

    /// Monotonic milliseconds from mach_continuous_time (includes sleep,
    /// resets at reboot, immune to wall-clock changes).
    static func monotonicMs() -> Double {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let ticks = mach_continuous_time()
        return Double(ticks) * Double(info.numer) / Double(info.denom) / 1_000_000
    }

    /// Boot identifier: kern.boottime epoch seconds (0 if unavailable).
    static func bootTimeEpochSec() -> Double {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        let result = sysctlbyname("kern.boottime", &tv, &size, nil, 0)
        guard result == 0 else { return 0 }
        return Double(tv.tv_sec)
    }

    /// Effective epoch ms, or nil when time authority is unavailable
    /// (no anchor, reboot since sync, monotonic reset) — fail closed.
    var effectiveNowMs: Double? {
        guard let anchor = serverTimeAnchor, anchor.isValid else { return nil }
        if anchor.bootTimeEpochSec > 0 {
            let boot = Self.bootTimeEpochSec()
            if boot > 0 && boot != anchor.bootTimeEpochSec { return nil }
        }
        let mono = Self.monotonicMs()
        if mono < anchor.monotonicMs { return nil }
        return anchor.serverEpochMs + (mono - anchor.monotonicMs)
    }

    var timeFailClosed: Bool { signed && (synthetic || effectiveNowMs == nil) }

    var isExpired: Bool {
        guard let now = effectiveNowMs else { return false }
        return contractEndEpochMs > 0 && now >= contractEndEpochMs
    }

    /// Signed and still inside the 90 days (unknown time stays enforcing).
    var isEnforcing: Bool { signed && !isExpired }

    /// Calendar in the contract timezone. Internal so the Runner
    /// bridge can compute the contract-day end for a key unlock.
    var contractCalendar: Calendar {
        var cal = Calendar.current
        if let zone = TimeZone(identifier: timezoneId) {
            cal.timeZone = zone
        }
        return cal
    }

    /// The locked window containing authoritative now, if any.
    /// Fail-closed time counts as a locked window (OS-01).
    func activeLockedWindow() -> LockedWindow? {
        if timeFailClosed {
            return LockedWindow(
                startMinute: 0, endMinute: 0,
                label: "Time sync required — open Military Proton",
                kind: "anchor")
        }
        guard let nowMs = effectiveNowMs else { return nil }
        // OS-11 rolling windows: same minutes keep applying on later
        // contract days when Dart is absent (drift limit documented);
        // never past day 90, never before the stored day.
        if contractStartEpochMs > 0 {
            let cal0 = contractCalendar
            let startDay = cal0.startOfDay(
                for: Date(timeIntervalSince1970: contractStartEpochMs / 1000))
            let thisDay = cal0.startOfDay(
                for: Date(timeIntervalSince1970: nowMs / 1000))
            let today = (cal0.dateComponents([.day], from: startDay,
                                             to: thisDay).day ?? 0) + 1
            if today < 1 || today > 90 || today < contractDay {
                return nil
            }
        }
        let date = Date(timeIntervalSince1970: nowMs / 1000)
        let cal = contractCalendar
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
    func minutesRemainingInActiveWindow() -> Int {
        guard let w = activeLockedWindow(), let nowMs = effectiveNowMs
        else { return 0 }
        let date = Date(timeIntervalSince1970: nowMs / 1000)
        let cal = contractCalendar
        let minute = cal.component(.hour, from: date) * 60
            + cal.component(.minute, from: date)
        var remaining = w.endMinute - minute
        if remaining <= 0 { remaining += 1440 }
        return remaining
    }

    /// Contract day (1-based) containing authoritative [nowMs].
    func contractDay(atMs nowMs: Double) -> Int {
        guard contractStartEpochMs > 0, nowMs >= contractStartEpochMs
        else { return 0 }
        let cal = contractCalendar
        let startDay = cal.startOfDay(
            for: Date(timeIntervalSince1970: contractStartEpochMs / 1000))
        let thisDay = cal.startOfDay(
            for: Date(timeIntervalSince1970: nowMs / 1000))
        return (cal.dateComponents([.day], from: startDay,
                                   to: thisDay).day ?? 0) + 1
    }

    // MARK: - Time-anchor anti-forgery guard (P0-2, mirror of Kotlin)

    static let timeAnchorToleranceMs: Double = 300_000

    struct TimeAnchorGuardState {
        var lastEffectiveEpochMs: Double = 0
        var cumulativeAccelerationMs: Double = 0
        var lastServerEpochMs: Double = 0
        var lastMonotonicMs: Double = -1
        var lastBootTimeEpochSec: Double = 0
        var hasAnchor: Bool { lastServerEpochMs > 0 }
    }

    static func observeEffectiveTime(
        _ state: TimeAnchorGuardState, _ effectiveEpochMs: Double
    ) -> TimeAnchorGuardState {
        var next = state
        next.lastEffectiveEpochMs =
            max(state.lastEffectiveEpochMs, effectiveEpochMs)
        return next
    }

    /// Validate a stamped candidate anchor against persisted guard
    /// state + wall clock. Same rules as Kotlin evaluateTimeAnchor:
    /// future-of-wall and rewind rejected; acceleration beyond
    /// monotonic elapsed charged to one cumulative persisted 300s
    /// budget across saves and reboots; first anchor bounded by
    /// contract start/end and wall-clock agreement.
    static func evaluateTimeAnchor(
        candidate: ServerTimeAnchor,
        state: TimeAnchorGuardState,
        wallClockMs: Double,
        contractStartEpochMs: Double,
        contractEndEpochMs: Double
    ) -> (accepted: Bool, state: TimeAnchorGuardState) {
        guard candidate.isValid else { return (false, state) }
        var violations = 0
        if candidate.serverEpochMs > wallClockMs + timeAnchorToleranceMs {
            violations += 1
        }
        if state.lastEffectiveEpochMs > 0,
           candidate.serverEpochMs
               < state.lastEffectiveEpochMs - timeAnchorToleranceMs {
            violations += 1
        }
        var accelerationMs: Double = 0
        if !state.hasAnchor {
            if abs(candidate.serverEpochMs - wallClockMs)
                > timeAnchorToleranceMs {
                violations += 1
            }
            if contractStartEpochMs > 0,
               candidate.serverEpochMs
                   < contractStartEpochMs - timeAnchorToleranceMs {
                violations += 1
            }
            if contractEndEpochMs > 0,
               candidate.serverEpochMs
                   > contractEndEpochMs + timeAnchorToleranceMs {
                violations += 1
            }
        } else {
            let sameBoot = candidate.monotonicMs >= state.lastMonotonicMs
                && (candidate.bootTimeEpochSec == 0
                    || state.lastBootTimeEpochSec == 0
                    || candidate.bootTimeEpochSec
                        == state.lastBootTimeEpochSec)
            let expected = sameBoot
                ? state.lastServerEpochMs
                    + (candidate.monotonicMs - state.lastMonotonicMs)
                : max(state.lastEffectiveEpochMs, state.lastServerEpochMs)
                    + candidate.monotonicMs
            accelerationMs = max(0, candidate.serverEpochMs - expected)
            if state.cumulativeAccelerationMs + accelerationMs
                > timeAnchorToleranceMs {
                violations += 1
            }
        }
        guard violations == 0 else { return (false, state) }
        return (true, TimeAnchorGuardState(
            lastEffectiveEpochMs: max(state.lastEffectiveEpochMs,
                                      candidate.serverEpochMs),
            cumulativeAccelerationMs:
                state.cumulativeAccelerationMs + accelerationMs,
            lastServerEpochMs: candidate.serverEpochMs,
            lastMonotonicMs: candidate.monotonicMs,
            lastBootTimeEpochSec: candidate.bootTimeEpochSec))
    }

    // MARK: - Native ratchet (OS-02, mirror of Kotlin PureLogic)

    private static func coverage(_ windows: [(Int, Int)]) -> [Bool] {
        var covered = [Bool](repeating: false, count: 1440)
        for (start, end) in windows {
            for minute in 0..<1440 {
                let inside: Bool
                if start == end { inside = true }
                else if start < end { inside = minute >= start && minute < end }
                else { inside = minute >= start || minute < end }
                if inside { covered[minute] = true }
            }
        }
        return covered
    }

    private static func covers(
        _ old: [(Int, Int)], _ new: [(Int, Int)]
    ) -> Bool {
        let oldCoverage = coverage(old)
        let newCoverage = coverage(new)
        return (0..<1440).allSatisfy { !oldCoverage[$0] || newCoverage[$0] }
    }

    /// Violations if replacing signed `old` with `new` weakens anything.
    static func weakeningViolations(
        old: MilitaryProtonPolicy, new: MilitaryProtonPolicy
    ) -> [String] {
        guard old.signed else { return [] }
        var violations: [String] = []
        if !new.signed { violations.append("signed replaced by unsigned") }
        if new.synthetic {
            violations.append("synthetic policy cannot replace a policy")
        }
        if !old.contractId.isEmpty && new.contractId != old.contractId {
            violations.append("contractId changed")
        }
        if old.synthetic {
            // P0-4: synthetic is a lock placeholder, never a baseline;
            // genuine same-contract restore always accepted.
            return violations
        }
        if !Set(new.blockedPackages).isSuperset(of: Set(old.blockedPackages)) {
            violations.append("blocked package removed")
        }
        if !Set(new.gamingPackages).isSuperset(of: Set(old.gamingPackages)) {
            violations.append("gaming package removed")
        }
        if !Set(old.whitelistPackages).isSuperset(of: Set(new.whitelistPackages)) {
            violations.append("whitelist package added")
        }
        // P0-3: emergency contacts locked as exact (phone, package)
        // pairs — package injection via contacts is a whitelist add.
        func contactPairs(
            _ policy: MilitaryProtonPolicy
        ) -> [String: Int] {
            var pairs: [String: Int] = [:]
            for contact in policy.emergencyContacts {
                pairs["\(contact.phone)|\(contact.package)", default: 0] += 1
            }
            return pairs
        }
        if contactPairs(old) != contactPairs(new) {
            violations.append("emergency contacts changed")
        }
        if !covers(old.blockWindows.map { ($0.startMinute, $0.endMinute) },
                   new.blockWindows.map { ($0.startMinute, $0.endMinute) }) {
            violations.append("block window shortened or removed")
        }
        if !covers(
            old.notificationBlockWindows.map { ($0.startMinute, $0.endMinute) },
            new.notificationBlockWindows.map { ($0.startMinute, $0.endMinute) }) {
            violations.append("notification block window shortened or removed")
        }
        let authoritativeDay: Int? = new.serverTimeAnchor.flatMap { anchor in
            anchor.isValid ? new.contractDay(atMs: anchor.serverEpochMs) : nil
        }
        if new.contractDay < old.contractDay {
            violations.append("contract day moved backwards")
        }
        if new.contractDay > old.contractDay,
           authoritativeDay == nil
               || new.contractDay > (authoritativeDay ?? 0) {
            violations.append("contract day ahead of authoritative date")
        }
        let dayIncrementProven = new.contractDay > old.contractDay
            && authoritativeDay == new.contractDay
        if !dayIncrementProven,
           !covers(old.lockedWindows.map { ($0.startMinute, $0.endMinute) },
                   new.lockedWindows.map { ($0.startMinute, $0.endMinute) }) {
            violations.append("locked window shortened or removed")
        }
        if new.gamingDailyLimitMinutes > old.gamingDailyLimitMinutes {
            violations.append("daily gaming cap raised")
        }
        if new.gamingWeeklyLimitMinutes > old.gamingWeeklyLimitMinutes {
            violations.append("weekly gaming cap raised")
        }
        if old.blockShortVideo && !new.blockShortVideo {
            violations.append("short-video block disabled")
        }
        func planRank(_ p: String) -> Int {
            switch p { case "curious": return 0; case "oneReel": return 1; default: return 2 }
        }
        if planRank(new.scrollPlan) < planRank(old.scrollPlan) {
            violations.append("scroll plan weakened")
        }
        if !Set(new.blockedWebsites).isSuperset(of: old.blockedWebsites) {
            violations.append("blocked website removed")
        }
        func taskRank(_ t: String) -> Int {
            switch t { case "math": return 1; case "sentence": return 2; default: return 0 }
        }
        if taskRank(new.unlockTask) < taskRank(old.unlockTask) {
            violations.append("unlock task weakened")
        }
        // Delay: hard block (0) never becomes a delay; a signed
        // delay only rises.
        if (old.delaySeconds == 0 && new.delaySeconds != 0)
            || (old.delaySeconds > 0
                && new.delaySeconds < old.delaySeconds) {
            violations.append("delay-to-open weakened")
        }
        if old.reelsDailyLimit > 0
            && (new.reelsDailyLimit == 0
                || new.reelsDailyLimit > old.reelsDailyLimit) {
            violations.append("daily reels limit raised")
        }
        if old.socialDailyLimitMinutes > 0
            && (new.socialDailyLimitMinutes == 0
                || new.socialDailyLimitMinutes > old.socialDailyLimitMinutes) {
            violations.append("social daily limit raised")
        }
        if old.contractStartEpochMs > 0
            && new.contractStartEpochMs != old.contractStartEpochMs {
            violations.append("contract start changed")
        }
        if old.contractEndEpochMs > 0
            && new.contractEndEpochMs < old.contractEndEpochMs {
            violations.append("contract end moved earlier")
        }
        let startForEnd = new.contractStartEpochMs > 0
            ? new.contractStartEpochMs : old.contractStartEpochMs
        if startForEnd > 0,
           new.contractEndEpochMs > startForEnd + 91 * 86_400_000 {
            violations.append("contract end beyond start plus 90 days")
        }
        // Emergency keys (Nur): only ever increases, by at most
        // one, never past 3 for the 90 days; audit epochs only
        // grow; a live unlock only with a newly spent key, and
        // it cancels only the current lock session — never past
        // that session's end (within the contract day).
        if new.keysUsed < old.keysUsed {
            violations.append("emergency keys refilled")
        }
        if new.keysUsed > old.keysUsed + 1 {
            violations.append("emergency keys spent more than one at a time")
        }
        if new.keysUsed > 3 {
            violations.append("emergency keys beyond contract bound")
        }
        if new.keyUseEpochsMs.count != new.keysUsed
            || !Set(new.keyUseEpochsMs).isSuperset(of: Set(old.keyUseEpochsMs)) {
            violations.append("emergency key audit trail shrank")
        }
        // One key per week: a newly spent key sits at least
        // 7 days after the previous use.
        if new.keysUsed > old.keysUsed,
           let previousUse = old.keyUseEpochsMs.max(),
           let newestUse = new.keyUseEpochsMs.max(),
           newestUse < previousUse + 7 * 86_400_000 {
            violations.append("emergency keys spent within one week")
        }
        let anchorNow = new.serverTimeAnchor?.isValid == true
            ? (new.serverTimeAnchor?.serverEpochMs ?? 0) : 0
        if anchorNow > 0,
           new.keyUnlockUntilEpochMs > anchorNow + 86_400_000 {
            violations.append("key unlock past this lock session")
        }
        if new.keyUnlockUntilEpochMs > old.keyUnlockUntilEpochMs,
           new.keysUsed == old.keysUsed,
           anchorNow > 0, new.keyUnlockUntilEpochMs > anchorNow {
            violations.append("key unlock extended without spending a key")
        }
        if new.strictness < old.strictness {
            violations.append("strictness lowered")
        }
        if !old.timezoneId.isEmpty && new.timezoneId != old.timezoneId {
            violations.append("contract timezone changed")
        }
        if let oldAnchor = old.serverTimeAnchor, oldAnchor.isValid {
            if let newAnchor = new.serverTimeAnchor, newAnchor.isValid {
                if newAnchor.serverEpochMs < oldAnchor.serverEpochMs - timeAnchorToleranceMs {
                    violations.append("server time anchor moved backwards")
                }
                if newAnchor.monotonicMs >= oldAnchor.monotonicMs {
                    let elapsed = newAnchor.monotonicMs - oldAnchor.monotonicMs
                    if newAnchor.serverEpochMs
                        > oldAnchor.serverEpochMs + elapsed + timeAnchorToleranceMs {
                        violations.append("server time anchor jumped forwards")
                    }
                }
            } else {
                violations.append("server time anchor removed")
            }
        }
        return violations
    }

    // MARK: - Storage, signed marker, fail-closed load (OS-05)

    static let appGroup = "group.com.military.proton"
    static let policyKey = "policy_json"
    static let contractKey = "contract_json"
    static let markerKey = "signed_marker_json"
    static let anchorKey = "time_anchor_json"
    static let guardKey = "time_guard_json"
    static let blockedSelectionKey = "family_activity_selection"
    static let gamingSelectionKey = "family_activity_selection_gaming"
    static let walkedAwayKey = "walked_away_json"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroup)
    }

    static var signedMarkerPresent: Bool {
        defaults?.string(forKey: markerKey) != nil
    }

    private static func markerField(_ key: String) -> Any? {
        guard let json = defaults?.string(forKey: markerKey),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else { return nil }
        return object[key]
    }

    static var markerContractId: String {
        markerField("contractId") as? String ?? ""
    }

    static var markerContractStartEpochMs: Double {
        (markerField("contractStartEpochMs") as? NSNumber)?.doubleValue ?? 0
    }

    static var markerContractEndEpochMs: Double {
        (markerField("contractEndEpochMs") as? NSNumber)?.doubleValue ?? 0
    }

    /// Marker-locked emergency contacts (P0-3); nil for old markers.
    static var markerEmergencyContacts: [EmergencyContact]? {
        guard let raw = markerField("emergencyContacts") as? [[String: Any]]
        else { return nil }
        return raw.compactMap { entry in
            let phone = entry["phone"] as? String ?? ""
            if phone.isEmpty { return nil }
            return EmergencyContact(
                phone: phone,
                package: entry["package"] as? String ?? "")
        }
    }

    static func loadAnchorRecord() -> ServerTimeAnchor? {
        guard let json = defaults?.string(forKey: anchorKey),
              let data = json.data(using: .utf8),
              let anchor = try? JSONDecoder().decode(
                  ServerTimeAnchor.self, from: data),
              anchor.isValid
        else { return nil }
        return anchor
    }

    /// P0-2 persisted guard state (App Group, survives reboot).
    static func loadGuardState() -> TimeAnchorGuardState {
        guard let json = defaults?.string(forKey: guardKey),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
                  as? [String: Any]
        else { return TimeAnchorGuardState() }
        func num(_ key: String) -> Double {
            (object[key] as? NSNumber)?.doubleValue ?? 0
        }
        return TimeAnchorGuardState(
            lastEffectiveEpochMs: num("lastEffectiveEpochMs"),
            cumulativeAccelerationMs: num("cumulativeAccelerationMs"),
            lastServerEpochMs: num("lastServerEpochMs"),
            lastMonotonicMs: (object["lastMonotonicMs"] as? NSNumber)?
                .doubleValue ?? -1,
            lastBootTimeEpochSec: num("lastBootTimeEpochSec"))
    }

    static func saveGuardState(_ state: TimeAnchorGuardState) {
        let record: [String: Any] = [
            "lastEffectiveEpochMs": state.lastEffectiveEpochMs,
            "cumulativeAccelerationMs": state.cumulativeAccelerationMs,
            "lastServerEpochMs": state.lastServerEpochMs,
            "lastMonotonicMs": state.lastMonotonicMs,
            "lastBootTimeEpochSec": state.lastBootTimeEpochSec,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: record) {
            defaults?.set(String(data: data, encoding: .utf8),
                          forKey: guardKey)
        }
    }

    /// Authoritative proof the marked contract has ended (P0-4):
    /// surviving anchor record + monotonic clock, never wall clock.
    static var provenExpired: Bool {
        let end = markerContractEndEpochMs
        guard end > 0, let anchor = loadAnchorRecord() else { return false }
        var probe = MilitaryProtonPolicy()
        probe.serverTimeAnchor = anchor
        guard let now = probe.effectiveNowMs else { return false }
        return now >= end
    }

    /// Policy exactly as stored (nil if absent/corrupt), with the
    /// natively stamped anchor record applied.
    static func loadRaw() -> MilitaryProtonPolicy? {
        guard let json = defaults?.string(forKey: policyKey),
              let data = json.data(using: .utf8),
              var policy = try? JSONDecoder().decode(
                  MilitaryProtonPolicy.self, from: data)
        else { return nil }
        if let anchor = loadAnchorRecord() {
            policy.serverTimeAnchor = anchor
        }
        return policy
    }

    /// Enforcement load: corrupt policy + signed marker returns a
    /// synthetic fail-closed policy instead of nil (OS-05).
    static func load() -> MilitaryProtonPolicy? {
        if let policy = loadRaw() { return policy }
        guard signedMarkerPresent else { return nil }
        // P0-4 synthetic expiry: proven-ended contracts do not
        // re-lock the phone or block the next signing.
        if provenExpired { return nil }
        var synthetic = MilitaryProtonPolicy()
        synthetic.signed = true
        synthetic.synthetic = true
        synthetic.contractId = markerContractId
        synthetic.contractStartEpochMs = markerContractStartEpochMs
        synthetic.contractEndEpochMs = markerContractEndEpochMs
        synthetic.emergencyContacts = markerEmergencyContacts ?? []
        synthetic.serverTimeAnchor = loadAnchorRecord()
        return synthetic
    }

    /// Walked-away counter (shield "Walk away" taps), bucketed
    /// by contract-local date in the App Group. Statistic only;
    /// enforcement never reads it.
    static func recordWalkedAway() {
        let policy = load()
        var calendar = Calendar.current
        if let zoneId = policy?.timezoneId,
           let zone = TimeZone(identifier: zoneId) {
            calendar.timeZone = zone
        }
        let nowMs = policy?.effectiveNowMs
            ?? Date().timeIntervalSince1970 * 1000
        let date = Date(timeIntervalSince1970: nowMs / 1000)
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let key = String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        var days = walkedAwayDays()
        days[key, default: 0] += 1
        if let data = try? JSONSerialization.data(
            withJSONObject: ["days": days]) {
            defaults?.set(
                String(data: data, encoding: .utf8), forKey: walkedAwayKey)
        }
    }

    static func walkedAwayDays() -> [String: Int] {
        guard let json = defaults?.string(forKey: walkedAwayKey),
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let days = object["days"] as? [String: Any]
        else { return [:] }
        var result: [String: Int] = [:]
        for (day, value) in days {
            if let count = (value as? NSNumber)?.intValue, count > 0 {
                result[day] = count
            }
        }
        return result
    }

    static var policyCorrupt: Bool {
        signedMarkerPresent && loadRaw() == nil && !provenExpired
    }

    static var restoreRequired: Bool { policyCorrupt }
}
