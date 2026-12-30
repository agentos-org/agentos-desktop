import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var appearanceChannel: FlutterMethodChannel?
  private var deepLinkManager: DeepLinkManager?
  private var notificationManager: NativeNotificationManager?
  private var lifecycleChannel: FlutterMethodChannel?
  private var appLookupChannel: FlutterMethodChannel?
  private var terminationTimeoutTimer: Timer?
  /// During a cold start `application(_:open:)` may run before Flutter is ready, so the URL is stashed first.
  private var pendingDeepLinkUrls: [String] = []

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows {
        if !window.isVisible {
          window.makeKeyAndOrderFront(self)
        }
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.servicesProvider = self

    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return
    }

    appearanceChannel = FlutterMethodChannel(
      name: "dev.agentos.desktop/appearance",
      binaryMessenger: controller.engine.binaryMessenger
    )
    appearanceChannel?.setMethodCallHandler { (call, result) in
      guard call.method == "setAppearance" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      guard let mode = args["mode"] as? String else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing 'mode'", details: nil))
        return
      }
      // Make native UI such as system popups and menus follow the theme the app selected
      switch mode {
      case "dark":
        NSApp.appearance = NSAppearance(named: .darkAqua)
      case "light":
        NSApp.appearance = NSAppearance(named: .aqua)
      default:
        NSApp.appearance = nil
      }
      result(true)
    }
    deepLinkManager = DeepLinkManager(messenger: controller.engine.binaryMessenger)
    // Native system notification bridge: also sets itself as the delegate of UNUserNotificationCenter,
    // and the response to launching the app by clicking a notification is cached until Dart calls `ready`.
    notificationManager = NativeNotificationManager(messenger: controller.engine.binaryMessenger)

    appLookupChannel = FlutterMethodChannel(
      name: "dev.agentos.desktop/app_lookup",
      binaryMessenger: controller.engine.binaryMessenger
    )
    appLookupChannel?.setMethodCallHandler { call, result in
      guard call.method == "bundlePath", let bundleId = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)?.path)
    }

    for url in pendingDeepLinkUrls {
      deepLinkManager?.handleUrl(url)
    }
    pendingDeepLinkUrls.removeAll()

    lifecycleChannel = FlutterMethodChannel(
      name: "com.agentos.desktop/lifecycle",
      binaryMessenger: controller.engine.binaryMessenger
    )

    lifecycleChannel?.setMethodCallHandler { [weak self] (call, result) in
      if call.method == "shutdownComplete" {
        self?.terminationTimeoutTimer?.invalidate()
        self?.terminationTimeoutTimer = nil
        NSApp.reply(toApplicationShouldTerminate: true)
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    lifecycleChannel?.invokeMethod("requestShutdown", arguments: nil)

    terminationTimeoutTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: false) { _ in
      NSApp.reply(toApplicationShouldTerminate: true)
    }

    return .terminateLater
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      let urlString = url.absoluteString
      if let manager = deepLinkManager {
        manager.handleUrl(urlString)
      } else {
        pendingDeepLinkUrls.append(urlString)
      }
    }
  }

  /// NSServices handler: receives file paths from Finder "Services" menu.
  @objc func sendWithAgentOS(
    _ pboard: NSPasteboard,
    userData: String,
    error errorPointer: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    guard let items = pboard.pasteboardItems else { return }
    var paths: [String] = []
    for item in items {
      if let urlStr = item.string(forType: .fileURL),
         let url = URL(string: urlStr) {
        paths.append(url.path)
      } else if let path = item.string(forType: NSPasteboard.PasteboardType("public.file-url")),
                let url = URL(string: path) {
        paths.append(url.path)
      }
    }
    guard !paths.isEmpty else { return }

    guard let jsonData = try? JSONSerialization.data(withJSONObject: paths) else {
      return
    }

    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "+/=")
    let base64 = jsonData.base64EncodedString()
    guard let encoded = base64.addingPercentEncoding(withAllowedCharacters: allowed) else {
      return
    }
    let deepLinkUrl = "agentos://nearby-send?files=\(encoded)"

    if let manager = deepLinkManager {
      manager.handleUrl(deepLinkUrl)
    } else {
      pendingDeepLinkUrls.append(deepLinkUrl)
    }

    for window in NSApp.windows {
      if !window.isVisible {
        window.makeKeyAndOrderFront(self)
      }
    }
    NSApp.activate(ignoringOtherApps: true)
  }
}
