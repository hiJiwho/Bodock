import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 960, height: 640)
    self.setContentSize(NSSize(width: 1280, height: 800))
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Overlay channel (parity with Windows): 0 = normal, 1 = clickable overlay, 2 = click-through overlay.
    let overlayChannel = FlutterMethodChannel(
      name: "com.bodock/window_overlay",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    overlayChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "setOverlayMode":
        var mode = 0
        if let m = call.arguments as? Int { mode = m }
        else if let b = call.arguments as? Bool { mode = b ? 1 : 0 }
        if mode == 1 || mode == 2 {
          self.isOpaque = false
          self.backgroundColor = .clear
          self.hasShadow = false
          self.level = .floating
          self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
          self.ignoresMouseEvents = (mode == 2)
          if let screen = self.screen ?? NSScreen.main {
            self.setFrame(screen.frame, display: true)
          }
          self.orderFrontRegardless()
        } else {
          self.isOpaque = true
          self.backgroundColor = .windowBackgroundColor
          self.hasShadow = true
          self.level = .normal
          self.ignoresMouseEvents = false
        }
        result(nil)
      case "setWebviewClickThrough":
        if let b = call.arguments as? Bool { self.ignoresMouseEvents = b }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
