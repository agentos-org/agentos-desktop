import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/opentool/app_open_tool_icon.dart';
import '../../../services/opentool/app_open_tool_manager.dart';
import '../../../services/opentool/app_open_tool_models.dart';

typedef AppOpenToolIconLoader = Future<Uint8List?> Function(
  AppOpenToolRecord record,
);

String _partiallyEnabledLabel(BuildContext context) {
  const key = 'appToolsPartiallyEnabled';
  final locale = Get.locale ?? Localizations.maybeLocaleOf(context);
  final isChinese = locale?.languageCode == 'zh';
  final translation = Get.translations[isChinese ? 'zh_CN' : 'en_US']?[key];
  if (translation != null && translation.isNotEmpty && translation != key) {
    return translation;
  }
  // GetX's registered map can predate newly added keys after a hot reload.
  return isChinese ? '部分打开' : 'Partially enabled';
}

class AppOpenToolPanel extends StatelessWidget {
  const AppOpenToolPanel({
    super.key,
    this.color = const Color(0xFF5856D6),
    this.manager,
    this.iconLoader = loadAppOpenToolIcon,
  });

  final Color color;
  final AppOpenToolManager? manager;
  final AppOpenToolIconLoader iconLoader;

  @override
  Widget build(BuildContext context) {
    final service = manager ?? AppOpenToolManager.instance;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? Colors.white : const Color(0xFF1D1D1F);
    final secondary = dark ? Colors.white70 : Colors.grey.shade700;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.extension, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                'appToolsTitle'.tr,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('appToolsDescription'.tr, style: TextStyle(color: secondary)),
        const SizedBox(height: 20),
        Expanded(
          child: StreamBuilder<void>(
            stream: service.changes,
            builder: (context, _) {
              final apps = service.apps
                  .where((app) => app.online)
                  .toList(growable: false);
              return ListView(
                children: [
                  if (apps.isEmpty)
                    Text('appToolsEmpty'.tr, style: TextStyle(color: secondary))
                  else
                    for (final app in apps) ...[
                      _AppCard(
                        key: ValueKey(app.record.bundleId),
                        app: app,
                        manager: service,
                        iconLoader: iconLoader,
                      ),
                      const SizedBox(height: 12),
                    ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _AppCard extends StatefulWidget {
  const _AppCard({
    super.key,
    required this.app,
    required this.manager,
    required this.iconLoader,
  });
  final AppOpenToolView app;
  final AppOpenToolManager manager;
  final AppOpenToolIconLoader iconLoader;

  @override
  State<_AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<_AppCard> {
  bool _expanded = false;
  late Future<Uint8List?> _icon;

  AppOpenToolView get app => widget.app;
  AppOpenToolManager get manager => widget.manager;

  @override
  void initState() {
    super.initState();
    _icon = widget.iconLoader(app.record);
  }

  @override
  void didUpdateWidget(covariant _AppCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.app.record;
    final current = app.record;
    if (previous.bundleId != current.bundleId ||
        previous.version != current.version ||
        oldWidget.iconLoader != widget.iconLoader) {
      _icon = widget.iconLoader(current);
    }
  }

  void _toggleExpanded() => setState(() => _expanded = !_expanded);

  Widget _buildAppIcon() {
    Widget placeholder() => Container(
      key: ValueKey('app-tools-icon-placeholder-${app.record.bundleId}'),
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: const Color(0xFF5856D6).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Icon(Icons.apps, size: 22, color: Color(0xFF5856D6)),
    );

    return ExcludeSemantics(
      child: FutureBuilder<Uint8List?>(
        future: _icon,
        builder: (context, snapshot) {
          final bytes = snapshot.connectionState == ConnectionState.done
              ? snapshot.data
              : null;
          if (bytes == null || bytes.isEmpty) return placeholder();
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              bytes,
              key: ValueKey('app-tools-icon-image-${app.record.bundleId}'),
              width: 40,
              height: 40,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => placeholder(),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final record = app.record;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final subtitle = dark ? Colors.white70 : Colors.grey.shade700;
    final status = !app.online
        ? 'appToolsOffline'.tr
        : record.trusted
        ? 'appToolsOnline'.tr
        : 'appToolsAwaitingApproval'.tr;
    final allEnabled =
        record.functions.isNotEmpty &&
        record.functions.every(
          (function) => record.enabledMethods.contains(function.name),
        );
    final anyEnabled = record.functions.any(
      (function) => record.enabledMethods.contains(function.name),
    );
    final partiallyEnabled = anyEnabled && !allEnabled;
    final partialLabel = _partiallyEnabledLabel(context);
    final canChangeAll =
        record.trusted &&
        record.functions.isNotEmpty &&
        (app.online || anyEnabled);

    void toggleAll() {
      if (!canChangeAll) return;
      unawaited(
        _run(
          context,
          () => manager.setAllMethodsEnabled(
            record.bundleId,
            app.online && !allEnabled,
          ),
        ),
      );
    }

    Widget buildActions({required bool compact}) {
      final label = partiallyEnabled ? partialLabel : 'appToolsEnableAll'.tr;
      final labelWidget = Tooltip(
        message: label,
        child: ExcludeSemantics(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: subtitle, fontSize: 12),
          ),
        ),
      );
      final toggle = GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: toggleAll,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (compact) Flexible(child: labelWidget) else labelWidget,
            Semantics(
              label: 'appToolsEnableAll'.tr,
              value: partiallyEnabled ? partialLabel : null,
              child: Switch(
                key: ValueKey('app-tools-enable-all-${record.bundleId}'),
                value: anyEnabled,
                thumbIcon: partiallyEnabled
                    ? const WidgetStatePropertyAll(
                        Icon(Icons.remove, size: 16, color: Color(0xFF34568D)),
                      )
                    : null,
                onChanged: canChangeAll ? (_) => toggleAll() : null,
              ),
            ),
          ],
        ),
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (app.online)
            IconButton(
              tooltip: 'appToolsRefresh'.tr,
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  _run(context, () => manager.refresh(record.bundleId)),
              icon: const Icon(Icons.refresh, size: 19),
            ),
          if (compact) Flexible(child: toggle) else toggle,
        ],
      );
    }

    Widget buildSummary({required bool compact}) => Row(
      children: [
        _buildAppIcon(),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                record.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${record.bundleId} · ${record.version}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: subtitle, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(status, style: TextStyle(color: subtitle, fontSize: 12)),
        if (!compact) ...[
          const SizedBox(width: 12),
          buildActions(compact: false),
        ],
        PopupMenuButton<String>(
          tooltip: 'appToolsMore'.tr,
          onSelected: (value) {
            if (value == 'forget') _forget(context);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'forget', child: Text('appToolsForget'.tr)),
          ],
        ),
        Icon(
          _expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
          size: 18,
          color: dark ? Colors.white38 : Colors.grey,
        ),
      ],
    );

    return Material(
      color: dark ? const Color(0xFF2C2C2E) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: dark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.grey.shade200,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            expanded: _expanded,
            child: InkWell(
              key: ValueKey('app-tools-header-${record.bundleId}'),
              onTap: _toggleExpanded,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(1);
                  final compact =
                      constraints.maxWidth <
                      600 * (textScale > 1 ? textScale : 1);
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: compact
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              buildSummary(compact: true),
                              buildActions(compact: true),
                            ],
                          )
                        : buildSummary(compact: false),
                  );
                },
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(
              key: ValueKey('app-tools-divider-${record.bundleId}'),
              height: 1,
              thickness: 1,
              color: dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.grey.shade200,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!record.trusted && app.online) ...[
                    Text(
                      'appToolsIdentityHint'.tr,
                      style: TextStyle(color: subtitle, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => _approve(context),
                      child: Text('appToolsApprove'.tr),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (record.functions.isEmpty)
                    Text(
                      'noFunctionsAvailable'.tr,
                      style: TextStyle(color: subtitle, fontSize: 12),
                    ),
                  for (final (index, function) in record.functions.indexed) ...[
                    if (index > 0) const SizedBox(height: 8),
                    Material(
                      key: ValueKey(
                        'app-tools-function-${record.bundleId}-${function.name}',
                      ),
                      color: dark
                          ? const Color(0xFF323234)
                          : const Color(0xFFF8F8FA),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: BorderSide(
                          color: dark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.grey.shade200,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 2,
                        ),
                        title: Text(
                          function.name,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: function.description.isEmpty
                            ? null
                            : Text(
                                function.description,
                                style: TextStyle(
                                  color: subtitle,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                        value: record.enabledMethods.contains(function.name),
                        onChanged:
                            record.trusted &&
                                (app.online ||
                                    record.enabledMethods.contains(
                                      function.name,
                                    ))
                            ? (value) =>
                                  _setEnabled(context, function.name, value)
                            : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _approve(BuildContext context) async {
    final record = app.record;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('appToolsApproveTitle'.tr),
        content: SelectableText(
          '${'appToolsApproveMessage'.tr}\n\n${record.name}\n${record.bundleId}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('cancel'.tr),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('appToolsApprove'.tr),
          ),
        ],
      ),
    );
    if (approved == true && context.mounted) {
      await _run(context, () => manager.approveIdentity(record.bundleId));
    }
  }

  Future<void> _setEnabled(BuildContext context, String method, bool enabled) =>
      _run(
        context,
        () => manager.setMethodEnabled(app.record.bundleId, method, enabled),
      );

  Future<void> _forget(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('appToolsForget'.tr),
        content: Text(
          'appToolsForgetMessage'.trParams({'app': app.record.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('cancel'.tr),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('appToolsForget'.tr),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _run(context, () => manager.forget(app.record.bundleId));
    }
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('appToolsOperationFailed'.tr)));
      }
    }
  }
}
