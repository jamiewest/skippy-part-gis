import Cocoa
import FlutterMacOS

extension Notification.Name {
  static let atlasOpenSettings = Notification.Name("AtlasOpenSettings")
}

@main
class AppDelegate: FlutterAppDelegate {
  @IBAction func openSettings(_ sender: Any?) {
    NotificationCenter.default.post(name: .atlasOpenSettings, object: nil)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
