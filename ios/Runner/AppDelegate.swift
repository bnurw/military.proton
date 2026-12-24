import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
    private let bridge = MilitaryProtonBridge()

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        if let controller = window?.rootViewController as? FlutterViewController {
            bridge.register(with: controller.binaryMessenger) { [weak self] in
                self?.window?.rootViewController
            }
        }
        GeneratedPluginRegistrant.register(with: self)
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
}
