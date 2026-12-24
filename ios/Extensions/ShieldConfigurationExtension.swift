import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Calm, low-dopamine shield shown instead of a blocked app.
/// No countdown, no unlock button — one line of contract context.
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
        if let anchor = policy?.anchorName, !anchor.isEmpty {
            subtitle = "Next anchor: \(anchor). This is inside a locked block window."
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
                text: "Return",
                color: .white
            ),
            primaryButtonBackgroundColor:
                UIColor(red: 0.50, green: 0.69, blue: 0.41, alpha: 1)
        )
    }
}
