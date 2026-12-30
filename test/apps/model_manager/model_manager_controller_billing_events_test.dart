import 'package:agentos_desktop/apps/model_manager/controllers/model_manager_controller.dart';
import 'package:agentos_desktop/kernel/event/event_bus.dart';
import 'package:agentos_desktop/kernel/event/events.dart';
import 'package:flutter_test/flutter_test.dart';

/// A billing event nobody reacts to.
class _OtherBillingEvent extends BillingEvent {}

/// Skip the heavyweight initialization of [ModelManagerController] (system info / Hive / download recovery, etc.)
/// and count the platform model refreshes instead of hitting the network.
class _TestModelManagerController extends ModelManagerController {
  int refreshCalls = 0;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> refreshRemoteModels() async {
    refreshCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _TestModelManagerController controller;

  setUp(() {
    controller = _TestModelManagerController();
  });

  tearDown(() {
    // ignore: invalid_use_of_protected_member
    controller.onClose();
  });

  Future<void> emit(BillingEvent event) async {
    eventBus.emit<BillingEvent>(event);
    await pumpEventQueue();
  }

  group('pay-as-you-go changes', () {
    test('reload the platform models', () async {
      controller.startBillingEventListener();

      await emit(PayAsYouGoChangedEvent());

      expect(controller.refreshCalls, 1);
    });

    test('reload them every time the strategy is saved', () async {
      controller.startBillingEventListener();

      await emit(PayAsYouGoChangedEvent());
      await emit(PayAsYouGoChangedEvent());

      expect(controller.refreshCalls, 2);
    });

    test('other billing events do not reload them', () async {
      controller.startBillingEventListener();

      await emit(_OtherBillingEvent());

      expect(controller.refreshCalls, 0);
    });

    test('are ignored until the listener is started', () async {
      await emit(PayAsYouGoChangedEvent());

      expect(controller.refreshCalls, 0);
    });

    test('starting the listener twice keeps a single subscription', () async {
      controller.startBillingEventListener();
      controller.startBillingEventListener();

      await emit(PayAsYouGoChangedEvent());

      expect(controller.refreshCalls, 1);
    });

    test('are ignored after the controller is closed', () async {
      controller.startBillingEventListener();
      // ignore: invalid_use_of_protected_member
      controller.onClose();

      await emit(PayAsYouGoChangedEvent());

      expect(controller.refreshCalls, 0);
    });
  });
}
