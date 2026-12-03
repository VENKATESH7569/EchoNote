import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "EchoNote — AI Meeting Assistant"
    self.minSize = NSSize(width: 900, height: 620)

    RegisterGeneratedPlugins(registry: flutterViewController)
    EchoNoteMacAudioBridge.shared.register(
      with: flutterViewController.registrar(forPlugin: "EchoNoteMacAudioBridge"),
      window: self
    )

    super.awakeFromNib()
  }
}
