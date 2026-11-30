import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var menuObserver: NSObjectProtocol?

  deinit {
    if let observer = menuObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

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
    registerCsvExportChannel(with: flutterViewController.engine.binaryMessenger)
    registerAppMenuChannel(with: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  private func registerAppMenuChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.skippy.riversideAtlas/app_menu",
      binaryMessenger: messenger
    )
    if let observer = menuObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    menuObserver = NotificationCenter.default.addObserver(
      forName: .atlasOpenSettings,
      object: nil,
      queue: .main
    ) { _ in
      channel.invokeMethod("openSettings", arguments: nil)
    }
  }

  private func registerCsvExportChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.skippy.riversideAtlas/csv_export",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveCsvFile" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let fileName = args["fileName"] as? String,
        let contents = args["contents"] as? String
      else {
        result(
          FlutterError(
            code: "invalid_args",
            message: "Expected fileName and contents strings.",
            details: nil
          )
        )
        return
      }
      DispatchQueue.main.async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
          guard response == .OK, let url = panel.url else {
            result(nil)
            return
          }
          do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
            result(url.path)
          } catch {
            result(
              FlutterError(
                code: "write_failed",
                message: error.localizedDescription,
                details: nil
              )
            )
          }
        }

        if let window = self {
          panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
          panel.begin(completionHandler: handleResponse)
        }
      }
    }
  }
}
