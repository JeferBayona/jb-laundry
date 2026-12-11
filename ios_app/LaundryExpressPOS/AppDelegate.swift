import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        win.backgroundColor = UIColor(red: 3.0 / 255.0, green: 105.0 / 255.0, blue: 161.0 / 255.0, alpha: 1.0)
        win.rootViewController = POSViewController()
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}
