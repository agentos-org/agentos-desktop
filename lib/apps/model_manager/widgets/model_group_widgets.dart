import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/model_info.dart';
import '../models/model_task_groups.dart';
import 'model_spec_line.dart' show kModelSpecSpacing;
import 'model_task_chip.dart';

// Shared building blocks of the grouped model lists (platform models and app models).
//
// A group is one rounded container: a pinned header on top and the model rows below it. The models are
// plain rows inside the container instead of cards of their own, so a group and its models can never be
// mistaken for each other. These widgets are presentational only; the pages feed them with the state of
// the controller.

/// Height of the group header. It is fixed because a pinned sliver header needs a constant extent, so
/// the texts inside are kept to a single line.
const double kModelGroupHeaderExtent = 72;

const double _radius = 16;

/// Left / right inset of everything inside a group: the header avatar and the row avatars share it, so
/// the models hang right below the avatar of their group.
const double _inset = 18;
const double _avatarGap = 14;

/// Size of the avatars of a group header and of a model row (the pages build them with this size).
const double kModelGroupAvatarSize = 40;
const double kModelGroupAvatarRadius = 12;

/// Left inset of the divider between two rows: the left edge of the model name.
const double _dividerInset = _inset + kModelGroupAvatarSize + _avatarGap;

const Color _enabledGreen = Color(0xFF34C759);

/// Duration and curve of the expand / collapse animation of a group. Every part of it (the models
/// growing or shrinking, the header corners, the whole-group switch, the arrow) shares them, so they
/// move as one.
const Duration _toggleDuration = Duration(milliseconds: 280);
const Curve _toggleCurve = Curves.easeInOutCubic;

/// How far the models of a group have to be open (0..1) for the bottom corners of its header to be
/// square. The header is rounded on all sides while collapsed and only on top while expanded (where its
/// bottom edge meets the models), so the corners settle within the first few frames of the animation
/// instead of leaving a notch between the header and the models that are growing under it.
const double _cornerSettle = 0.06;

/// [_toggleDuration], or none at all when the platform asks to reduce motion.
Duration _toggleDurationOf(BuildContext context) =>
    (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
    ? Duration.zero
    : _toggleDuration;

/// Background color of the model manager pages.
///
/// The one place that knows it: the page paints it, and a stuck group header paints it behind its rounded
/// corners so the rows scrolling underneath do not show through them.
Color modelManagerBackgroundColor(bool isDark) =>
    isDark ? const Color(0xFF22262A) : const Color(0xFFF5F5F7);

/// Colors of the group container, one set per theme.
///
/// A group is three tones stacked on the page: the page itself, the body (the rows, the quiet "sub" level)
/// and the header (the "parent" level, which stands out from both). The tones are all opaque, so nothing
/// can show through a header that is pinned above the rows.
///
/// Light: one cool grey family that deepens step by step, page > body > header. The group is a grey
/// container on the page with its header as the title bar, and the rows are the content of that container,
/// so they read as part of the group instead of as white cards on it (a white or off-white body glares
/// next to the grey header). Dark: the lighter the tone, the closer to the viewer: page < body < header.
class _GroupColors {
  final Color page;

  /// Background of the models of a group.
  final Color body;

  /// Background of the group header.
  final Color header;
  final Color border;
  final Color hover;

  /// Background of the small capsules on the header (the enabled count).
  final Color headerPill;
  final Color title;
  final Color subtitle;
  final Color shadow;

  const _GroupColors._({
    required this.page,
    required this.body,
    required this.header,
    required this.border,
    required this.hover,
    required this.headerPill,
    required this.title,
    required this.subtitle,
    required this.shadow,
  });

  static final _light = _GroupColors._(
    page: modelManagerBackgroundColor(false),
    body: const Color(0xFFF0F1F5),
    header: const Color(0xFFE4E7EE),
    border: const Color(0x1A000000),
    hover: const Color(0x0A000000),
    headerPill: const Color(0xB3FFFFFF),
    title: const Color(0xFF1D1D1F),
    subtitle: const Color(0xFF6E6E73),
    shadow: const Color(0x24000000),
  );

  static final _dark = _GroupColors._(
    page: modelManagerBackgroundColor(true),
    body: const Color(0xFF2C2C2E),
    header: const Color(0xFF343438),
    border: const Color(0x14FFFFFF),
    hover: const Color(0x0FFFFFFF),
    headerPill: const Color(0x1AFFFFFF),
    title: Colors.white,
    subtitle: const Color(0xFFAEAEB2),
    shadow: const Color(0x66000000),
  );

  static _GroupColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

/// The scroll view of a grouped model list: every entry of [groupSlivers] is one group (or one flat block).
///
/// The groups are plain slivers of the same scroll view, which is what lets each group header stay pinned
/// while its own models scroll by.
class ModelGroupScrollView extends StatelessWidget {
  final List<Widget> groupSlivers;

  const ModelGroupScrollView({super.key, required this.groupSlivers});

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        for (final sliver in groupSlivers)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
            sliver: sliver,
          ),
      ],
    );
  }
}

/// One group: a pinned header and, unless [collapsed], the [body] in the container below it.
///
/// The header stays at the top of the list while the models of its group scroll by, and is pushed away
/// by the header of the next group. Both [header] and [body] are built by the caller; this widget only
/// owns the geometry (pinning, rounded corners, colors) and the animation of [collapsed] changing: the
/// container grows or shrinks under the header while its models fade in or out.
class ModelGroupSliver extends StatefulWidget {
  final bool collapsed;
  final Widget header;
  final Widget body;

  const ModelGroupSliver({
    super.key,
    required this.collapsed,
    required this.header,
    required this.body,
  });

  @override
  State<ModelGroupSliver> createState() => _ModelGroupSliverState();
}

class _ModelGroupSliverState extends State<ModelGroupSliver>
    with SingleTickerProviderStateMixin {
  /// 0 while collapsed, 1 while expanded. A group that is built collapsed or expanded starts right at
  /// its end value, so only a change of [ModelGroupSliver.collapsed] ever animates.
  late final AnimationController _controller;

  /// [_controller] eased by [_toggleCurve]: how far the models are open.
  late final Animation<double> _expansion;

  /// Set while the controller is moved without animation, to keep its status listener quiet.
  bool _jumping = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _toggleDuration,
      value: widget.collapsed ? 0 : 1,
    )..addStatusListener(_onStatusChanged);
    _expansion = _controller.drive(CurveTween(curve: _toggleCurve));
  }

  /// The models are only unmounted once they are fully closed: rebuild to do so when the collapse ends.
  void _onStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_jumping && mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(ModelGroupSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed == widget.collapsed) return;

    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      // build() runs right after this and sees the end state, so nothing else has to be notified.
      _jumping = true;
      _controller.value = widget.collapsed ? 0 : 1;
      _jumping = false;
    } else if (widget.collapsed) {
      _controller.reverse();
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // While collapsing, the models stay mounted until the animation has closed them.
    final showBody = !widget.collapsed || !_controller.isDismissed;

    return SliverMainAxisGroup(
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _ModelGroupHeaderDelegate(
            expansion: _expansion,
            child: widget.header,
          ),
        ),
        if (showBody)
          SliverToBoxAdapter(
            // The header and the body are separate boxes with a border each. Pulling the body up by the
            // border width lets the two borders share one line instead of adding up to a double one.
            child: Transform.translate(
              offset: const Offset(0, -1),
              child: ModelGroupBodyShell(
                expansion: _expansion,
                child: widget.body,
              ),
            ),
          ),
      ],
    );
  }
}

class _ModelGroupHeaderDelegate extends SliverPersistentHeaderDelegate {
  /// How far the models of the group are open (see [_ModelGroupSliverState._expansion]).
  final Animation<double> expansion;
  final Widget child;

  _ModelGroupHeaderDelegate({required this.expansion, required this.child});

  @override
  double get minExtent => kModelGroupHeaderExtent;

  @override
  double get maxExtent => kModelGroupHeaderExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    // A pinned header inside a SliverMainAxisGroup always gets overlapsContent == false, so the scrolled
    // distance is what tells that the header has left its natural position and is now stuck.
    final stuck = overlapsContent || shrinkOffset > 0;
    return _ModelGroupHeaderSurface(
      expansion: expansion,
      stuck: stuck,
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _ModelGroupHeaderDelegate oldDelegate) =>
      oldDelegate.expansion != expansion || oldDelegate.child != child;
}

/// Background of the header: the header tone with a border, rounded on all sides when collapsed and only
/// on top when expanded. It keeps its rounded corners while stuck to the top of the list, where it also
/// gets a soft shadow so it reads as lifted above the rows scrolling underneath.
///
/// Both the bottom corners and the shadow follow [expansion], so they change together with the models
/// under the header instead of jumping when the group is toggled.
class _ModelGroupHeaderSurface extends StatelessWidget {
  final Animation<double> expansion;
  final bool stuck;
  final Widget child;

  const _ModelGroupHeaderSurface({
    required this.expansion,
    required this.stuck,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);

    // The page-colored box behind the rounded header is what the corners show while rows scroll under it.
    return ColoredBox(
      color: colors.page,
      child: AnimatedBuilder(
        animation: expansion,
        child: child,
        builder: (context, child) {
          final open = expansion.value.clamp(0.0, 1.0);
          final bottomRadius =
              _radius * (1 - (open / _cornerSettle).clamp(0.0, 1.0));
          final radius = BorderRadius.vertical(
            top: const Radius.circular(_radius),
            bottom: Radius.circular(bottomRadius),
          );

          return DecoratedBox(
            decoration: BoxDecoration(
              color: colors.header,
              borderRadius: radius,
              border: Border.all(color: colors.border),
              // Only a header that has models under it is lifted above them.
              boxShadow: stuck && open > 0
                  ? [
                      BoxShadow(
                        color: colors.shadow.withValues(
                          alpha: colors.shadow.a * open,
                        ),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(borderRadius: radius, child: child),
          );
        },
      ),
    );
  }
}

/// The container of the models of a group: body colored with a border, rounded at the bottom (at the
/// top too when [roundTop] is set, for a block without a header).
///
/// With an [expansion] (0 closed, 1 open) only the content is revealed by it: the container itself, with
/// its border and rounded bottom corners, grows and shrinks around a content that is clipped and faded.
/// Without one the container is always open.
class ModelGroupBodyShell extends StatelessWidget {
  final Widget child;
  final bool roundTop;
  final Animation<double>? expansion;

  const ModelGroupBodyShell({
    super.key,
    required this.child,
    this.roundTop = false,
    this.expansion,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);

    Widget content = Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: child,
    );
    final expansion = this.expansion;
    if (expansion != null) {
      content = SizeTransition(
        sizeFactor: expansion,
        // Keep the top of the content in place and let the bottom edge move, like a curtain.
        alignment: AlignmentDirectional.topStart,
        child: FadeTransition(opacity: expansion, child: content),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.body,
        borderRadius: roundTop
            ? BorderRadius.circular(_radius)
            : const BorderRadius.vertical(bottom: Radius.circular(_radius)),
        border: Border.all(color: colors.border),
      ),
      child: content,
    );
  }
}

/// Gives the avatar of a group header a soft shadow in its own color, which lifts it off the tinted
/// header. [color] is the (darker) color of the avatar.
class ModelGroupAvatarGlow extends StatelessWidget {
  final Color color;
  final Widget child;

  const ModelGroupAvatarGlow({
    super.key,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kModelGroupAvatarRadius),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Header of a group: [avatar] + title (with an optional badge) + subtitle + enabled count + whole-group
/// switch + [actions] + collapse arrow.
///
/// The whole-group switch only appears while collapsed (when expanded each model's own switch controls
/// it). It shows as on as long as some model is enabled: switching it then disables all of them, and
/// switching it while all are disabled enables all of them ([onToggleAll] gets `true` to disable).
///
/// Tapping the header toggles [collapsed]. By default the tap shows the Material feedback (a ripple
/// spreading from the pointer) and the header is tinted while hovered or pressed. With [inkEffects] off
/// there is neither: the header keeps its own background color in every pointer state, so a hovered
/// header looks exactly like a resting one. Tapping and the click cursor work either way.
class ModelGroupHeader extends StatelessWidget {
  final Widget avatar;
  final String title;
  final Widget? titleBadge;
  final String? subtitle;
  final bool collapsed;
  final int enabledCount;
  final int totalCount;
  final VoidCallback onToggleCollapsed;
  final Future<void> Function(bool disabled)? onToggleAll;
  final List<Widget> actions;
  final bool inkEffects;

  const ModelGroupHeader({
    super.key,
    required this.avatar,
    required this.title,
    this.titleBadge,
    this.subtitle,
    required this.collapsed,
    required this.enabledCount,
    required this.totalCount,
    required this.onToggleCollapsed,
    this.onToggleAll,
    this.actions = const [],
    this.inkEffects = true,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);
    final subtitleText = subtitle ?? '';
    final showSwitch = collapsed && totalCount > 0 && onToggleAll != null;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onToggleCollapsed,
        // Null keeps the theme defaults. Without ink effects the overlay (hover / pressed / focus tint)
        // is transparent and the splash draws nothing, so only the header's own background shows.
        splashFactory: inkEffects ? null : NoSplash.splashFactory,
        overlayColor: inkEffects
            ? null
            : const WidgetStatePropertyAll(Colors.transparent),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _inset),
          child: Row(
            children: [
              avatar,
              const SizedBox(width: _avatarGap),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: colors.title,
                            ),
                          ),
                        ),
                        if (titleBadge != null) ...[
                          const SizedBox(width: 8),
                          titleBadge!,
                        ],
                      ],
                    ),
                    if (subtitleText.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      _EllipsisText(
                        subtitleText,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colors.subtitle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _CountPill(enabledCount: enabledCount, totalCount: totalCount),
              // The switch comes and goes with the collapsed state: let it unfold (and fade) instead of
              // popping in, so the title column gives up its width smoothly.
              AnimatedSwitcher(
                duration: _toggleDurationOf(context),
                switchInCurve: _toggleCurve,
                switchOutCurve: _toggleCurve,
                transitionBuilder: (child, animation) => SizeTransition(
                  axis: Axis.horizontal,
                  // Anchored to the right, so the switch stays where it ends up while the space opens. The
                  // slot is as tall as the header, so the switch has to be centered in it vertically.
                  alignment: AlignmentDirectional.centerEnd,
                  sizeFactor: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: showSwitch
                    ? Padding(
                        key: const ValueKey('group-switch'),
                        padding: const EdgeInsets.only(left: 12),
                        child: ModelGroupSwitch(
                          value: enabledCount > 0,
                          onChanged: (_) => onToggleAll!(enabledCount > 0),
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('no-group-switch')),
              ),
              for (final action in actions) ...[
                const SizedBox(width: 8),
                action,
              ],
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: collapsed ? 0 : 0.5,
                duration: _toggleDurationOf(context),
                curve: _toggleCurve,
                child: Icon(
                  Icons.expand_more_rounded,
                  size: 22,
                  color: colors.subtitle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "2/3 enabled" in a capsule with a status dot: green while some model is enabled, grey when none is.
class _CountPill extends StatelessWidget {
  final int enabledCount;
  final int totalCount;

  const _CountPill({required this.enabledCount, required this.totalCount});

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colors.headerPill,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: enabledCount > 0
                  ? _enabledGreen
                  : colors.subtitle.withValues(alpha: 0.5),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'appModelsEnabledCount'.trParams({
              'enabled': '$enabledCount',
              'total': '$totalCount',
            }),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: colors.subtitle,
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether a single-line label will be ellipsized at its available width.
bool modelLabelOverflows(
  BuildContext context,
  String text,
  TextStyle style,
  double maxWidth,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    maxLines: 1,
    ellipsis: '…',
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: maxWidth);
  final truncated = painter.didExceedMaxLines;
  painter.dispose();
  return truncated;
}

/// A single-line text that shows its full content in a tooltip, but only when it is actually cut off.
class _EllipsisText extends StatelessWidget {
  final String text;
  final TextStyle style;

  const _EllipsisText(this.text, {required this.style});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final truncated = modelLabelOverflows(
          context,
          text,
          style,
          constraints.maxWidth,
        );
        final label = Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
        return truncated ? Tooltip(message: text, child: label) : label;
      },
    );
  }
}

/// The on / off switch used by group headers and model rows.
///
/// [compact] is the smaller one for the model rows: they are the quiet level under the group header, so
/// their controls are scaled down against the header's.
class ModelGroupSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool compact;

  const ModelGroupSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: compact ? 22 : 28,
      width: compact ? 36 : 44,
      child: FittedBox(
        fit: BoxFit.contain,
        child: Switch(
          value: value,
          activeTrackColor: _enabledGreen,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Sub-header of the models of one task inside a group, such as "Chat · 2".
///
/// Deliberately plain text with a colored dot: a tag-like chip here would look like a property of the
/// neighbouring model instead of a level of the list.
class ModelTaskSectionLabel extends StatelessWidget {
  final ModelTask task;
  final int count;

  const ModelTaskSectionLabel({
    super.key,
    required this.task,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_inset, 16, _inset, 4),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: ModelTaskChip.colorOf(task),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'modelTaskSectionTitle'.trParams({
                'task': task.localizedDisplayName,
                'count': '$count',
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: colors.subtitle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How long the mouse has to rest on a model name before its description shows.
///
/// Long enough that sweeping the pointer across a list does not flash a tooltip on every row it passes,
/// short enough that it does not feel unresponsive. Same as the other name hovers of the app.
const Duration kModelDescriptionTooltipDelay = Duration(milliseconds: 500);

/// Widest a description tooltip gets; a longer description wraps onto more lines instead of stretching
/// across the whole window.
const double _descriptionTooltipMaxWidth = 360;

/// Shows the description (the note of a model) in a tooltip while the mouse rests on [child], usually
/// the name of the model.
///
/// The description is not shown in the list itself: it can be long and would only crowd the rows. An
/// empty or blank [description] adds nothing, so there is never an empty tooltip.
class ModelDescriptionTooltip extends StatelessWidget {
  final String description;
  final Widget child;

  const ModelDescriptionTooltip({
    super.key,
    required this.description,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final text = description.trim();
    if (text.isEmpty) return child;

    return Tooltip(
      message: text,
      waitDuration: kModelDescriptionTooltipDelay,
      constraints: const BoxConstraints(maxWidth: _descriptionTooltipMaxWidth),
      child: child,
    );
  }
}

/// One model inside a group container.
///
/// Left to right: [avatar]; the name followed by its [attributes] (the same tags as the model library and
/// the local models show, such as the input modalities), over the alias (on a single line); the [status]
/// of the model, such as how it is billed, which is a column of its own so it can be scanned; and the
/// [trailing] controls. A soft background shows on hover.
///
/// The [details] share the alias line, after the alias, such as the spec of a remote model (context length,
/// maximum output length, API protocol). They wrap below the alias when the row is narrow.
///
/// The [description] is not part of the row: it shows in a tooltip once the mouse has rested on the name
/// for [kModelDescriptionTooltipDelay] (see [ModelDescriptionTooltip]).
class ModelGroupRow extends StatefulWidget {
  final Widget avatar;
  final String name;
  final List<Widget> attributes;
  final String alias;
  final String description;
  final List<Widget> details;
  final Widget? status;
  final Widget trailing;

  const ModelGroupRow({
    super.key,
    required this.avatar,
    required this.name,
    this.attributes = const [],
    this.alias = '',
    this.description = '',
    this.details = const [],
    this.status,
    required this.trailing,
  });

  @override
  State<ModelGroupRow> createState() => _ModelGroupRowState();
}

class _ModelGroupRowState extends State<ModelGroupRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: _hovering ? colors.hover : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            widget.avatar,
            const SizedBox(width: _avatarGap),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Laid out like the name row of the model library and the local models: the tags
                  // follow the name and wrap below it when the row is narrow.
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      // The description of the model shows here, once the mouse has rested on the name.
                      ModelDescriptionTooltip(
                        description: widget.description,
                        child: Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: colors.title,
                          ),
                        ),
                      ),
                      ...widget.attributes,
                    ],
                  ),
                  // The alias is the name callers use in the API, so it stays on the row. The details follow it
                  // on the same line and wrap below it only when the row is too narrow for both.
                  if (widget.alias.isNotEmpty || widget.details.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: kModelSpecSpacing,
                        runSpacing: 2,
                        children: [
                          if (widget.alias.isNotEmpty)
                            _EllipsisText(
                              widget.alias,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.title.withValues(alpha: 0.7),
                              ),
                            ),
                          ...widget.details,
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (widget.status != null) ...[
              widget.status!,
              const SizedBox(width: 14),
            ],
            widget.trailing,
          ],
        ),
      ),
    );
  }
}

/// The models of a group grouped by task: a sub-header per task (only when [shouldShowTaskSections] says
/// they are worth showing) followed by the rows built by [rowBuilder], with a hairline between two rows.
class ModelTaskSections extends StatelessWidget {
  final List<ModelInfo> models;
  final Widget Function(ModelInfo model) rowBuilder;

  const ModelTaskSections({
    super.key,
    required this.models,
    required this.rowBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final colors = _GroupColors.of(context);
    final sections = groupModelsByTask(models);
    final showLabels = shouldShowTaskSections(sections);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final section in sections) ...[
          if (showLabels)
            ModelTaskSectionLabel(
              task: section.task,
              count: section.models.length,
            ),
          for (var i = 0; i < section.models.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: _dividerInset,
                endIndent: _inset,
                color: colors.border,
              ),
            rowBuilder(section.models[i]),
          ],
        ],
      ],
    );
  }
}
