import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Calm, low-dopamine shield shown instead of a blocked app: which
/// anchor/deep-work window is active, remaining time, and the emergency
/// note. iOS shields cannot place calls or open the dialer (the only
/// actions are close/defer, and defer does not exist here by design) —
/// emergency calls always remain available from the Lock Screen / Phone
/// app, which is never shielded. No unlock button, ever.
class ShieldConfigurationExtension: ShieldConfigurationDataSource {

    override func configuration(
        shielding application: Application
    ) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(
        shielding application: Application,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(
        shielding webDomain: WebDomain
    ) -> ShieldConfiguration {
        makeConfiguration()
    }

    override func configuration(
        shielding webDomain: WebDomain,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        makeConfiguration()
    }

    private func makeConfiguration() -> ShieldConfiguration {
        let policy = MilitaryProtonPolicy.load()
        let day = policy?.contractDay ?? 0
        let title = (1...90).contains(day) ? "Day \(day) of 90" : "Military Proton"
        var subtitle = "This is inside a locked block window."
        if let policy, let window = policy.activeLockedWindow() {
            let remaining = policy.minutesRemainingInActiveWindow()
            let kind = window.kind == "deep_work" ? "Deep work" : window.kind == "custom_lock" ? "My lock time" : "Anchor"
            subtitle = "\(kind): \(window.label). \(remaining) min remaining. "
                + "Emergency calls stay available from the Lock Screen."
        } else if let anchor = policy?.anchorName, !anchor.isEmpty {
            subtitle = "Next anchor: \(anchor). " + subtitle
        }
        // Delay plan on iOS: the system shield cannot count
        // down or open anyway, so it stays a hard shield and
        // only the breathing wording is honest here.
        if let policy, policy.delaySeconds > 0,
           policy.activeLockedWindow() == nil {
            subtitle = "Breathe for \(policy.delaySeconds) seconds. "
                + "On this phone the shield stays closed; "
                + "walk away, or open Military Proton."
        }
        return ShieldConfiguration(
            backgroundBlurStyle: .systemMaterialDark,
            backgroundColor: UIColor(red: 0.043, green: 0.059, blue: 0.047, alpha: 1),
            title: ShieldConfiguration.Label(
                text: title,
                color: UIColor(red: 0.91, green: 0.93, blue: 0.91, alpha: 1)
            ),
            subtitle: ShieldConfiguration.Label(
                text: subtitle,
                color: UIColor(red: 0.66, green: 0.71, blue: 0.67, alpha: 1)
            ),
            primaryButtonLabel: ShieldConfiguration.Label(
                text: "Walk away",
                color: .white
            ),
            primaryButtonBackgroundColor:
                UIColor(red: 0.50, green: 0.69, blue: 0.41, alpha: 1)
        )
    }
}
