import DeviceActivity
import FamilyControls
import Flutter
import Foundation
import ManagedSettings
import SwiftUI
import UIKit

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
            case "saveSession", "saveDayRecords":
                self.keychainSave(call.method, call.arguments, result)
            case "loadSession", "loadDayRecords":
                result(self.keychainLoad(call.method))
            case "clearSession":
                self.keychainDelete("saveSession")
                result(nil)
            case "getTamperEvents":
                result(self.tamperEvents())
            case "clearTamperEvents":
                self.defaults?.removeObject(forKey: "tamper_events")
                result(nil)
            case "getLocation", "getUsageBreakdown":
                // No iOS equivalent is claimed: usage is Apple-opaque.
                result(call.method == "getLocation" ? nil : [])
            case "requestAccessibility", "requestNotificationAccess",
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

    // MARK: - Policy persistence (signed can never be cleared)

    private func savePolicy(_ arguments: Any?, _ result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let json = args["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        let signed = args["signed"] as? Bool ?? false
        if !signed, MilitaryProtonPolicy.load()?.signed == true {
            result(FlutterError(code: "contract_locked",
                                message: "an unsigned draft cannot overwrite a signed contract",
                                details: nil))
            return
        }
        defaults?.set(json, forKey: MilitaryProtonPolicy.contractKey)
        if let native = args["nativeJson"] as? String {
            defaults?.set(native, forKey: MilitaryProtonPolicy.policyKey)
            scheduleEnforcement()
        }
        result(nil)
    }

    private func clearDraftOnly(_ result: @escaping FlutterResult) {
        if MilitaryProtonPolicy.load()?.signed == true {
            result(FlutterError(code: "contract_locked",
                                message: "a signed contract cannot be cleared",
                                details: nil))
            return
        }
        defaults?.removeObject(forKey: MilitaryProtonPolicy.contractKey)
        defaults?.removeObject(forKey: MilitaryProtonPolicy.policyKey)
        result(nil)
    }

    private func syncPolicy(_ arguments: Any?, _ result: @escaping FlutterResult) {
        guard let args = arguments as? [String: Any],
              let json = args["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        defaults?.set(json, forKey: MilitaryProtonPolicy.policyKey)
        scheduleEnforcement()
        result(nil)
    }

    // MARK: - Status

    private func status() -> [String: Any] {
        let authorized =
            AuthorizationCenter.shared.authorizationStatus == .approved
        let policy = MilitaryProtonPolicy.load()
        let enforcing = authorized && (policy?.isEnforcing ?? false)
        return [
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
        let picker = FamilyActivityPickerView(selection: selection) { [weak self] picked in
            if let data = try? PropertyListEncoder().encode(picked) {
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

        // If a locked window is active right now, shield immediately
        // instead of waiting for the next boundary.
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

    private func keychainSave(_ method: String, _ arguments: Any?,
                              _ result: @escaping FlutterResult) {
        let args = arguments as? [String: Any]
        guard let json = args?["json"] as? String else {
            result(FlutterError(code: "invalid_args", message: "json required", details: nil))
            return
        }
        let account = method == "saveSession" ? "session" : "day_records"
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
        let account = method == "loadSession" ? "session" : "day_records"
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

    private func keychainDelete(_ method: String) {
        let account = method == "saveSession" ? "session" : "day_records"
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
