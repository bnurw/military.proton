import ManagedSettings

/// Shield button handling. "Walk away" counts the deliberate
/// choice and closes the shielded app. There is deliberately
/// no defer/skip/unlock action: a signed contract cannot be
/// weakened from the shield, matching the Android shield.
class ShieldActionExtension: ShieldActionDelegate {

    override func handle(
        action: ShieldAction,
        for application: ApplicationToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        if action == .primaryButtonPressed {
            MilitaryProtonPolicy.recordWalkedAway()
        }
        completionHandler(.close)
    }

    override func handle(
        action: ShieldAction,
        for webDomain: WebDomainToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        if action == .primaryButtonPressed {
            MilitaryProtonPolicy.recordWalkedAway()
        }
        completionHandler(.close)
    }

    override func handle(
        action: ShieldAction,
        for category: ActivityCategoryToken,
        completionHandler: @escaping (ShieldActionResponse) -> Void
    ) {
        if action == .primaryButtonPressed {
            MilitaryProtonPolicy.recordWalkedAway()
        }
        completionHandler(.close)
    }
}
