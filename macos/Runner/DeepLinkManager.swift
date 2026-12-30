import Cocoa
import FlutterMacOS

/// Forward the macOS custom URL Scheme (`agentos://`) to Flutter.
class DeepLinkManager {
  static weak var shared: DeepLinkManager?

  private let methodChannel: FlutterMethodChannel
  private var pendingUrl: String?

  init(messenger: FlutterBinaryMessenger) {
    methodChannel = FlutterMethodChannel(
      name: "dev.agentos.desktop/deep_link",
      binaryMessenger: messenger
    )
    DeepLinkManager.shared = self

    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "getInitialLink":
        let url = self.pendingUrl
        self.pendingUrl = nil
        result(url)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func handleUrl(_ urlString: String) {
    let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    pendingUrl = trimmed
    methodChannel.invokeMethod("onDeepLink", arguments: trimmed)
  }
}
