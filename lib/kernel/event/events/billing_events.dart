// Billing event definitions
//
// Provides the event types for billing changes, used for cross-module notification.

/// Billing event base class
abstract class BillingEvent {
  final DateTime timestamp;

  BillingEvent() : timestamp = DateTime.now();
}

/// The user's pay-as-you-go strategy was saved on the server (turned on, turned off or switched).
///
/// The server resolves the billing route per request, so the system model list it returns can be
/// different afterwards; listeners that show that list should reload it.
class PayAsYouGoChangedEvent extends BillingEvent {}
