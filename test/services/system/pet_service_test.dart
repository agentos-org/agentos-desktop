import 'dart:convert';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';

import 'package:agentos_desktop/apps/_framework/app_info.dart';
import 'package:agentos_desktop/services/system/pet_service.dart';

class _MemoryStore implements PetVisibilityStore {
  final List<bool> saved = [];

  @override
  bool wantsVisible = true;

  @override
  Future<void> save(bool visible) async {
    wantsVisible = visible;
    saved.add(visible);
  }
}

String _line(Map<String, Object?> body) =>
    '${PetMenuSnapshot.linePrefix}${jsonEncode(body)}';

void main() {
  group('PetMenuSnapshot.parseLine', () {
    test('parses visibility and nested menu entries', () {
      final snapshot = PetMenuSnapshot.parseLine(_line({
        'type': 'menu',
        'visible': true,
        'items': [
          {
            'kind': 'item',
            'id': 'visibility',
            'zh': '隐藏桌宠',
            'en': 'Hide Pet',
            'enabled': true,
          },
          {
            'kind': 'submenu',
            'zh': '切换猫咪',
            'en': 'Switch Cat',
            'items': [
              {
                'kind': 'item',
                'id': 'character-agentos',
                'zh': 'AgentOS',
                'en': 'AgentOS',
                'checked': true,
                'enabled': true,
              },
            ],
          },
          {'kind': 'separator'},
          {
            'kind': 'item',
            'id': 'talk',
            'zh': '和猫咪说句话…',
            'en': 'Talk to the Cat…',
            'enabled': false,
          },
        ],
      }));

      expect(snapshot, isNotNull);
      expect(snapshot!.visible, isTrue);
      expect(snapshot.items.map((e) => e.kind), [
        PetMenuKind.item,
        PetMenuKind.submenu,
        PetMenuKind.separator,
        PetMenuKind.item,
      ]);
      final submenu = snapshot.items[1];
      expect(submenu.label, '切换猫咪');
      expect(submenu.items.single.id, 'character-agentos');
      expect(submenu.items.single.checked, isTrue);
      expect(snapshot.items[0].checked, isNull);
      expect(snapshot.items[3].enabled, isFalse);
    });

    test('the published menu has no quit entry to expose', () {
      final snapshot = PetMenuSnapshot.parseLine(_line({
        'type': 'menu',
        'visible': false,
        'items': [
          {'kind': 'item', 'id': 'settings', 'zh': '设置…', 'en': 'Settings…'},
        ],
      }))!;
      expect(snapshot.visible, isFalse);
      expect(snapshot.items.where((e) => e.id == 'quit'), isEmpty);
    });

    test('ignores lines that are not menu messages', () {
      expect(PetMenuSnapshot.parseLine('AgentOS Pet ready'), isNull);
      expect(PetMenuSnapshot.parseLine('pet-link:not json'), isNull);
      expect(PetMenuSnapshot.parseLine(_line({'type': 'other'})), isNull);
      expect(PetMenuSnapshot.parseLine(_line({'visible': true})), isNull);
    });

    test('drops malformed entries but keeps the valid ones', () {
      final snapshot = PetMenuSnapshot.parseLine(_line({
        'type': 'menu',
        'visible': true,
        'items': [
          {'kind': 'item', 'zh': '没有 id', 'en': 'No id'},
          {'kind': 'unknown'},
          'text',
          {'kind': 'item', 'id': 'bath', 'zh': '洗澡', 'en': 'Give a Bath'},
        ],
      }))!;
      expect(snapshot.items.map((e) => e.id), ['bath']);
    });
  });

  group('PetService visibility', () {
    late _MemoryStore store;
    late PetService pet;
    late List<Map<String, Object?>> sent;
    var notifications = 0;

    String menuLine(bool visible) => _line({
          'type': 'menu',
          'visible': visible,
          'items': [
            {'kind': 'item', 'id': 'visibility', 'zh': '隐藏桌宠', 'en': 'Hide Pet'},
            {'kind': 'item', 'id': 'settings', 'zh': '设置…', 'en': 'Settings…'},
          ],
        });

    setUp(() {
      store = _MemoryStore();
      pet = PetService.withStore(store);
      sent = [];
      notifications = 0;
      pet.changes.listen((_) => notifications++);
      pet.debugAttach(send: (message) {
        sent.add(message);
        return true;
      });
    });

    test('the pet is shown by default after a fresh install', () {
      expect(PetService.withStore(_MemoryStore()).wantsVisible, isTrue);
    });

    test('a started pet counts as shown, the startup snapshot does not flip it', () {
      expect(pet.isRunning, isTrue);
      expect(pet.isVisible, isTrue);

      pet.debugHandleLine(menuLine(false)); // still starting up
      expect(pet.isVisible, isTrue);
      expect(store.saved, isEmpty);

      pet.debugHandleLine(menuLine(true)); // ready
      expect(pet.isVisible, isTrue);
      expect(pet.menu.map((e) => e.id), ['visibility', 'settings']);
      expect(sent, isEmpty);
      expect(store.saved, isEmpty);
    });

    test('hide updates the state at once, sends one command and remembers the choice', () async {
      pet.debugHandleLine(menuLine(true));
      final before = notifications;

      await pet.hide();

      expect(pet.isVisible, isFalse);
      expect(pet.isRunning, isTrue);
      expect(notifications, greaterThan(before));
      expect(sent, [
        {'type': 'command', 'id': 'visibility'},
      ]);
      expect(store.saved, [false]);

      // the pet confirms what is already known
      pet.debugHandleLine(menuLine(false));
      expect(pet.isVisible, isFalse);
      expect(store.saved, [false]);
    });

    test('show after hide sends the command again and remembers the choice', () async {
      pet.debugHandleLine(menuLine(true));
      await pet.hide();
      sent.clear();

      await pet.show();

      expect(pet.isVisible, isTrue);
      expect(sent, [
        {'type': 'command', 'id': 'visibility'},
      ]);
      expect(store.saved, [false, true]);
    });

    test('hide while the pet is still starting waits until it is ready', () async {
      await pet.hide();
      expect(pet.isVisible, isFalse);
      expect(sent, isEmpty);

      pet.debugHandleLine(menuLine(false)); // startup snapshot
      expect(sent, isEmpty);

      pet.debugHandleLine(menuLine(true)); // ready: the pet showed itself, now hide it
      expect(sent, [
        {'type': 'command', 'id': 'visibility'},
      ]);
      expect(pet.isVisible, isFalse);
      expect(store.saved, [false]);
    });

    test('show while a hide is pending cancels it', () async {
      await pet.hide();
      await pet.show();
      pet.debugHandleLine(menuLine(true));

      expect(pet.isVisible, isTrue);
      expect(sent, isEmpty);
      expect(store.saved, [false, true]);
    });

    test('hiding from inside the pet is remembered too', () {
      pet.debugHandleLine(menuLine(true));

      pet.debugHandleLine(menuLine(false));

      expect(pet.isVisible, isFalse);
      expect(store.saved, [false]);
    });

    test('an exiting pet keeps the saved choice', () async {
      pet.debugHandleLine(menuLine(true));
      await pet.show();
      expect(store.wantsVisible, isTrue);

      pet.debugExit();

      expect(pet.isRunning, isFalse);
      expect(pet.isVisible, isFalse);
      expect(pet.menu, isEmpty);
      expect(store.wantsVisible, isTrue);
    });
  });

  group('PetMenuEntry.withoutVisibility', () {
    PetMenuEntry item(String id) => PetMenuEntry(kind: PetMenuKind.item, id: id, zh: id);
    const separator = PetMenuEntry(kind: PetMenuKind.separator);

    test('drops the visibility entry wherever the pet puts it, with dangling separators', () {
      // Current pet: "隐藏" is last behind a separator
      final last = PetMenuEntry.withoutVisibility([
        item('bath'),
        separator,
        item('settings'),
        separator,
        item('visibility'),
      ]);
      expect(last.map((e) => e.kind), [PetMenuKind.item, PetMenuKind.separator, PetMenuKind.item]);
      expect(last.last.id, 'settings');

      // Older pet: visibility first
      final first = PetMenuEntry.withoutVisibility([
        item('visibility'),
        separator,
        item('bath'),
      ]);
      expect(first.map((e) => e.id), ['bath']);
    });
  });

  group('PetHostFrame', () {
    // A centered 1280x800 window as reported by window_manager.
    const bounds = Rect.fromLTWH(95, 78, 1280, 800);

    test('macOS passes the plugin bounds through (points, primary screen top-left origin)', () {
      final frame = PetHostFrame.fromWindowBounds(bounds, isWindows: false, devicePixelRatio: 2);
      expect(frame, const PetHostFrame(x: 95, y: 78, width: 1280, height: 800));
      expect(frame!.argument, '--host-frame=95.0,78.0,1280.0,800.0');
    });

    test('Windows multiplies the logical bounds back to physical pixels', () {
      // 1920x1080 at 150%: the plugin divided the physical rect by 1.5.
      final frame = PetHostFrame.fromWindowBounds(
        const Rect.fromLTWH(160, 120, 853.4, 480),
        isWindows: true,
        devicePixelRatio: 1.5,
      );
      expect(frame!.argument, '--host-frame=240.0,180.0,1280.1,720.0');
    });

    test('keeps negative origins of displays left of or above the primary one', () {
      final frame = PetHostFrame.fromWindowBounds(
        const Rect.fromLTWH(-1440.5, -200, 1280, 800),
        isWindows: false,
        devicePixelRatio: 1,
      );
      expect(frame!.argument, '--host-frame=-1440.5,-200.0,1280.0,800.0');
    });

    test('an unusable pixel ratio on Windows falls back to 1', () {
      for (final ratio in [0.0, -1.0, double.nan, double.infinity]) {
        final frame = PetHostFrame.fromWindowBounds(bounds, isWindows: true, devicePixelRatio: ratio);
        expect(frame, const PetHostFrame(x: 95, y: 78, width: 1280, height: 800), reason: '$ratio');
      }
    });

    test('rejects bounds that cannot describe a window', () {
      for (final broken in [
        Rect.zero,
        const Rect.fromLTWH(0, 0, 0, 800),
        const Rect.fromLTWH(0, 0, 1280, -1),
        const Rect.fromLTWH(double.nan, 0, 1280, 800),
        const Rect.fromLTWH(0, double.infinity, 1280, 800),
      ]) {
        expect(
          PetHostFrame.fromWindowBounds(broken, isWindows: false, devicePixelRatio: 1),
          isNull,
          reason: '$broken',
        );
      }
    });
  });

  group('AppInfo.isSystemBuiltIn', () {
    test('defaults to false and survives a JSON round trip', () {
      const regular = AppInfo(id: 'regular', name: 'Regular');
      expect(regular.isSystemBuiltIn, isFalse);

      const system = AppInfo(id: 'agentos-pet', name: 'Desktop Pet', isSystemBuiltIn: true);
      expect(AppInfo.fromJson(system.toJson()).isSystemBuiltIn, isTrue);
      expect(AppInfo.fromJson(regular.toJson()).isSystemBuiltIn, isFalse);
    });
  });
}
