import Cocoa
import FlutterMacOS
import UserNotifications

/// Bridge native notification requests from the Flutter side to `UNUserNotificationCenter`.
///
/// Channel: `dev.agentos.desktop/notification`
/// - Dart -> native: `initialize` / `show` / `update` / `remove` / `ready`
/// - native -> Dart: `onEvent` (`activated` / `action` / `dismissed`)
///
/// Conventions:
/// - the notification `identifier` is the id given by the Dart side, and delivering again with the same id replaces it;
/// - the payload is stored in `userInfo` as a JSON string, so a click after a cold start can still be passed back as is;
/// - before Dart calls `ready`, user action events are cached, to avoid losing clicks during a cold start;
/// - macOS notifications have no native progress bar, so `supportsProgressUpdate = false`,
///   and progress notifications only deliver the "start" one, with the result handled by NotifyKit's completion notification.
final class NativeNotificationManager: NSObject, UNUserNotificationCenterDelegate {
  static weak var shared: NativeNotificationManager?

  private let channel: FlutterMethodChannel
  private let center = UNUserNotificationCenter.current()

  /// User action events cached before the Dart-side listener is ready.
  private var pendingEvents: [[String: Any]] = []
  private var dartReady = false

  /// Action categories already registered (key = category id).
  private var categories: [String: UNNotificationCategory] = [:]

  private let tempDir: URL

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "dev.agentos.desktop/notification",
      binaryMessenger: messenger
    )
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("agentos_notification_attachments", isDirectory: true)
    super.init()
    NativeNotificationManager.shared = self

    // Must be set before the app finishes launching, to receive the response of "launching the app by clicking a notification".
    center.delegate = self

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      self.handle(call, result: result)
    }
  }

  // MARK: - Method channel

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "initialize":
      result([
        "supported": true,
        "supportsProgressUpdate": false,
        "supportsActions": true,
      ])
    case "ready":
      dartReady = true
      flushPendingEvents()
      result(nil)
    case "show":
      guard let args = call.arguments as? [String: Any] else {
        result(Self.failure("invalid arguments (expected a map)"))
        return
      }
      show(args, result: result)
    case "update":
      // macOS does not support updating progress in place; return idempotently.
      result(nil)
    case "remove":
      let args = call.arguments as? [String: Any] ?? [:]
      let ids = (args["ids"] as? [String]) ?? []
      if !ids.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Show

  private func show(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let id = args["id"] as? String, !id.isEmpty else {
      result(Self.failure("missing notification id"))
      return
    }

    ensureAuthorized { [weak self] status in
      guard let self else {
        result(Self.failure("notification manager was released"))
        return
      }
      switch status {
      case .authorized:
        break
      case .denied:
        result("denied")
        return
      case .failed(let reason):
        result(Self.failure(reason))
        return
      }

      let content = UNMutableNotificationContent()
      content.title = (args["title"] as? String) ?? ""
      content.body = (args["body"] as? String) ?? ""
      if let subtitle = args["subtitle"] as? String, !subtitle.isEmpty {
        content.subtitle = subtitle
      }
      if let groupId = args["groupId"] as? String, !groupId.isEmpty {
        content.threadIdentifier = groupId
      }
      if (args["silent"] as? Bool) == false {
        content.sound = .default
      }

      var userInfo: [String: Any] = ["id": id]
      if let payload = args["payload"] as? [String: Any],
        JSONSerialization.isValidJSONObject(payload),
        let data = try? JSONSerialization.data(withJSONObject: payload),
        let json = String(data: data, encoding: .utf8)
      {
        userInfo["payloadJSON"] = json
      }
      content.userInfo = userInfo

      if let actions = args["actions"] as? [[String: Any]], !actions.isEmpty {
        content.categoryIdentifier = self.registerCategory(actions)
      }

      if let iconPath = args["iconPath"] as? String, !iconPath.isEmpty,
        let attachment = self.makeAttachment(iconPath)
      {
        content.attachments = [attachment]
      }

      // trigger = nil: deliver immediately; the same identifier replaces the existing notification.
      let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
      self.center.add(request) { error in
        DispatchQueue.main.async {
          if let error {
            result(Self.failure("add request error: \(Self.describe(error))"))
            return
          }
          result("delivered")
          // Fallback: when the Dart side exits unexpectedly, decision-type notifications are not left behind permanently after they expire.
          if let ttlMs = args["ttlMs"] as? Int, ttlMs > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ttlMs)) {
              self.center.removeDeliveredNotifications(withIdentifiers: [id])
            }
          }
        }
      }
    }
  }

  private enum AuthStatus {
    case authorized
    case denied
    /// Failure to read / request the authorization status, with a readable reason attached (which appears as is in the Dart logs).
    case failed(String)
  }

  /// Failure result returned to Dart: `failed: <reason>`. The Dart side recognizes it by the `failed` prefix and writes the reason to the log.
  private static func failure(_ reason: String) -> String {
    return "failed: \(reason)"
  }

  /// `domain/code/description`, with a hint for the most common "unsigned" case.
  private static func describe(_ error: Error) -> String {
    let ns = error as NSError
    var text = "\(ns.domain) code=\(ns.code) (\(ns.localizedDescription))"
    if ns.domain == UNErrorDomain, ns.code == UNError.Code.notificationsNotAllowed.rawValue {
      text += " - notifications are not allowed for this app; "
        + "a build without a code signature (e.g. Debug with CODE_SIGNING_ALLOWED=NO) "
        + "cannot register with the notification center"
    }
    return text
  }

  /// Read the authorization status; show the system authorization popup on first use.
  ///
  /// System callbacks may run on any queue; here they are switched back to the main thread uniformly,
  /// because afterwards the category cache must be accessed and Flutter's `FlutterResult` replied to.
  private func ensureAuthorized(_ completion: @escaping (AuthStatus) -> Void) {
    let finish: (AuthStatus) -> Void = { status in
      DispatchQueue.main.async { completion(status) }
    }
    center.getNotificationSettings { [weak self] settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        finish(.authorized)
      case .denied:
        finish(.denied)
      case .notDetermined:
        self?.center.requestAuthorization(options: [.alert, .sound]) { granted, error in
          if let error {
            finish(.failed("authorization request error: \(Self.describe(error))"))
          } else {
            finish(granted ? .authorized : .denied)
          }
        }
      @unknown default:
        finish(.failed("unknown authorization status \(settings.authorizationStatus.rawValue)"))
      }
    }
  }

  // MARK: - Categories / attachments

  /// Register (or reuse) a `UNNotificationCategory` by the action set, and return its id.
  ///
  /// The id is derived deterministically from the action content (not relying on an in-process random hash), guaranteeing the buttons on old notifications remain usable after a restart.
  private func registerCategory(_ actions: [[String: Any]]) -> String {
    let signature = actions.map { action -> String in
      let id = (action["id"] as? String) ?? ""
      let title = (action["title"] as? String) ?? ""
      let destructive = (action["destructive"] as? Bool) == true
      let foreground = (action["foreground"] as? Bool) == true
      return "\(id)|\(title)|\(destructive)|\(foreground)"
    }.joined(separator: ";")
    let categoryId = "agentos.actions.\(fnv1a(signature))"

    if categories[categoryId] != nil {
      return categoryId
    }

    let unActions: [UNNotificationAction] = actions.compactMap { action in
      guard let id = action["id"] as? String, let title = action["title"] as? String else {
        return nil
      }
      var options: UNNotificationActionOptions = []
      if (action["destructive"] as? Bool) == true { options.insert(.destructive) }
      if (action["foreground"] as? Bool) == true { options.insert(.foreground) }
      return UNNotificationAction(identifier: id, title: title, options: options)
    }

    let category = UNNotificationCategory(
      identifier: categoryId,
      actions: unActions,
      intentIdentifiers: [],
      options: [.customDismissAction]
    )
    categories[categoryId] = category
    center.setNotificationCategories(Set(categories.values))
    return categoryId
  }

  private func fnv1a(_ text: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(hash, radix: 16)
  }

  /// `UNNotificationAttachment` "moves" the file into the system, so a copy needs to be made first.
  private func makeAttachment(_ path: String) -> UNNotificationAttachment? {
    let source = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: source.path) else { return nil }
    do {
      try FileManager.default.createDirectory(
        at: tempDir, withIntermediateDirectories: true)
      let copy = tempDir.appendingPathComponent(
        "\(UUID().uuidString).\(source.pathExtension.isEmpty ? "png" : source.pathExtension)")
      try FileManager.default.copyItem(at: source, to: copy)
      return try UNNotificationAttachment(identifier: "icon", url: copy, options: nil)
    } catch {
      return nil
    }
  }

  // MARK: - UNUserNotificationCenterDelegate

  /// Still show the banner when the app is in the foreground (whether to send notifications in the foreground is decided by the Dart-side policy, for example nearby transfer sends them in the foreground too).
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let request = response.notification.request
    var event: [String: Any] = ["id": request.identifier]

    switch response.actionIdentifier {
    case UNNotificationDefaultActionIdentifier:
      event["type"] = "activated"
    case UNNotificationDismissActionIdentifier:
      event["type"] = "dismissed"
    default:
      event["type"] = "action"
      event["actionId"] = response.actionIdentifier
    }

    if let json = request.content.userInfo["payloadJSON"] as? String,
      let data = json.data(using: .utf8),
      let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      event["payload"] = payload
    } else {
      event["payload"] = [String: Any]()
    }

    DispatchQueue.main.async { [weak self] in
      self?.emit(event)
      completionHandler()
    }
  }

  // MARK: - Events

  private func emit(_ event: [String: Any]) {
    if dartReady {
      channel.invokeMethod("onEvent", arguments: event)
    } else {
      pendingEvents.append(event)
    }
  }

  private func flushPendingEvents() {
    let events = pendingEvents
    pendingEvents.removeAll()
    for event in events {
      channel.invokeMethod("onEvent", arguments: event)
    }
  }
}
