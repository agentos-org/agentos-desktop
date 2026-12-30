import 'package:agentos_api/agentos_api.dart' show AppOpenToolFunction;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:agentos_desktop/apps/opentool/widgets/app_open_tool_panel.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_manager.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_models.dart';
import 'package:agentos_desktop/services/opentool/app_open_tool_store.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Store implements AppOpenToolStore {
  @override
  Map<String, AppOpenToolRecord> read() => {};
  @override
  Future<void> write(Map<String, AppOpenToolRecord> records) async {}
}

class _Manager extends AppOpenToolManager {
  _Manager() : super(store: _Store());

  final updates = StreamController<void>.broadcast(sync: true);
  var online = true;
  var refreshCount = 0;
  List<AppOpenToolView> leadingApps = [];
  var record = const AppOpenToolRecord(
    bundleId: 'com.example.vitul',
    name: 'Vitul',
    version: '1.0.0',
    trusted: false,
    enabledMethods: {},
    functions: [
      AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
    ],
  );

  @override
  Stream<void> get changes => updates.stream;
  @override
  List<AppOpenToolView> get apps => [
    ...leadingApps,
    AppOpenToolView(record: record, online: online),
  ];
  @override
  Future<void> approveIdentity(String bundleId) async {
    record = record.copyWith(trusted: true);
    updates.add(null);
  }

  @override
  Future<void> setMethodEnabled(
    String bundleId,
    String method,
    bool enabled,
  ) async {
    final methods = Set<String>.from(record.enabledMethods);
    if (enabled) {
      methods.add(method);
    } else {
      methods.remove(method);
    }
    record = record.copyWith(enabledMethods: methods);
    updates.add(null);
  }

  @override
  Future<void> setAllMethodsEnabled(String bundleId, bool enabled) async {
    record = record.copyWith(
      enabledMethods: enabled
          ? record.functions.map((function) => function.name).toSet()
          : {},
    );
    updates.add(null);
  }

  @override
  Future<void> refresh(String bundleId) async {
    refreshCount++;
  }
}

void main() {
  testWidgets('user confirms app and keeps its grants after disconnect', (
    tester,
  ) async {
    final manager = _Manager();
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AppOpenToolPanel(color: Colors.blue, manager: manager),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Needs confirmation'), findsOneWidget);
    expect(find.text('com.example.vitul · 1.0.0'), findsOneWidget);
    expect(find.text('publish'), findsNothing);
    expect(find.text('Confirm app'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('app-tools-enable-all-com.example.vitul')),
    );
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsNothing);
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Switch>(
            find.byKey(
              const ValueKey('app-tools-enable-all-com.example.vitul'),
            ),
          )
          .onChanged,
      isNull,
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Confirm app'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm app identifier'), findsOneWidget);
    expect(
      find.textContaining('The app declares its own identifier.'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('com.example.vitul'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm app'));
    await tester.pumpAndSettle();
    expect(manager.record.trusted, isTrue);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, contains('publish'));
    manager.online = false;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(
      find.text(
        'No running app tools. Open a supported app to manage it here.',
      ),
      findsOneWidget,
    );
    expect(manager.record.enabledMethods, contains('publish'));

    manager.online = true;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, isEmpty);
  });

  testWidgets('header switch handles all and partial grants', (tester) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(
      trusted: true,
      enabledMethods: {'publish'},
      functions: const [
        AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
        AppOpenToolFunction(name: 'read', description: 'Read a post'),
      ],
    );
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AppOpenToolPanel(color: Colors.blue, manager: manager),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final header = find.byKey(
      const ValueKey('app-tools-header-com.example.vitul'),
    );
    final all = find.byKey(
      const ValueKey('app-tools-enable-all-com.example.vitul'),
    );
    final refresh = find.byTooltip('Refresh functions');
    expect(find.descendant(of: header, matching: all), findsOneWidget);
    expect(find.descendant(of: header, matching: refresh), findsOneWidget);
    expect(tester.widget<Switch>(all).value, isTrue);
    expect(find.text('Partially enabled'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(tester.getSemantics(all).value, contains('Partially enabled'));
    semantics.dispose();
    expect(
      tester.widget<Switch>(all).thumbIcon!.resolve({
        WidgetState.selected,
      })!.icon,
      Icons.remove,
    );
    expect(
      tester.getRect(refresh).right,
      lessThanOrEqualTo(tester.getRect(find.text('Partially enabled')).left),
    );
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(manager.refreshCount, 1);
    expect(find.byType(SwitchListTile), findsNothing);

    await tester.tap(find.text('Partially enabled'));
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, {'publish', 'read'});
    expect(tester.widget<Switch>(all).value, isTrue);
    expect(tester.widget<Switch>(all).thumbIcon, isNull);
    expect(find.text('Enable all'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);

    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, isEmpty);
    expect(tester.widget<Switch>(all).value, isFalse);
    expect(find.byType(SwitchListTile), findsNothing);

    await tester.tap(all);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text('Functions'), findsNothing);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(manager.refreshCount, 2);
    expect(find.byType(SwitchListTile), findsNWidgets(2));

    await tester.tap(find.widgetWithText(SwitchListTile, 'publish'));
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, {'read'});
    expect(tester.widget<Switch>(all).value, isTrue);
    expect(find.text('Partially enabled'), findsOneWidget);

    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, {'publish', 'read'});
    manager.online = false;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsNothing);
    expect(refresh, findsNothing);
    expect(all, findsNothing);
    expect(manager.record.enabledMethods, {'publish', 'read'});
    manager.online = true;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsOneWidget);
    expect(tester.widget<Switch>(all).value, isTrue);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, isEmpty);
    expect(tester.widget<Switch>(all).value, isFalse);
  });

  testWidgets('new functions make the collapsed switch partial', (
    tester,
  ) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(
      trusted: true,
      enabledMethods: {'publish'},
    );
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Enable all'), findsOneWidget);
    manager.record = manager.record.copyWith(
      functions: const [
        AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
        AppOpenToolFunction(name: 'read', description: 'Read a post'),
      ],
    );
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Partially enabled'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('app-tools-enable-all-com.example.vitul')),
    );
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, {'publish', 'read'});
    expect(find.text('Enable all'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('only connected apps appear when some apps are offline', (
    tester,
  ) async {
    final manager = _Manager();
    manager.online = false;
    manager.record = manager.record.copyWith(
      trusted: true,
      enabledMethods: {'publish'},
    );
    manager.leadingApps = [
      AppOpenToolView(
        online: true,
        record: const AppOpenToolRecord(
          bundleId: 'com.example.other',
          name: 'Other app',
          version: '1.0.0',
          trusted: true,
          enabledMethods: {},
          functions: [],
        ),
      ),
    ];
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsNothing);
    expect(find.text('Other app'), findsOneWidget);
    expect(manager.record.enabledMethods, {'publish'});

    manager.online = true;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsOneWidget);
    expect(find.text('Other app'), findsOneWidget);
    expect(
      tester
          .widget<Switch>(
            find.byKey(
              const ValueKey('app-tools-enable-all-com.example.vitul'),
            ),
          )
          .value,
      isTrue,
    );

    manager.online = false;
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsNothing);
    expect(find.text('Other app'), findsOneWidget);
    expect(manager.record.enabledMethods, {'publish'});
  });

  for (final locale in [const Locale('zh', 'CN'), const Locale('en', 'US')]) {
    testWidgets(
      'partial state stays readable with stale $locale translations',
      (tester) async {
        final manager = _Manager();
        manager.record = manager.record.copyWith(
          trusted: true,
          enabledMethods: {'publish'},
          functions: const [
            AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
            AppOpenToolFunction(name: 'read', description: 'Read a post'),
          ],
        );
        addTearDown(manager.updates.close);
        await tester.pumpWidget(
          GetMaterialApp(
            translations: AppTranslations(),
            locale: locale,
            fallbackLocale: const Locale('en', 'US'),
            home: Scaffold(
              body: AppOpenToolPanel(
                color: Colors.blue,
                manager: manager,
                iconLoader: (_) async => null,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final localeKey = '${locale.languageCode}_${locale.countryCode}';
        final original = Get.translations[localeKey]!;
        Get.translations[localeKey] = Map<String, String>.of(original)
          ..remove('appToolsPartiallyEnabled');
        try {
          manager.updates.add(null);
          await tester.pumpAndSettle();
          final expected = locale.languageCode == 'zh'
              ? '部分打开'
              : 'Partially enabled';
          final status = locale.languageCode == 'zh' ? '运行中' : 'Running';
          expect(find.text(expected), findsOneWidget);
          expect(find.text('appToolsPartiallyEnabled'), findsNothing);
          expect(
            tester.getRect(find.text(expected)).left -
                tester.getRect(find.text(status)).right,
            greaterThanOrEqualTo(12),
          );
          final semantics = tester.ensureSemantics();
          try {
            await tester.pump();
            expect(
              tester
                  .getSemantics(
                    find.byKey(
                      const ValueKey('app-tools-enable-all-com.example.vitul'),
                    ),
                  )
                  .value,
              contains(expected),
            );
          } finally {
            semantics.dispose();
          }
        } finally {
          Get.translations[localeKey] = original;
        }
      },
    );
  }

  for (final width in [320.0, 440.0, 600.0, 720.0]) {
    testWidgets('header fits at width $width with larger text', (tester) async {
      final manager = _Manager();
      manager.record = manager.record.copyWith(
        trusted: true,
        enabledMethods: {'publish'},
        functions: const [
          AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
          AppOpenToolFunction(name: 'read', description: 'Read a post'),
        ],
      );
      addTearDown(manager.updates.close);
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        GetMaterialApp(
          translations: AppTranslations(),
          locale: const Locale('en', 'US'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: AppOpenToolPanel(
              color: Colors.blue,
              manager: manager,
              iconLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Partially enabled'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey('app-tools-enable-all-com.example.vitul')),
      );
      await tester.pumpAndSettle();
      expect(manager.record.enabledMethods, {'publish', 'read'});
      expect(find.byType(SwitchListTile), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('app cards start collapsed and toggle from their headers', (
    tester,
  ) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(trusted: true);
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vitul'), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('publish'), findsNothing);
    expect(find.byTooltip('Refresh functions'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    final placeholder = find.byKey(
      const ValueKey('app-tools-icon-placeholder-com.example.vitul'),
    );
    expect(placeholder, findsOneWidget);
    final header = find.byKey(
      const ValueKey('app-tools-header-com.example.vitul'),
    );
    final collapsedHeader = tester.getRect(header);
    expect(collapsedHeader.height, lessThanOrEqualTo(80));
    final nameRect = tester.getRect(find.text('Vitul'));
    final bundleRect = tester.getRect(find.text('com.example.vitul · 1.0.0'));
    expect(nameRect.left, closeTo(bundleRect.left, 0.1));
    expect(
      tester.getRect(placeholder).center.dy,
      closeTo((nameRect.top + bundleRect.bottom) / 2, 2),
    );

    // The header menu remains usable without opening the tool set.
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(find.text('Forget app'), findsOneWidget);
    expect(find.text('publish'), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();

    await tester.tap(find.text('com.example.vitul · 1.0.0'));
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsOneWidget);
    expect(find.byTooltip('Refresh functions'), findsOneWidget);
    expect(find.text('Functions'), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(tester.getRect(header).height, closeTo(collapsedHeader.height, 0.1));
    final divider = tester.getRect(
      find.byKey(const ValueKey('app-tools-divider-com.example.vitul')),
    );
    expect(divider.left, closeTo(collapsedHeader.left, 0.1));
    expect(divider.right, closeTo(collapsedHeader.right, 0.1));
    final functionRect = tester.getRect(
      find.byKey(
        const ValueKey('app-tools-function-com.example.vitul-publish'),
      ),
    );
    expect(functionRect.left, closeTo(collapsedHeader.left + 16, 1));
    expect(functionRect.top - divider.bottom, closeTo(12, 1));

    await tester.tap(find.byIcon(Icons.keyboard_arrow_up));
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);

    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsOneWidget);

    await tester.tap(placeholder);
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsNothing);
  });

  testWidgets('app cards keep independent expansion after list changes', (
    tester,
  ) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(trusted: true);
    addTearDown(manager.updates.close);
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(color: Colors.blue, manager: manager),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsOneWidget);

    manager.leadingApps = [
      AppOpenToolView(
        online: true,
        record: const AppOpenToolRecord(
          bundleId: 'com.example.other',
          name: 'Other app',
          version: '1.0.0',
          trusted: true,
          enabledMethods: {},
          functions: [
            AppOpenToolFunction(name: 'other_function', description: ''),
          ],
        ),
      ),
    ];
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsOneWidget);
    expect(find.text('other_function'), findsNothing);

    await tester.tap(find.text('Other app'));
    await tester.pumpAndSettle();
    expect(find.text('other_function'), findsOneWidget);
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text('publish'), findsNothing);
    expect(find.text('other_function'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('reopening a running app keeps its layout in $brightness', (
      tester,
    ) async {
      final manager = _Manager();
      manager.record = manager.record.copyWith(
        trusted: true,
        enabledMethods: {'publish', 'read'},
        functions: const [
          AppOpenToolFunction(name: 'publish', description: 'Publish a post'),
          AppOpenToolFunction(name: 'read', description: 'Read a post'),
        ],
      );
      addTearDown(manager.updates.close);
      tester.view.physicalSize = const Size(720, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        GetMaterialApp(
          translations: AppTranslations(),
          locale: const Locale('en', 'US'),
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: AppOpenToolPanel(
              color: Colors.blue,
              manager: manager,
              iconLoader: (_) async => null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final header = find.byKey(
        const ValueKey('app-tools-header-com.example.vitul'),
      );
      final divider = find.byKey(
        const ValueKey('app-tools-divider-com.example.vitul'),
      );
      final publish = find.byKey(
        const ValueKey('app-tools-function-com.example.vitul-publish'),
      );
      final read = find.byKey(
        const ValueKey('app-tools-function-com.example.vitul-read'),
      );
      final all = find.byKey(
        const ValueKey('app-tools-enable-all-com.example.vitul'),
      );

      await tester.tap(find.text('Vitul'));
      await tester.pumpAndSettle();
      final initialLayout = [
        header,
        divider,
        publish,
        read,
        all,
      ].map(tester.getRect).toList();
      expect(tester.widget<Switch>(all).value, isTrue);
      expect(find.byTooltip('Refresh functions'), findsOneWidget);

      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('Vitul'));
        await tester.pumpAndSettle();
        expect(publish, findsNothing);
        await tester.tap(find.text('Vitul'));
        await tester.pumpAndSettle();
        expect(
          [header, divider, publish, read, all].map(tester.getRect).toList(),
          initialLayout,
        );
        expect(tester.widget<Switch>(all).value, isTrue);
        expect(
          tester
              .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, 'publish'),
              )
              .value,
          isTrue,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the expanded layout fits long descriptions in dark mode', (
    tester,
  ) async {
    final manager = _Manager();
    const description =
        'Publish a post with the selected account. The function validates '
        'the channel, accepts optional parameters, and returns the result.';
    manager.record = manager.record.copyWith(
      trusted: true,
      functions: const [
        AppOpenToolFunction(name: 'publish', description: description),
      ],
    );
    addTearDown(manager.updates.close);
    tester.view.physicalSize = const Size(440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.2)),
          child: child!,
        ),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text(description), findsOneWidget);
    expect(tester.getSize(find.text(description)).height, greaterThan(40));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(manager.record.enabledMethods, contains('publish'));
  });

  testWidgets('expanded apps without functions show an empty state', (
    tester,
  ) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(trusted: true, functions: []);
    addTearDown(manager.updates.close);
    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: (_) async => null,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    expect(find.text('No functions available'), findsOneWidget);
    expect(find.byTooltip('Refresh functions'), findsOneWidget);
    expect(find.text('Enable all'), findsOneWidget);
    expect(
      tester
          .widget<Switch>(
            find.byKey(
              const ValueKey('app-tools-enable-all-com.example.vitul'),
            ),
          )
          .onChanged,
      isNull,
    );
  });

  testWidgets('shows the app icon and refreshes it when the app changes', (
    tester,
  ) async {
    final manager = _Manager();
    manager.record = manager.record.copyWith(trusted: true);
    addTearDown(manager.updates.close);
    final imageBytes = File(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png',
    ).readAsBytesSync();
    var loads = 0;
    Future<Uint8List?> loadIcon(AppOpenToolRecord record) async {
      loads++;
      return imageBytes;
    }

    await tester.pumpWidget(
      GetMaterialApp(
        translations: AppTranslations(),
        locale: const Locale('en', 'US'),
        home: Scaffold(
          body: AppOpenToolPanel(
            color: Colors.blue,
            manager: manager,
            iconLoader: loadIcon,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final icon = find.byKey(
      const ValueKey('app-tools-icon-image-com.example.vitul'),
    );
    expect(icon, findsOneWidget);
    expect(tester.getSize(icon), const Size(40, 40));
    expect(
      tester.getRect(icon).right,
      lessThan(tester.getRect(find.text('Vitul')).left),
    );
    expect(loads, 1);

    await tester.tap(find.text('Vitul'));
    await tester.pumpAndSettle();
    manager.record = manager.record.copyWith(enabledMethods: {'publish'});
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(find.text('publish'), findsOneWidget);

    manager.record = manager.record.copyWith(version: '2.0.0');
    manager.updates.add(null);
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(icon, findsOneWidget);
    expect(find.text('publish'), findsOneWidget);
  });
}
