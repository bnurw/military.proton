import DeviceActivity
import FamilyControls
import ManagedSettings
import Foundation

/// Applies/removes ManagedSettings shields at the contract's block-window
/// boundaries. The main app registers one DeviceActivity schedule per window
/// (activity names `block-<n>`) and stores the user's FamilyActivitySelection
/// tokens in the App Group; this extension only toggles the shield store.
///
/// Note: shielded application/category tokens are opaque by Apple design —
/// the app never learns which apps the user picked, only that they are shielded.
class DeviceActivityMonitorExtension: DeviceActivityMonitor {

    private let store = ManagedSettingsStore(named: .init("militaryproton"))

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard MilitaryProtonPolicy.load()?.isEnforcing == true else { return }
        applyShield()
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        // Window ended: lift this window's shield. The contract itself,
        // its windows and its limits are unchanged — only the clock moved.
        store.shield.applications = nil
        store.shield.applicationCategories = nil
    }

    override func eventDidReachThreshold(
        _ event: DeviceActivityEvent,
        activity: DeviceActivityName
    ) {
        super.eventDidReachThreshold(event, activity: activity)
        // Gaming limit reached for today.
        guard MilitaryProtonPolicy.load()?.isEnforcing == true else { return }
        applyShield()
    }

    private func applyShield() {
        guard let defaults = UserDefaults(suiteName: MilitaryProtonPolicy.appGroup),
              let data = defaults.data(forKey: "family_activity_selection"),
              let selection = try? PropertyListDecoder().decode(
                  FamilyActivitySelection.self, from: data)
        else { return }
        store.shield.applications = selection.applicationTokens
        store.shield.applicationCategories = .specific(selection.categoryTokens)
    }
}

