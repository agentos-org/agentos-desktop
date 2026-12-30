/// Page navigation intent of the nearby transfer app.
///
/// After a system notification is clicked, the nearby transfer app needs to jump to the given page:
/// - the app is already open: switch pages directly through the attached handler;
/// - the app is not open yet (or is starting): record the intent first, and the controller consumes it in `onInit`.
///
/// The intent has a validity period, to avoid a wrong page jump when the app is opened long after a failed launch.
class NearbyTransferNavigation {
  NearbyTransferNavigation._();

  /// Page index, consistent with `NearbyTransferController.currentNavIndex`.
  static const int send = 0;
  static const int receive = 1;
  static const int settings = 2;

  /// Validity period of the pending intent.
  static const Duration pendingValidity = Duration(seconds: 5);

  /// Source of the current time, replaceable in tests.
  static DateTime Function() clock = DateTime.now;

  static void Function(int index)? _handler;
  static int? _pendingIndex;
  static DateTime? _pendingAt;

  /// Request the nearby transfer app to jump to page [index].
  static void request(int index) {
    final handler = _handler;
    if (handler != null) {
      handler(index);
      return;
    }
    _pendingIndex = index;
    _pendingAt = clock();
  }

  /// Take out the pending intent that has not expired yet (cleared once taken).
  static int? takePending() {
    final index = _pendingIndex;
    final at = _pendingAt;
    _pendingIndex = null;
    _pendingAt = null;
    if (index == null || at == null) return null;
    if (clock().difference(at) > pendingValidity) return null;
    return index;
  }

  /// Attach the page switch handler after the app opens.
  static void attach(void Function(int index) handler) {
    _handler = handler;
  }

  /// Detach the handler after the app closes.
  static void detach([void Function(int index)? handler]) {
    if (handler != null && _handler != handler) return;
    _handler = null;
  }

  /// Clear all state (used in tests only).
  static void reset() {
    _handler = null;
    _pendingIndex = null;
    _pendingAt = null;
    clock = DateTime.now;
  }
}
