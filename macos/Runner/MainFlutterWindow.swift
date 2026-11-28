import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 760, height: 600)
    self.setContentSize(NSSize(width: 1280, height: 800))
    if !self.setFrameUsingName("AtlasWorkspace") {
      self.center()
    }
    self.setFrameAutosaveName("AtlasWorkspace")

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
