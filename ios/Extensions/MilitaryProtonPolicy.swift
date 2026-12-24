import Foundation

/// Shared policy reader for the Screen Time extensions.
///
/// The main app writes the native policy projection (derived in Dart
/// `lib/data/policy_adapter.dart`) into the App Group container
/// (`group.com.military.proton`, key `policy_json`) whenever the contract is
/// signed or tightened. Extensions only ever read it — on iOS as on Android,
/// enforcement code has no path that weakens a signed contract.
struct MilitaryProtonPolicy: Decodable {
    var signed: Bool = false
    var contractDay: Int = 0
    var anchorName: String = ""
    var strictness: Int = 0
    /// Epoch ms when day 90 ends; enforcement stops after it even if the
    /// app is never opened again. 0 = unknown, never expires (fail closed).
    var contractEndEpochMs: Double = 0

    var isExpired: Bool {
        contractEndEpochMs > 0
            && Date().timeIntervalSince1970 * 1000 >= contractEndEpochMs
    }

    /// Signed and still inside the 90 days.
    var isEnforcing: Bool { signed && !isExpired }

    static let appGroup = "group.com.military.proton"
    static let policyKey = "policy_json"

    static func load() -> MilitaryProtonPolicy? {
        guard let defaults = UserDefaults(suiteName: appGroup),
              let json = defaults.string(forKey: policyKey),
              let data = json.data(using: .utf8)
        else { return nil }
        return try? JSONDecoder().decode(MilitaryProtonPolicy.self, from: data)
    }
}
