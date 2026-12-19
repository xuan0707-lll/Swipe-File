import Cocoa
import FlutterMacOS

final class MainFlutterWindow: InspirationWindow {
  private var discovery: DiscoveryBridge?

  override func awakeFromNib() {
    let controller = FlutterViewController()
    discovery = DiscoveryBridge(engine: controller.engine)
    RegisterGeneratedPlugins(registry: controller)

    styleMask.insert(.fullSizeContentView)
    isReleasedWhenClosed = false
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    title = "灵感库"
    contentViewController = controller
    enableEditor(engine: controller.engine)
    contentMinSize = NSSize(width: 960, height: 620)
    let screenSize = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1230, height: 800)
    setContentSize(NSSize(width: min(1230, max(960, screenSize.width - 24)),
                          height: min(800, max(620, screenSize.height - 24))))
    center()
    super.awakeFromNib()
  }
}
