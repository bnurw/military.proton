import DeviceActivity
import FamilyControls
import Flutter
import Foundation
import ManagedSettings
import SwiftUI
import UIKit
import UserNotifications

/// Flutter bridge for the iOS enforcement layer.
///
/// Channel `com.military.proton/policy` — method names and payload shapes
/// are owned by Dart (`lib/foundation/constants.dart` +
/// `lib/data/policy_adapter.dart`, projection v2); this file implements
/// them, it does not invent new ones.
///
/// iOS honesty: blocking is Apple Screen Time (FamilyControls +
/// ManagedSettings + DeviceActivity) only. There is no accessibility or
/// notification-listener equivalent; other apps' notifications cannot be
/// suppressed. Selected app/category tokens are opaque — the app never
/// learns which apps the user picked.
final class MilitaryProtonBridge {

    static let channelName = "com.military.proton/policy"
    private let store = ManagedSettingsStore(named: .init("militaryproton"))
    private let activityCenter = DeviceActivityCenter()

    private var defaults: UserDefaults? {
        UserDefaults(suiteName: MilitaryProtonPolicy.appGroup)
    }

    func register(with messenger: FlutterBinaryMessenger,
                  presenter: @escaping () -> UIViewController?) {
        let channel = FlutterMethodChannel(name: Self.channelName,
                                           binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterMethodNotImplemented); return }
            switch call.method {
            case "savePolicy":
                self.savePolicy(call.arguments, result)
            case "loadPolicy":
                result(self.defaults?.string(forKey: MilitaryProtonPolicy.contractKey))
            case "clearDraftOnly":
                self.clearDraftOnly(result)
            case "syncPolicy":
                self.syncPolicy(call.arguments, result)
            case "getStatus":
                result(self.status())
            case "requestFamilyControlsAuthorization":
                self.requestAuthorization(result)
            case "presentFamilyActivityPicker":
                self.presentPicker(call.arguments, presenter: presenter, result)
            case "openDialer":
                self.openDialer(call.arguments, result)
            case "saveSession", "saveDayRecords",
                 "saveSyncQueue", "saveDeviceId", "saveUsageHistory",
                 "saveCustomLock", "saveStudyMode",
                 "saveRestrictedSettingsConfirmed":
                self.keychainSave(call.method, call.arguments, result)
            case "loadSession", "loadDayRecords",
                 "loadSyncQueue", "loadDeviceId", "loadUsageHistory",
                 "loadCustomLock", "loadStudyMode",
                 "loadRestrictedSettingsConfirmed":
                result(self.keychainLoad(call.method))
            case "loadEmergencyKeys":
                result(self.loadEmergencyKeys())
            case "useEmergencyKey":
                result(self.useEmergencyKey(call.arguments))
            case "getMonotonicMillis":
                // OS-01: Dart pairs this with verified server time.
                result(Int64(MilitaryProtonPolicy.monotonicMs()))
            case "getPolicyState":
                result(self.policyState())
            case "getWalkedAwayStats":
                result(self.walkedAwayStats())
            case "shareText":
                self.shareText(call.arguments, presenter: presenter, result)
            case "clearSession":
                self.keychainDelete("saveSession")
                result(nil)
            case "getTamperEvents":
                result(self.tamperEvents())
            case "clearTamperEvents":
                self.defaults?.removeObject(forKey: "tamper_events")
                result(nil)
            case "getLocation", "getUsageBreakdown", "getInstalledApps",
                 "getUsageHistoryDays", "getBlockedNotificationCountToday",
                 "getNotificationInbox":
                // No iOS equivalent is claimed: usage is Apple-opaque
                // and iOS gives no notification-interception count.
                // nil = unknown, never a fabricated zero.
                result(
                    call.method == "getLocation" ||
                    call.method == "getBlockedNotificationCountToday"
                        ? nil : [])
            case "setNotificationKept", "deleteNotificationInboxEntry",
                 "clearNotificationInbox":
                // No iOS notification interception, so no inbox.
                result(nil)
            case "requestExactAlarm":
                // No iOS equivalent: DeviceActivity schedules are
                // system-managed; nothing to grant. Honest no-op.
                result(nil)
            case "requestNotifications":
                UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound]) { _, _ in
                        DispatchQueue.main.async { result(nil) }
                    }
            case "openAppInfo", "requestAccessibility", "requestNotificationAccess",
                 "requestUsageAccess", "requestOverlay",
                 "requestDeviceAdmin", "requestBatteryExemption":
                // Android-only permissions; on iOS the equivalent gate is
                // FamilyControls authorization.
                self.requestAuthorization(result)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func walkedAwayStats() -> [String: Int] {
        let days = MilitaryProtonPolicy.walkedAwayDays()
        let policy = MilitaryProtonPolicy.load()
        var calendar = Calendar.current
        if let zoneId = policy?.timezoneId,
           let zone = TimeZone(identifier: zoneId) {
            calendar.timeZone = zone
        }
        let nowMs = policy?.effectiveNowMs
            ?? Date().timeIntervalSince1970 * 1000
        let parts = calendar.dateComponents(
            [.year, .month, .day],
            from: Date(timeIntervalSince1970: nowMs / 1000))
        let today = String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return ["today": days[today] ?? 0, "total": days.values.reduce(0, +)]
    }

    /// Rules export share sheet (plain text; user picks where).
    private func shareText(
        _ arguments: Any?,
        presenter: @escaping () -> UIViewController?,
        _ result: @escaping FlutterResult
    ) {
        guard let args = arguments as? [String: Any],
              let text = args["text"] as? String, !text.isEmpty,
              let host = presenter()
        else {
            result(false)
            return
        }
        let sheet = UIActivityViewController(
            activityItems: [text], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = host.view
        host.present(sheet, animated: true) { result(true) }
    }

    // MARK: - Policy persistence (signed can never be cleared)

    private func savePolicy(_ arguments: Any?, _ result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let json = args["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        let signed = args["signed"] as? Bool ?? false
        if let native = args["nativeJson"] as? String {
            guard let decoded = decodePolicy(native),
                  decoded.signed == signed,
                  let gate = ratchetGate(decoded) else {
                result(FlutterError(
                    code: "contract_locked",
                    message: "native layer refused the policy document",
                    details: nil))
                return
            }
            defaults?.set(json, forKey: MilitaryProtonPolicy.contractKey)
            defaults?.set(native, forKey: MilitaryProtonPolicy.policyKey)
            writeMarkerAndAnchor(gate.policy, gate.guardState)
            scheduleEnforcement()
            result(nil)
            return
        }
        if !signed, MilitaryProtonPolicy.load()?.signed == true {
            result(FlutterError(code: "contract_locked",
                                message: "an unsigned draft cannot overwrite a signed contract",
                                details: nil))
            return
        }
        defaults?.set(json, forKey: MilitaryProtonPolicy.contractKey)
        result(nil)
    }

    private func clearDraftOnly(_ result: @escaping FlutterResult) {
        if !MilitaryProtonPolicy.provenExpired,
           MilitaryProtonPolicy.load()?.signed == true
               || MilitaryProtonPolicy.signedMarkerPresent {
            result(FlutterError(code: "contract_locked",
                                message: "a signed contract cannot be cleared",
                                details: nil))
            return
        }
        defaults?.removeObject(forKey: MilitaryProtonPolicy.contractKey)
        defaults?.removeObject(forKey: MilitaryProtonPolicy.policyKey)
        if MilitaryProtonPolicy.provenExpired {
            // P0-4: proven expiry resets marker/guard for next signing.
            defaults?.removeObject(forKey: MilitaryProtonPolicy.markerKey)
            defaults?.removeObject(forKey: MilitaryProtonPolicy.guardKey)
            defaults?.removeObject(forKey: MilitaryProtonPolicy.anchorKey)
        }
        result(nil)
    }

    private func syncPolicy(_ arguments: Any?, _ result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let json = args["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        guard let decoded = decodePolicy(json),
              let gate = ratchetGate(decoded)
        else {
            result(FlutterError(
                code: "contract_locked",
                message: "native layer refused the policy document",
                details: nil))
            return
        }
        defaults?.set(json, forKey: MilitaryProtonPolicy.policyKey)
        writeMarkerAndAnchor(gate.policy, gate.guardState)
        scheduleEnforcement()
        result(nil)
    }

    private func decodePolicy(_ json: String) -> MilitaryProtonPolicy? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MilitaryProtonPolicy.self, from: data)
    }

    /// Stamp the candidate anchor with native monotonic + boot identity
    /// so the pair is in one clock domain (OS-01).
    private func stamped(_ policy: MilitaryProtonPolicy) -> MilitaryProtonPolicy {
        var candidate = policy
        if var anchor = candidate.serverTimeAnchor, anchor.isValid {
            anchor.monotonicMs = MilitaryProtonPolicy.monotonicMs()
            anchor.bootTimeEpochSec = MilitaryProtonPolicy.bootTimeEpochSec()
            candidate.serverTimeAnchor = anchor
        }
        return candidate
    }

    /// Native one-way ratchet gate (OS-02/OS-05/P0-2..P0-4):
    /// signed->signed must be tightening-or-equal; synthetic current
    /// is a non-baseline (genuine same-contract restore always
    /// accepted); new time anchors must pass the persisted
    /// anti-forgery guard.
    private func ratchetGate(
        _ parsed: MilitaryProtonPolicy
    ) -> (policy: MilitaryProtonPolicy,
          guardState: MilitaryProtonPolicy.TimeAnchorGuardState)? {
        var candidate = stamped(parsed)
        let current = MilitaryProtonPolicy.load()
        var guardState = MilitaryProtonPolicy.loadGuardState()
        if !guardState.hasAnchor,
           let seed = current?.serverTimeAnchor ?? MilitaryProtonPolicy.loadAnchorRecord(),
           seed.isValid {
            guardState = MilitaryProtonPolicy.TimeAnchorGuardState(
                lastEffectiveEpochMs: seed.serverEpochMs,
                cumulativeAccelerationMs: 0,
                lastServerEpochMs: seed.serverEpochMs,
                lastMonotonicMs: seed.monotonicMs,
                lastBootTimeEpochSec: seed.bootTimeEpochSec)
        }
        if let current, !current.synthetic,
           let effective = current.effectiveNowMs {
            guardState = MilitaryProtonPolicy.observeEffectiveTime(
                guardState, effective)
        }
        if let candidateAnchor = candidate.serverTimeAnchor,
           candidateAnchor.isValid,
           candidateAnchor.serverEpochMs > guardState.lastServerEpochMs {
            let decision = MilitaryProtonPolicy.evaluateTimeAnchor(
                candidate: candidateAnchor,
                state: guardState,
                wallClockMs: Date().timeIntervalSince1970 * 1000,
                contractStartEpochMs: candidate.contractStartEpochMs,
                contractEndEpochMs: candidate.contractEndEpochMs)
            guard decision.accepted else { return nil }
            guardState = decision.state
        } else if let currentAnchor = current?.serverTimeAnchor,
                  currentAnchor.isValid,
                  candidate.serverTimeAnchor == nil
                      || !(candidate.serverTimeAnchor?.isValid ?? false)
                      || (candidate.serverTimeAnchor?.serverEpochMs ?? 0)
                          <= currentAnchor.serverEpochMs {
            candidate.serverTimeAnchor = currentAnchor
        }
        if let current, current.signed {
            guard MilitaryProtonPolicy.weakeningViolations(
                old: current, new: candidate).isEmpty
            else { return nil }
            return (candidate, guardState)
        }
        if MilitaryProtonPolicy.signedMarkerPresent,
           !MilitaryProtonPolicy.provenExpired {
            guard candidate.signed else { return nil }
            let markerId = MilitaryProtonPolicy.markerContractId
            if !markerId.isEmpty && candidate.contractId != markerId {
                return nil
            }
            if let markerContacts =
                MilitaryProtonPolicy.markerEmergencyContacts {
                let markerPairs = Set(markerContacts.map {
                    "\($0.phone)|\($0.package)"
                })
                let candidatePairs = Set(candidate.emergencyContacts.map {
                    "\($0.phone)|\($0.package)"
                })
                guard markerPairs == candidatePairs else { return nil }
            }
        }
        return (candidate, guardState)
    }

    private func writeMarkerAndAnchor(
        _ candidate: MilitaryProtonPolicy,
        _ guardState: MilitaryProtonPolicy.TimeAnchorGuardState
    ) {
        if candidate.signed && !candidate.synthetic {
            let marker: [String: Any] = [
                "contractId": candidate.contractId,
                "contractStartEpochMs": candidate.contractStartEpochMs,
                "contractEndEpochMs": candidate.contractEndEpochMs,
                "emergencyContacts": candidate.emergencyContacts.map {
                    ["phone": $0.phone, "package": $0.package]
                },
            ]
            if let data = try? JSONSerialization.data(withJSONObject: marker) {
                defaults?.set(String(data: data, encoding: .utf8),
                              forKey: MilitaryProtonPolicy.markerKey)
            }
        }
        if let anchor = candidate.serverTimeAnchor, anchor.isValid {
            let record: [String: Any] = [
                "serverEpochMs": anchor.serverEpochMs,
                "monotonicMs": anchor.monotonicMs,
                "bootCount": anchor.bootCount,
                "bootTimeEpochSec": anchor.bootTimeEpochSec,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: record) {
                defaults?.set(String(data: data, encoding: .utf8),
                              forKey: MilitaryProtonPolicy.anchorKey)
            }
        }
        MilitaryProtonPolicy.saveGuardState(guardState)
    }

    private func policyState() -> [String: Any] {
        recordCorruptionTamperOnce()
        return [
            "signedPolicyPresent": (MilitaryProtonPolicy.signedMarkerPresent
                && !MilitaryProtonPolicy.provenExpired)
                || MilitaryProtonPolicy.load()?.signed == true,
            "policyCorrupt": MilitaryProtonPolicy.policyCorrupt,
            "restoreRequired": MilitaryProtonPolicy.restoreRequired,
        ]
    }

    /// OS-05: record corrupt-signed-policy tamper once per episode.
    private func recordCorruptionTamperOnce() {
        guard MilitaryProtonPolicy.policyCorrupt else { return }
        let fingerprint = MilitaryProtonPolicy.markerContractId
        if defaults?.string(forKey: "corrupt_tamper_for") == fingerprint {
            return
        }
        defaults?.set(fingerprint, forKey: "corrupt_tamper_for")
        var events = tamperEvents()
        events.append([
            "kind": "force_stop_suspected",
            "detectedAtEpochMs": Date().timeIntervalSince1970 * 1000,
            "detail": "signed policy unreadable; restore required",
        ])
        if let data = try? JSONSerialization.data(withJSONObject: events) {
            defaults?.set(String(data: data, encoding: .utf8),
                          forKey: "tamper_events")
        }
    }

    // MARK: - Status

    private func status() -> [String: Any] {
        let authorized =
            AuthorizationCenter.shared.authorizationStatus == .approved
        let policy = MilitaryProtonPolicy.load()
        let enforcing = authorized && (policy?.isEnforcing ?? false)
        recordCorruptionTamperOnce()
        return [
            "policyCorrupt": MilitaryProtonPolicy.policyCorrupt,
            "restoreRequired": MilitaryProtonPolicy.restoreRequired,
            "signedPolicyPresent": (MilitaryProtonPolicy.signedMarkerPresent
                && !MilitaryProtonPolicy.provenExpired)
                || policy?.signed == true,
            "timeFailClosed": policy?.timeFailClosed ?? false,
            "authorizationStatus": "\(AuthorizationCenter.shared.authorizationStatus)",
            "accessibilityEnabled": authorized,
            "notificationAccessEnabled": authorized,
            "usageAccessEnabled": authorized,
            "policySynced": policy != nil,
            "blockingActive": enforcing
                && (policy?.activeLockedWindow() != nil),
            "shieldsActive": store.shield.applications != nil,
            "overlay": false,
            "exactAlarm": false,
            "notifications": authorized,
        ]
    }

    // MARK: - FamilyControls

    private func requestAuthorization(_ result: @escaping FlutterResult) {
        Task { @MainActor in
            do {
                try await AuthorizationCenter.shared
                    .requestAuthorization(for: .individual)
                result(AuthorizationCenter.shared.authorizationStatus == .approved)
            } catch {
                // Includes "entitlement not approved yet" on device.
                result(false)
            }
        }
    }

    private func presentPicker(_ arguments: Any?,
                               presenter: @escaping () -> UIViewController?,
                               _ result: @escaping FlutterResult) {
        let args = arguments as? [String: Any]
        let purpose = args?["purpose"] as? String ?? "blocked"
        let key = purpose == "gaming"
            ? MilitaryProtonPolicy.gamingSelectionKey
            : MilitaryProtonPolicy.blockedSelectionKey
        guard let host = presenter() else {
            result(false)
            return
        }
        var selection = FamilyActivitySelection()
        if let data = defaults?.data(forKey: key),
           let existing = try? PropertyListDecoder().decode(
               FamilyActivitySelection.self, from: data) {
            selection = existing
        }
        let existingSelection = selection
        let picker = FamilyActivityPickerView(selection: selection) { [weak self] picked in
            // OS-03: while a contract is signed, re-selection can only
            // ADD tokens — previously locked apps/categories/domains are
            // always unioned back in, never cleared.
            var merged = picked
            if MilitaryProtonPolicy.load()?.signed == true
                || MilitaryProtonPolicy.signedMarkerPresent {
                merged.applicationTokens.formUnion(
                    existingSelection.applicationTokens)
                merged.categoryTokens.formUnion(
                    existingSelection.categoryTokens)
                merged.webDomainTokens.formUnion(
                    existingSelection.webDomainTokens)
            }
            if let data = try? PropertyListEncoder().encode(merged) {
                self?.defaults?.set(data, forKey: key)
            }
            self?.scheduleEnforcement()
            result(true)
        }
        host.present(UIHostingController(rootView: picker), animated: true)
    }

    // MARK: - Scheduling (locked windows + gaming caps)

    /// (Re)register DeviceActivity schedules from the v2 projection.
    /// Called on every sync; schedules are replaced, never weakened —
    /// the signed windows/caps come from the projection, not the user.
    private func scheduleEnforcement() {
        guard let policy = MilitaryProtonPolicy.load(), policy.isEnforcing
        else { return }
        activityCenter.stopMonitoring()

        for window in policy.lockedWindows {
            let name = DeviceActivityName(
                "locked-\(window.kind)-\(window.label)-\(window.startMinute)")
            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: window.startMinute / 60,
                                              minute: window.startMinute % 60),
                intervalEnd: DateComponents(hour: window.endMinute / 60,
                                            minute: window.endMinute % 60),
                repeats: true)
            try? activityCenter.startMonitoring(name, during: schedule)
        }

        if let gaming = selection(forKey: MilitaryProtonPolicy.gamingSelectionKey),
           !gaming.applicationTokens.isEmpty {
            let daily = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59),
                repeats: true)
            let dailyEvent = DeviceActivityEvent(
                applications: gaming.applicationTokens,
                threshold: DateComponents(
                    minute: max(1, policy.gamingDailyLimitMinutes)))
            try? activityCenter.startMonitoring(
                DeviceActivityName("gaming-daily"), during: daily,
                events: [DeviceActivityEvent.Name("gaming-daily-cap"): dailyEvent])

            // Weekly cap: Monday-start weekly schedule. Apple owns the
            // measurement/reset semantics; documented in ios/README.md.
            let weekly = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0, weekday: 2),
                intervalEnd: DateComponents(hour: 23, minute: 59, weekday: 1),
                repeats: true)
            let weeklyEvent = DeviceActivityEvent(
                applications: gaming.applicationTokens,
                threshold: DateComponents(
                    minute: max(1, policy.gamingWeeklyLimitMinutes)))
            try? activityCenter.startMonitoring(
                DeviceActivityName("gaming-weekly"), during: weekly,
                events: [DeviceActivityEvent.Name("gaming-weekly-cap"): weeklyEvent])
        }

        // If a locked window is active right now (including fail-closed
        // time after reboot, OS-01), shield immediately instead of
        // waiting for the next boundary.
        if policy.activeLockedWindow() != nil,
           let blocked = selection(forKey: MilitaryProtonPolicy.blockedSelectionKey) {
            store.shield.applications = blocked.applicationTokens
            store.shield.applicationCategories = .specific(blocked.categoryTokens)
        }
    }

    private func selection(forKey key: String) -> FamilyActivitySelection? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(
            FamilyActivitySelection.self, from: data)
    }

    // MARK: - Dialer / tamper queue / Keychain cache

    private func openDialer(_ arguments: Any?, _ result: @escaping FlutterResult) {
        let args = arguments as? [String: Any]
        let phone = (args?["phone"] as? String) ?? ""
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        if let url = URL(string: "tel://\(digits)") {
            UIApplication.shared.open(url)
        }
        result(nil)
    }

    private func tamperEvents() -> [[String: Any]] {
        // iOS tamper surface is narrow (authorization revocation is
        // detected by Dart via getStatus on launch); the queue shape
        // matches Android so one Dart sync path drains both.
        guard let json = defaults?.string(forKey: "tamper_events"),
              let data = json.data(using: .utf8),
              let events = try? JSONSerialization.jsonObject(with: data)
                as? [[String: Any]]
        else { return [] }
        return events
    }

    // Emergency keys (Nur): 3 for the 90 days, no refill. State
    // in Keychain; consumption here mirrors Android
    // EmergencyKeys.consume. Honest iOS limit: ManagedSettings
    // shields lift on the next policy sync / schedule change,
    // not instantly like Android.
    private func loadEmergencyKeys() -> String? {
        if let stored = keychainLoad("loadEmergencyKeys") {
            return stored
        }
        guard let policy = MilitaryProtonPolicy.load() else { return nil }
        let record: [String: Any] = [
            "contractId": policy.contractId,
            "keysUsed": policy.keysUsed,
            "useEpochsMs": policy.keyUseEpochsMs,
            "keyUnlockUntilEpochMs": policy.keyUnlockUntilEpochMs,
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: record) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func useEmergencyKey(_ arguments: Any?) -> String? {
        let args = arguments as? [String: Any]
        let contractId = args?["contractId"] as? String ?? ""
        let lockEnd = (args?["lockEndEpochMs"] as? NSNumber)?
            .doubleValue ?? 0
        guard let policy = MilitaryProtonPolicy.load(),
              policy.signed, !policy.synthetic,
              policy.contractId == contractId,
              let now = policy.effectiveNowMs,
              !(policy.contractEndEpochMs > 0
                && now >= policy.contractEndEpochMs),
              // Prayer/anchor lock: no key opens it (Nur).
              policy.activeLockedWindow()?.kind != "anchor"
        else { return nil }
        var epochs = policy.keyUseEpochsMs
        var unlock = policy.keyUnlockUntilEpochMs
        if let stored = keychainLoad("loadEmergencyKeys"),
           let data = stored.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data)
               as? [String: Any],
           (object["contractId"] as? String) == contractId {
            let storedEpochs = (object["useEpochsMs"] as? [NSNumber])?
                .map { $0.doubleValue } ?? []
            epochs = Array(Set(epochs + storedEpochs)).sorted()
            unlock = max(unlock,
                         (object["keyUnlockUntilEpochMs"] as? NSNumber)?
                             .doubleValue ?? 0)
        }
        guard epochs.count < 3 else { return nil }
        // One key per week: 7 days between uses (Nur).
        if let lastUse = epochs.max(),
           now < lastUse + 7 * 86_400_000 {
            return nil
        }
        epochs.append(now)
        // One key cancels this lock session until it would have
        // ended; unknown session end = end of the contract day.
        if lockEnd > now {
            unlock = lockEnd
        } else {
            let cal = policy.contractCalendar
            let start = cal.startOfDay(
                for: Date(timeIntervalSince1970: now / 1000))
            let end = cal.date(byAdding: .day, value: 1, to: start)
                ?? start
            unlock = end.timeIntervalSince1970 * 1000
        }
        let record: [String: Any] = [
            "contractId": contractId,
            "keysUsed": epochs.count,
            "useEpochsMs": epochs,
            "keyUnlockUntilEpochMs": unlock,
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: record),
              let json = String(data: data, encoding: .utf8)
        else { return nil }
        keychainDelete("useEmergencyKey")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.military.proton",
            kSecAttrAccount as String: "emergency_keys",
            kSecValueData as String: Data(json.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess
        else { return nil }
        return json
    }

    private func keychainSave(_ method: String, _ arguments: Any?,
                              _ result: @escaping FlutterResult) {
        let args = arguments as? [String: Any]
        guard let json = args?["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        let account = Self.keychainAccount(for: method)
        keychainDelete(method)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.military.proton",
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(json.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        result(status == errSecSuccess ? nil
               : FlutterError(code: "keychain", message: "\(status)", details: nil))
    }

    private func keychainLoad(_ method: String) -> String? {
        let account = Self.keychainAccount(for: method)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.military.proton",
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func keychainAccount(for method: String) -> String {
        switch method {
        case "saveSession", "loadSession", "clearSession": return "session"
        case "saveSyncQueue", "loadSyncQueue": return "sync_queue"
        case "saveDeviceId", "loadDeviceId": return "device_id"
        case "saveUsageHistory", "loadUsageHistory": return "usage_history"
        case "saveCustomLock", "loadCustomLock": return "custom_lock"
        case "saveStudyMode", "loadStudyMode": return "study_mode"
        case "saveRestrictedSettingsConfirmed",
             "loadRestrictedSettingsConfirmed": return "restricted_settings"
        case "loadEmergencyKeys", "useEmergencyKey": return "emergency_keys"
        default: return "day_records"
        }
    }

    private func keychainDelete(_ method: String) {
        let account = Self.keychainAccount(for: method)
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.military.proton",
            kSecAttrAccount as String: account,
        ] as CFDictionary)
    }
}

/// SwiftUI wrapper around Apple's FamilyActivityPicker. The selection is
/// opaque tokens only; the app never sees app names or bundle IDs.
private struct FamilyActivityPickerView: View {
    @State var selection: FamilyActivitySelection
    let onDone: (FamilyActivitySelection) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            FamilyActivityPicker(selection: $selection)
                .navigationTitle("Choose apps to block")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            onDone(selection)
                            dismiss()
                        }
                    }
                }
        }
    }
}
