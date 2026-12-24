import DeviceActivity
import FamilyControls
import ManagedSettings
import Foundation

/// Applies/removes ManagedSettings shields at the contract's boundaries.
///
/// The main app (`MilitaryProtonBridge.syncPolicy`) registers:
/// - one daily DeviceActivity schedule per locked window
///   (`locked-<kind>-<label>-<startMinute>`): anchor + deep-work windows;
/// - `gaming-daily` / `gaming-weekly` schedules with usage-threshold
///   events at the signed daily/weekly gaming caps.
/// The user's FamilyActivitySelection tokens (blocked + gaming) live in
/// the App Group; this extension only toggles the shield store.
///
/// Note: shielded application/category tokens are opaque by Apple design —
/// the app never learns which apps the user picked, only that they shield.
/// Weekly gaming: DeviceActivity thresholds are schedule-scoped, so the
/// weekly cap is a Monday-start weekly schedule with a threshold event;
/// granularity and reset timing are Apple's, documented in ios/README.md.
class DeviceActivityMonitorExtension: DeviceActivityMonitor {

    private let store = ManagedSettingsStore(named: .init("militaryproton"))

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard MilitaryProtonPolicy.load()?.isEnforcing == true else { return }
        if activity.rawValue.hasPrefix("locked-") {
            applyShield(selectionKey: MilitaryProtonPolicy.blockedSelectionKey)
        }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        // A window ended. Lift only when no other locked window is active
        // right now; the contract itself never changes — only the clock.
        guard activity.rawValue.hasPrefix("locked-") else { return }
        // Fail-closed time (OS-01) / corrupt policy (OS-05) counts as an
        // active locked window, so the shield is never lifted here.
        if MilitaryProtonPolicy.load()?.activeLockedWindow() == nil {
            store.shield.applications = nil
            store.shield.applicationCategories = nil
        }
    }

    override func eventDidReachThreshold(
        _ event: DeviceActivityEvent,
        activity: DeviceActivityName
    ) {
        super.eventDidReachThreshold(event, activity: activity)
        // Daily or weekly gaming cap reached: shield gaming selection for
        // the remainder of the schedule interval (day / week).
        guard MilitaryProtonPolicy.load()?.isEnforcing == true else { return }
        applyShield(selectionKey: MilitaryProtonPolicy.gamingSelectionKey)
    }

    private func applyShield(selectionKey: String) {
        guard let defaults = UserDefaults(suiteName: MilitaryProtonPolicy.appGroup),
              let data = defaults.data(forKey: selectionKey),
              let selection = try? PropertyListDecoder().decode(
                  FamilyActivitySelection.self, from: data)
        else { return }
        store.shield.applications = selection.applicationTokens
        store.shield.applicationCategories = .specific(selection.categoryTokens)
    }
}
