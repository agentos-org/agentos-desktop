import 'package:agentos_desktop/apps/nearby_transfer/nearby_transfer_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;

  setUp(() {
    NearbyTransferNavigation.reset();
    now = DateTime(2026, 11, 2, 12);
    NearbyTransferNavigation.clock = () => now;
  });

  tearDown(NearbyTransferNavigation.reset);

  test('应用已打开时直接交给处理器，不留待执行意图', () {
    final calls = <int>[];
    NearbyTransferNavigation.attach(calls.add);

    NearbyTransferNavigation.request(NearbyTransferNavigation.receive);

    expect(calls, <int>[NearbyTransferNavigation.receive]);
    expect(NearbyTransferNavigation.takePending(), isNull);
  });

  test('应用未打开时记录意图，打开后消费一次', () {
    NearbyTransferNavigation.request(NearbyTransferNavigation.receive);

    expect(
      NearbyTransferNavigation.takePending(),
      NearbyTransferNavigation.receive,
    );
    expect(NearbyTransferNavigation.takePending(), isNull);
  });

  test('待执行意图超过有效期后作废', () {
    NearbyTransferNavigation.request(NearbyTransferNavigation.receive);
    now = now.add(
      NearbyTransferNavigation.pendingValidity + const Duration(seconds: 1),
    );

    expect(NearbyTransferNavigation.takePending(), isNull);
  });

  test('有效期内仍可消费', () {
    NearbyTransferNavigation.request(NearbyTransferNavigation.settings);
    now = now.add(NearbyTransferNavigation.pendingValidity);

    expect(
      NearbyTransferNavigation.takePending(),
      NearbyTransferNavigation.settings,
    );
  });

  test('摘除处理器后回到记录意图模式', () {
    final calls = <int>[];
    void handler(int index) => calls.add(index);
    NearbyTransferNavigation.attach(handler);
    NearbyTransferNavigation.detach(handler);

    NearbyTransferNavigation.request(NearbyTransferNavigation.receive);

    expect(calls, isEmpty);
    expect(
      NearbyTransferNavigation.takePending(),
      NearbyTransferNavigation.receive,
    );
  });

  test('旧控制器销毁时不会误摘新控制器的处理器', () {
    final oldCalls = <int>[];
    final newCalls = <int>[];
    void oldHandler(int index) => oldCalls.add(index);
    void newHandler(int index) => newCalls.add(index);
    NearbyTransferNavigation.attach(oldHandler);
    NearbyTransferNavigation.attach(newHandler);
    NearbyTransferNavigation.detach(oldHandler);

    NearbyTransferNavigation.request(NearbyTransferNavigation.receive);

    expect(oldCalls, isEmpty);
    expect(newCalls, <int>[NearbyTransferNavigation.receive]);
  });
}
