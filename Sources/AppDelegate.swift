import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = IPodViewController()
        window?.makeKeyAndVisible()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Always launch cleanly into the Apple boot + Main Menu rather than flashing a stale Now Playing screenshot
        application.ignoreSnapshotOnNextApplicationLaunch()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        application.ignoreSnapshotOnNextApplicationLaunch()
    }
}