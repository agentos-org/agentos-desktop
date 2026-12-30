import 'package:agentos_desktop/apps/model_manager/models/model_info.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_group_widgets.dart';
import 'package:agentos_desktop/shared/i18n/app_translations.dart';
import 'package:agentos_desktop/apps/model_manager/widgets/model_task_chip.dart';
import 'package:agentos_runtime/agentos_runtime.dart' show Modality, ModelTask;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

ModelInfo _model(String id, {ModelTask task = ModelTask.chat}) => ModelInfo(
  id: id,
  name: id,
  alias: '',
  description: '',
  size: '',
  parameters: '',
  task: task,
  isRemote: true,
);

/// The text of a task sub-header: the pattern of the current language filled with the task name and the count.
String _label(ModelTask task, int count) => 'modelTaskSectionTitle'.trParams({
  'task': task.localizedDisplayName,
  'count': '$count',
});

Widget _row(ModelInfo model) => ModelGroupRow(
  avatar: const SizedBox(width: 28, height: 28),
  name: model.displayName,
  trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(600, 800),
  Locale locale = const Locale('zh', 'CN'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    GetMaterialApp(
      translations: AppTranslations(),
      locale: locale,
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

ModelGroupHeader _header(
  String title, {
  bool collapsed = false,
  int enabled = 2,
  int total = 2,
  VoidCallback? onToggleCollapsed,
  Future<void> Function(bool disabled)? onToggleAll,
  bool inkEffects = true,
}) => ModelGroupHeader(
  avatar: const SizedBox(width: 32, height: 32),
  title: title,
  collapsed: collapsed,
  enabledCount: enabled,
  totalCount: total,
  onToggleCollapsed: onToggleCollapsed ?? () {},
  onToggleAll: onToggleAll,
  inkEffects: inkEffects,
);

/// Whether a paint call is something visible of the Material feedback of a header: a hover / pressed tint
/// (a rect over the whole header) or a splash (a shader, or a circle far bigger than the status dot of the
/// count capsule). A tint that is fully transparent does not count.
bool _isVisibleInk(Symbol method, List<dynamic> arguments) {
  if (method != #drawRect && method != #drawCircle) return false;
  if (method == #drawCircle && (arguments[1] as double) < 10) return false;
  final paint = arguments.last as Paint;
  return paint.shader != null || paint.color.a > 0;
}

/// A point of the test view below the (only) header on screen, for a pointer that is not over it.
const _offHeader = Offset(300, 400);

/// The ink layer of the (only) header on screen: what the tint and the splash are painted on.
RenderObject _headerInkLayer(WidgetTester tester) => tester.renderObject(
  find
      .descendant(
        of: find.byType(ModelGroupHeader),
        matching: find.byType(Material),
      )
      .first,
);

/// A group of [rows] chat models whose header title is [title] and whose model names are `<title> 0`, `<title> 1`, ...
Widget _group(String title, int rows, {bool collapsed = false}) =>
    ModelGroupSliver(
      collapsed: collapsed,
      header: _header(title, collapsed: collapsed),
      body: ModelTaskSections(
        models: [for (var i = 0; i < rows; i++) _model('$title $i')],
        rowBuilder: _row,
      ),
    );

void main() {
  setUp(() {
    Get.testMode = true;
  });

  tearDown(() {
    Get.reset();
  });

  group('task sub-headers', () {
    testWidgets('a group of chat models only has none', (tester) async {
      await _pump(
        tester,
        ModelTaskSections(models: [_model('a'), _model('b')], rowBuilder: _row),
      );

      expect(find.text('a'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      expect(find.byType(ModelTaskSectionLabel), findsNothing);
    });

    testWidgets('a group of several tasks shows one per task with its count', (
      tester,
    ) async {
      await _pump(
        tester,
        ModelTaskSections(
          models: [
            _model('c1'),
            _model('e1', task: ModelTask.embedding),
            _model('c2'),
          ],
          rowBuilder: _row,
        ),
      );

      // The task name comes from the runtime's own translations, which the app registers at startup
      // but a widget test does not, so compare against the same lookup instead of a literal.
      final chat = _label(ModelTask.chat, 2);
      final embedding = _label(ModelTask.embedding, 1);
      expect(find.text(chat), findsOneWidget);
      expect(find.text(embedding), findsOneWidget);
      // The chat models come first.
      expect(
        tester.getTopLeft(find.text(chat)).dy,
        lessThan(tester.getTopLeft(find.text(embedding)).dy),
      );
    });

    testWidgets('a group of a single non-chat task still names it', (
      tester,
    ) async {
      await _pump(
        tester,
        ModelTaskSections(
          models: [_model('e1', task: ModelTask.embedding)],
          rowBuilder: _row,
        ),
      );

      expect(find.text(_label(ModelTask.embedding, 1)), findsOneWidget);
    });

    testWidgets(
      'the label follows the translated pattern of the current language',
      (tester) async {
        await _pump(
          tester,
          ModelTaskSections(
            models: [
              _model('c1'),
              _model('t1', task: ModelTask.tts),
            ],
            rowBuilder: _row,
          ),
          locale: const Locale('en', 'US'),
        );

        expect(find.text(_label(ModelTask.chat, 1)), findsOneWidget);
        expect(find.text(_label(ModelTask.tts, 1)), findsOneWidget);
        expect(find.byType(ModelTaskSectionLabel), findsNWidgets(2));
      },
    );
  });

  group('group header', () {
    testWidgets('shows the whole-group switch only while collapsed', (
      tester,
    ) async {
      await _pump(
        tester,
        SizedBox(
          height: kModelGroupHeaderExtent,
          child: _header('G', onToggleAll: (_) async {}),
        ),
      );
      expect(find.byType(Switch), findsNothing);

      await _pump(
        tester,
        SizedBox(
          height: kModelGroupHeaderExtent,
          child: _header('G', collapsed: true, onToggleAll: (_) async {}),
        ),
      );
      expect(find.byType(Switch), findsOneWidget);
      expect(find.text('2/2 已启用'), findsOneWidget);
    });

    testWidgets(
      'has no switch for a group without models or without a handler',
      (tester) async {
        await _pump(
          tester,
          SizedBox(
            height: kModelGroupHeaderExtent,
            child: _header(
              'G',
              collapsed: true,
              enabled: 0,
              total: 0,
              onToggleAll: (_) async {},
            ),
          ),
        );
        expect(find.byType(Switch), findsNothing);
        expect(find.text('0/0 已启用'), findsOneWidget);

        await _pump(
          tester,
          SizedBox(
            height: kModelGroupHeaderExtent,
            child: _header('G', collapsed: true),
          ),
        );
        expect(find.byType(Switch), findsNothing);
      },
    );

    testWidgets(
      'the switch is on while some model is enabled and asks to disable then',
      (tester) async {
        final calls = <bool>[];
        await _pump(
          tester,
          SizedBox(
            height: kModelGroupHeaderExtent,
            child: _header(
              'G',
              collapsed: true,
              enabled: 1,
              onToggleAll: (disabled) async => calls.add(disabled),
            ),
          ),
        );

        expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(calls, [true]);
      },
    );

    testWidgets(
      'the switch is off when every model is disabled and asks to enable then',
      (tester) async {
        final calls = <bool>[];
        await _pump(
          tester,
          SizedBox(
            height: kModelGroupHeaderExtent,
            child: _header(
              'G',
              collapsed: true,
              enabled: 0,
              onToggleAll: (disabled) async => calls.add(disabled),
            ),
          ),
        );

        expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(calls, [false]);
      },
    );

    testWidgets('tapping the header toggles the collapsed state', (
      tester,
    ) async {
      var toggled = 0;
      await _pump(
        tester,
        SizedBox(
          height: kModelGroupHeaderExtent,
          child: _header('Group', onToggleCollapsed: () => toggled++),
        ),
      );

      await tester.tap(find.text('Group'));
      expect(toggled, 1);
    });

    testWidgets(
      'by default the header is tinted on hover and splashes when pressed',
      (tester) async {
        await _pump(
          tester,
          SizedBox(height: kModelGroupHeaderExtent, child: _header('Group')),
        );
        final title = find.text('Group');
        expect(
          _headerInkLayer(tester),
          isNot(paints..something(_isVisibleInk)),
        );

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: _offHeader);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(title));
        await tester.pumpAndSettle();
        expect(_headerInkLayer(tester), paints..something(_isVisibleInk));

        // Move off the header so only the press is left to show something.
        await mouse.moveTo(_offHeader);
        await tester.pumpAndSettle();
        expect(
          _headerInkLayer(tester),
          isNot(paints..something(_isVisibleInk)),
        );

        final touch = await tester.startGesture(tester.getCenter(title));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_headerInkLayer(tester), paints..something(_isVisibleInk));
        await touch.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'without ink effects the header looks the same in every pointer state',
      (tester) async {
        var toggled = 0;
        await _pump(
          tester,
          SizedBox(
            height: kModelGroupHeaderExtent,
            child: _header(
              'Group',
              inkEffects: false,
              onToggleCollapsed: () => toggled++,
            ),
          ),
        );
        final title = find.text('Group');
        void expectNoInk(String state) => expect(
          _headerInkLayer(tester),
          isNot(paints..something(_isVisibleInk)),
          reason: state,
        );
        expectNoInk('at rest');

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: _offHeader);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(title));
        await tester.pumpAndSettle();
        expectNoInk('hovered');

        await mouse.down(tester.getCenter(title));
        await tester.pump(const Duration(milliseconds: 100));
        expectNoInk('pressed');

        await mouse.up();
        await tester.pump(const Duration(milliseconds: 100));
        expectNoInk('just released (where a splash would be spreading)');
        expect(toggled, 1);

        await tester.pumpAndSettle();
        expectNoInk('released, still hovered');

        // A touch press shows nothing either.
        await mouse.moveTo(_offHeader);
        final touch = await tester.startGesture(tester.getCenter(title));
        await tester.pump(const Duration(milliseconds: 100));
        expectNoInk('touched');
        await touch.up();
        await tester.pumpAndSettle();
        expect(toggled, 2);
      },
    );

    testWidgets('a cut-off subtitle gets a tooltip, a fitting one does not', (
      tester,
    ) async {
      Widget header(String subtitle) => SizedBox(
        height: kModelGroupHeaderExtent,
        child: ModelGroupHeader(
          avatar: const SizedBox(width: 32, height: 32),
          title: 'G',
          subtitle: subtitle,
          collapsed: false,
          enabledCount: 1,
          totalCount: 1,
          onToggleCollapsed: () {},
        ),
      );

      await _pump(tester, header('short'), size: const Size(360, 200));
      expect(find.byType(Tooltip), findsNothing);

      await _pump(tester, header('x' * 200), size: const Size(360, 200));
      expect(find.byType(Tooltip), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('model row', () {
    testWidgets('shows the alias on the row but not the description', (
      tester,
    ) async {
      await _pump(
        tester,
        ModelGroupRow(
          avatar: const SizedBox(width: 28, height: 28),
          name: 'GPT-5',
          alias: 'gpt-5',
          description: 'A general chat model',
          status: const Text('Plan'),
          trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
        ),
      );

      expect(find.text('GPT-5'), findsOneWidget);
      expect(find.text('gpt-5'), findsOneWidget);
      expect(find.text('A general chat model'), findsNothing);
      expect(find.text('Plan'), findsOneWidget);
    });

    testWidgets('a long alias keeps the whole width of the row', (
      tester,
    ) async {
      const alias = 'a-rather-long-model-alias';
      Widget row({String description = ''}) => ModelGroupRow(
        avatar: const SizedBox(width: 28, height: 28),
        name: 'GPT-5',
        alias: alias,
        description: description,
        trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
      );

      await _pump(tester, row());
      final alone = tester.getSize(find.text(alias)).width;

      // The description no longer shares the line with the alias, so it does not squeeze it.
      await _pump(tester, row(description: 'A general chat model'));
      expect(tester.getSize(find.text(alias)).width, alone);
    });

    testWidgets(
      'the attribute tags follow the name, and the status is a column of its own before the switch',
      (tester) async {
        await _pump(
          tester,
          ModelGroupRow(
            avatar: const SizedBox(width: 40, height: 40),
            name: 'GPT-5',
            attributes: const [
              ModalityChip(modality: Modality.text),
              ModalityChip(modality: Modality.image),
            ],
            status: const Text('Plan'),
            trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
          ),
        );

        final nameRight = tester.getTopRight(find.text('GPT-5')).dx;
        final chips = find.byType(ModalityChip);
        final statusLeft = tester.getTopLeft(find.text('Plan')).dx;
        final switchLeft = tester.getTopLeft(find.byType(Switch)).dx;

        // Both tags are shown (plain text included, as in the model library) and sit after the name on its line.
        expect(chips, findsNWidgets(2));
        expect(nameRight, lessThan(tester.getTopLeft(chips.first).dx));
        expect(
          tester.getCenter(chips.first).dy,
          closeTo(tester.getCenter(find.text('GPT-5')).dy, 4),
        );
        expect(tester.getTopRight(chips.last).dx, lessThan(statusLeft));
        expect(tester.getTopRight(find.text('Plan')).dx, lessThan(switchLeft));
      },
    );

    testWidgets('the compact switch is smaller than the header one', (
      tester,
    ) async {
      await _pump(
        tester,
        Column(
          children: [
            ModelGroupSwitch(value: true, onChanged: (_) {}),
            ModelGroupSwitch(compact: true, value: true, onChanged: (_) {}),
          ],
        ),
      );

      final normal = tester.getSize(find.byType(ModelGroupSwitch).first);
      final compact = tester.getSize(find.byType(ModelGroupSwitch).last);
      expect(compact.width, lessThan(normal.width));
      expect(compact.height, lessThan(normal.height));
    });

    testWidgets('a row gets a soft background while the mouse is over it', (
      tester,
    ) async {
      await _pump(tester, _row(_model('m')));

      final box = find
          .descendant(
            of: find.byType(ModelGroupRow),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      Color? background() =>
          ((tester.widget<AnimatedContainer>(box)).decoration as BoxDecoration)
              .color;

      expect(background(), Colors.transparent);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.byType(ModelGroupRow)));
      await tester.pumpAndSettle();
      expect(background(), isNot(Colors.transparent));

      await gesture.moveTo(const Offset(590, 790));
      await tester.pumpAndSettle();
      expect(background(), Colors.transparent);
    });

    testWidgets('a row is roomier than 64px', (tester) async {
      await _pump(
        tester,
        ModelGroupRow(
          avatar: const SizedBox(
            width: kModelGroupAvatarSize,
            height: kModelGroupAvatarSize,
          ),
          name: 'GPT-5',
          alias: 'gpt-5',
          trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
        ),
      );

      expect(
        tester.getSize(find.byType(ModelGroupRow)).height,
        greaterThanOrEqualTo(64),
      );
    });

    testWidgets('fits a narrow width without overflow', (tester) async {
      await _pump(
        tester,
        ModelGroupRow(
          avatar: const SizedBox(width: 28, height: 28),
          name: 'A very long model name that does not fit on one line at all',
          alias: 'a-very-long-model-alias-that-does-not-fit-either',
          description: 'A very long description that does not fit on one line at all either',
          attributes: const [
            ModalityChip(modality: Modality.text),
            ModalityChip(modality: Modality.image),
            ModalityChip(modality: Modality.audio),
          ],
          status: const Text('Pay as you go'),
          trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
        ),
        // The test font is about twice as wide as the real one (the status alone is 182px of it, a
        // ModalityChip up to 175px), so this is as narrow as it gets for it.
        size: const Size(560, 400),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('description tooltip', () {
    const description = 'A general chat model';

    Widget row({String description = description, String alias = 'gpt-5'}) =>
        ModelGroupRow(
          avatar: const SizedBox(width: 28, height: 28),
          name: 'GPT-5',
          alias: alias,
          description: description,
          trailing: ModelGroupSwitch(value: true, onChanged: (_) {}),
        );

    /// A mouse pointer that is moved onto the center of [target] (it starts away from every row).
    Future<TestGesture> hover(WidgetTester tester, Finder target) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(590, 790));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(target));
      return mouse;
    }

    testWidgets('shows once the mouse has rested on the name for a while', (
      tester,
    ) async {
      await _pump(tester, row());
      expect(find.text(description), findsNothing);

      final mouse = await hover(tester, find.text('GPT-5'));

      // Not right away, and not just before the delay is over ...
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(description), findsNothing);
      await tester.pump(
        kModelDescriptionTooltipDelay - const Duration(milliseconds: 200),
      );
      expect(find.text(description), findsNothing);

      // ... but once it is.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);

      // Moving away takes it down again.
      await mouse.moveTo(const Offset(590, 790));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text(description), findsNothing);
    });

    testWidgets('a pointer that only passes over the name shows nothing', (
      tester,
    ) async {
      await _pump(tester, row());

      final mouse = await hover(tester, find.text('GPT-5'));
      await tester.pump(const Duration(milliseconds: 150));
      await mouse.moveTo(const Offset(590, 790));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(description), findsNothing);
    });

    testWidgets('resting on the alias does not show it', (tester) async {
      await _pump(tester, row());

      await hover(tester, find.text('gpt-5'));
      await tester.pump(kModelDescriptionTooltipDelay * 3);
      await tester.pumpAndSettle();

      expect(find.text(description), findsNothing);
    });

    testWidgets('a row without a description, or with a blank one, has none', (
      tester,
    ) async {
      await _pump(tester, row(description: ''));
      expect(find.byType(Tooltip), findsNothing);

      await _pump(tester, row(description: '  \n '));
      expect(find.byType(Tooltip), findsNothing);

      await hover(tester, find.text('GPT-5'));
      await tester.pump(kModelDescriptionTooltipDelay * 3);
      await tester.pumpAndSettle();
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('a long description wraps instead of stretching across the window', (
      tester,
    ) async {
      final long = List.filled(60, 'lorem').join(' ');
      await _pump(tester, row(description: long), size: const Size(1200, 800));

      await hover(tester, find.text('GPT-5'));
      await tester.pump(kModelDescriptionTooltipDelay);
      await tester.pumpAndSettle();

      final text = find.text(long);
      expect(text, findsOneWidget);
      expect(tester.getSize(text).width, lessThanOrEqualTo(360));
      expect(tester.getSize(text).height, greaterThan(40));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the description is kept for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, row());

      expect(tester.getSemantics(find.text('GPT-5')).tooltip, description);
      handle.dispose();
    });
  });

  group('group sliver', () {
    testWidgets('a collapsed group only keeps its header', (tester) async {
      await _pump(
        tester,
        ModelGroupScrollView(
          groupSlivers: [_group('Group', 3, collapsed: true)],
        ),
      );

      expect(find.text('Group'), findsOneWidget);
      expect(find.text('Group 0'), findsNothing);
    });

    testWidgets('an expanded group shows its models under the header', (
      tester,
    ) async {
      await _pump(
        tester,
        ModelGroupScrollView(groupSlivers: [_group('Group', 3)]),
      );

      expect(find.text('Group 0'), findsOneWidget);
      expect(find.text('Group 2'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Group')).dy,
        lessThan(tester.getTopLeft(find.text('Group 0')).dy),
      );
    });

    testWidgets(
      'the header stays at the top while its models scroll by, then the next header takes over',
      (tester) async {
        await _pump(
          tester,
          ModelGroupScrollView(
            groupSlivers: [_group('One', 10), _group('Two', 10)],
          ),
          size: const Size(400, 300),
        );

        double titleTop(String title) => tester.getTopLeft(find.text(title)).dy;
        bool onScreenHeader(String title) {
          final finder = find.text(title);
          if (finder.evaluate().isEmpty) return false;
          final dy = tester.getTopLeft(finder).dy;
          return dy >= 0 && dy < kModelGroupHeaderExtent;
        }

        // At rest the first header sits at the top of the list.
        expect(onScreenHeader('One'), isTrue);

        // Scrolled into the models of the first group: its header is still in view, its first model is not.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(onScreenHeader('One'), isTrue);
        expect(
          find.text('One 0').evaluate().isEmpty ||
              titleTop('One 0') < kModelGroupHeaderExtent,
          isTrue,
        );

        // Scrolled past the end of the first group: the second header has taken over.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(onScreenHeader('Two'), isTrue);
        expect(onScreenHeader('One'), isFalse);

        // Scrolling back brings the first header back.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
        await tester.pumpAndSettle();
        expect(onScreenHeader('One'), isTrue);
      },
    );

    testWidgets(
      'a stuck header keeps its rounded corners, with a page-colored backdrop and a shadow',
      (tester) async {
        await _pump(
          tester,
          ModelGroupScrollView(groupSlivers: [_group('One', 10)]),
          size: const Size(400, 300),
        );

        BoxDecoration surface() {
          final box = tester.widget<DecoratedBox>(
            find.ancestor(
              of: find.text('One'),
              // The header surface is the only rounded box around the header title.
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.decoration is BoxDecoration &&
                    (w.decoration as BoxDecoration).borderRadius != null,
              ),
            ),
          );
          return box.decoration as BoxDecoration;
        }

        void expectRounded(BoxDecoration decoration) {
          final radius = decoration.borderRadius! as BorderRadius;
          expect(radius.topLeft.x, greaterThan(0));
          expect(radius.topRight.x, greaterThan(0));
        }

        // The page-colored box behind the header is what its corners show over the rows under them.
        final backdrop = find.ancestor(
          of: find.text('One'),
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == modelManagerBackgroundColor(false),
          ),
        );

        // At rest: rounded, no shadow.
        expectRounded(surface());
        expect(surface().boxShadow, isNull);
        expect(backdrop, findsOneWidget);

        // Stuck to the top: still rounded, now lifted by a shadow, and still backed by the page color.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
        await tester.pumpAndSettle();
        expectRounded(surface());
        expect(surface().boxShadow, isNotEmpty);
        expect(backdrop, findsOneWidget);
      },
    );

    test('the page background has one color per theme', () {
      expect(
        modelManagerBackgroundColor(true),
        isNot(modelManagerBackgroundColor(false)),
      );
    });
  });

  group('expand / collapse animation', () {
    /// Pumps one group (header + 3 models) whose collapsed state is driven by the returned notifier.
    Future<ValueNotifier<bool>> pumpGroup(
      WidgetTester tester, {
      bool collapsed = false,
      bool disableAnimations = false,
    }) async {
      final notifier = ValueNotifier<bool>(collapsed);
      addTearDown(notifier.dispose);

      Widget child = ValueListenableBuilder<bool>(
        valueListenable: notifier,
        builder: (context, collapsed, _) => ModelGroupScrollView(
          groupSlivers: [_group('Group', 3, collapsed: collapsed)],
        ),
      );
      if (disableAnimations) {
        final inner = child;
        child = Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: inner,
          ),
        );
      }
      await _pump(tester, child);
      return notifier;
    }

    /// Starts the animation that the change of [notifier] began and lets [elapsed] of it go by.
    Future<void> advance(WidgetTester tester, Duration elapsed) async {
      await tester.pump();
      await tester.pump(elapsed);
    }

    double bodyHeight(WidgetTester tester) =>
        tester.getSize(find.byType(ModelGroupBodyShell)).height;

    /// The bottom corner radius of the header surface (the only rounded box around the header title).
    double headerBottomRadius(WidgetTester tester) {
      final box = tester.widget<DecoratedBox>(
        find.ancestor(
          of: find.text('Group'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).borderRadius != null,
          ),
        ),
      );
      final radius =
          (box.decoration as BoxDecoration).borderRadius! as BorderRadius;
      return radius.bottomLeft.x;
    }

    testWidgets(
      'collapsing shrinks the models step by step and unmounts them at the end',
      (tester) async {
        final collapsed = await pumpGroup(tester);
        final full = bodyHeight(tester);
        expect(full, greaterThan(100));

        collapsed.value = true;
        await advance(tester, const Duration(milliseconds: 140));

        // Half way: the models are still there, in a container that is only partly open.
        expect(find.text('Group 0'), findsOneWidget);
        final mid = bodyHeight(tester);
        expect(mid, lessThan(full));
        expect(mid, greaterThan(2));

        await tester.pumpAndSettle();
        expect(find.byType(ModelGroupBodyShell), findsNothing);
        expect(find.text('Group 0'), findsNothing);
        expect(find.text('Group'), findsOneWidget);
      },
    );

    testWidgets('expanding grows the models out of the header', (tester) async {
      final collapsed = await pumpGroup(tester, collapsed: true);
      expect(find.byType(ModelGroupBodyShell), findsNothing);

      collapsed.value = false;
      await advance(tester, const Duration(milliseconds: 140));

      expect(find.text('Group 0'), findsOneWidget);
      final mid = bodyHeight(tester);

      await tester.pumpAndSettle();
      final full = bodyHeight(tester);
      expect(full, greaterThan(100));
      expect(mid, lessThan(full));
      expect(mid, greaterThan(2));
    });

    testWidgets('a collapse that is reversed half way ends up expanded', (
      tester,
    ) async {
      final collapsed = await pumpGroup(tester);
      final full = bodyHeight(tester);

      collapsed.value = true;
      await advance(tester, const Duration(milliseconds: 100));
      collapsed.value = false;
      await tester.pumpAndSettle();

      expect(find.text('Group 0'), findsOneWidget);
      expect(bodyHeight(tester), full);
    });

    testWidgets(
      'the header corners are square while the models are open and round once they are closed',
      (tester) async {
        final collapsed = await pumpGroup(tester);
        expect(headerBottomRadius(tester), 0);

        collapsed.value = true;
        await advance(tester, const Duration(milliseconds: 140));
        // Half open: the models are still hanging off the header, so its bottom edge stays straight.
        expect(headerBottomRadius(tester), 0);

        // Nearly closed: the corners are on their way back.
        await tester.pump(const Duration(milliseconds: 130));
        expect(headerBottomRadius(tester), greaterThan(0));

        await tester.pumpAndSettle();
        expect(headerBottomRadius(tester), closeTo(16, 0.001));

        // And square again as soon as the models start to open.
        collapsed.value = false;
        await advance(tester, const Duration(milliseconds: 140));
        expect(headerBottomRadius(tester), 0);
      },
    );

    testWidgets(
      'the whole-group switch unfolds while collapsing and folds away while expanding',
      (tester) async {
        final collapsed = ValueNotifier<bool>(false);
        addTearDown(collapsed.dispose);
        await _pump(
          tester,
          ValueListenableBuilder<bool>(
            valueListenable: collapsed,
            builder: (context, value, _) => SizedBox(
              height: kModelGroupHeaderExtent,
              child: _header('G', collapsed: value, onToggleAll: (_) async {}),
            ),
          ),
        );

        // The width the switch (and its gap) takes in the header.
        double slot() => tester.getSize(find.byType(AnimatedSwitcher)).width;
        expect(slot(), 0);

        collapsed.value = true;
        await advance(tester, const Duration(milliseconds: 140));
        expect(find.byType(Switch), findsOneWidget);
        final unfolding = slot();

        // The switch sits on the middle line of the header, like the count next to it, also while unfolding.
        double offCenter(Finder of) =>
            (tester.getCenter(of).dy -
                    tester.getCenter(find.text('2/2 已启用')).dy)
                .abs();
        expect(offCenter(find.byType(Switch)), lessThan(0.5));

        await tester.pumpAndSettle();
        final full = slot();
        expect(full, closeTo(12 + 44, 0.01));
        expect(unfolding, greaterThan(0));
        expect(unfolding, lessThan(full));
        expect(offCenter(find.byType(Switch)), lessThan(0.5));

        collapsed.value = false;
        await advance(tester, const Duration(milliseconds: 140));
        // Still on its way out, not cut off.
        expect(find.byType(Switch), findsOneWidget);
        expect(slot(), greaterThan(0));
        expect(slot(), lessThan(full));

        await tester.pumpAndSettle();
        expect(find.byType(Switch), findsNothing);
        expect(slot(), 0);
      },
    );

    testWidgets('does not animate when the platform asks to reduce motion', (
      tester,
    ) async {
      final collapsed = await pumpGroup(tester, disableAnimations: true);
      final full = bodyHeight(tester);

      collapsed.value = true;
      await tester.pump();
      expect(find.byType(ModelGroupBodyShell), findsNothing);
      expect(find.text('Group 0'), findsNothing);
      expect(headerBottomRadius(tester), closeTo(16, 0.001));

      collapsed.value = false;
      await tester.pump();
      expect(find.text('Group 0'), findsOneWidget);
      expect(bodyHeight(tester), full);
      expect(headerBottomRadius(tester), 0);
    });
  });

  group('translations', () {
    test(
      'modelTaskSectionTitle exists in zh and en with both placeholders',
      () {
        final keys = AppTranslations().keys;
        for (final locale in ['zh_CN', 'en_US']) {
          final value = keys[locale]!['modelTaskSectionTitle'];
          expect(value, isNotNull, reason: locale);
          expect(value, contains('@task'), reason: locale);
          expect(value, contains('@count'), reason: locale);
        }
      },
    );
  });
}
