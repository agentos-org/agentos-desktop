import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:agentos_runtime/agentos_runtime.dart'
    hide RuntimeTrString, AppLogger;

import '../../../services/gateway/kernel_memory_debug_service.dart';
import '../../../services/system/notification_service.dart';
import '../../../shared/logging/app_logger.dart';
import 'memory_debug_page.dart';

enum _MemoryTab { memory, preference }

class MemorySettingsPanel extends StatefulWidget {
  final Color color;

  const MemorySettingsPanel({
    super.key,
    required this.color,
  });

  @override
  State<MemorySettingsPanel> createState() => _MemorySettingsPanelState();
}

class _MemorySettingsPanelState extends State<MemorySettingsPanel> {
  static final _logger = AppLogger.settings;

  bool _showDebugPage = false;
  _MemoryTab _currentTab = _MemoryTab.memory;

  List<MemoryRecordListItem> _memoryRecords = [];
  bool _memoryLoading = false;
  bool _memoryHasMore = true;
  int _memoryPage = 0;
  static const int _memoryPageSize = 50;

  List<PreferenceListItem> _preferenceItems = [];
  bool _preferenceLoading = false;

  final Set<String> _deletingMemoryIds = {};
  final Set<String> _deletingPreferenceKeys = {};

  KernelMemoryDebugService? get _kernelService =>
      GatewayHost.instance.kernelMemoryDebugService;

  @override
  void initState() {
    super.initState();
    _loadMemoryRecords();
  }

  Future<void> _loadMemoryRecords({bool reset = true}) async {
    final kernel = _kernelService;
    if (kernel == null || _memoryLoading) return;

    setState(() {
      _memoryLoading = true;
      if (reset) {
        _memoryPage = 0;
        _memoryRecords = [];
        _memoryHasMore = true;
      }
    });

    try {
      final records = await kernel.listMemoryRecords(
        pageNum: _memoryPage,
        pageSize: _memoryPageSize,
      );
      if (!mounted) return;
      setState(() {
        if (reset) {
          _memoryRecords = List.of(records);
        } else {
          _memoryRecords = [..._memoryRecords, ...records];
        }
        _memoryHasMore = records.length >= _memoryPageSize;
        _memoryLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _memoryLoading = false);
    }
  }

  Future<void> _loadMoreMemory() async {
    if (!_memoryHasMore || _memoryLoading) return;
    _memoryPage++;
    await _loadMemoryRecords(reset: false);
  }

  Future<void> _deleteMemoryRecord(MemoryRecordListItem item) async {
    final kernel = _kernelService;
    if (kernel == null) return;

    setState(() => _deletingMemoryIds.add(item.id));
    try {
      await kernel.deleteMemoryRecord(item.id);
      if (!mounted) return;
      setState(() {
        _memoryRecords.removeWhere((r) => r.id == item.id);
        _deletingMemoryIds.remove(item.id);
      });
    } catch (e) {
      _logger.severe('Failed to delete memory record: $e');
      if (!mounted) return;
      setState(() => _deletingMemoryIds.remove(item.id));
      NotificationService.instance.error('deleteFailed'.tr, '$e');
    }
  }

  Future<void> _loadPreferenceItems() async {
    final kernel = _kernelService;
    if (kernel == null || _preferenceLoading) return;

    setState(() {
      _preferenceLoading = true;
      _preferenceItems = [];
    });

    try {
      final items = await kernel.listPreferenceItems();
      if (!mounted) return;
      setState(() {
        _preferenceItems = List.of(items);
        _preferenceLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _preferenceLoading = false);
    }
  }

  Future<void> _deletePreferenceItem(PreferenceListItem item) async {
    final kernel = _kernelService;
    if (kernel == null) return;

    setState(() => _deletingPreferenceKeys.add(item.key));
    try {
      await kernel.deletePreferenceKey(item.key);
      if (!mounted) return;
      setState(() {
        _preferenceItems.removeWhere((p) => p.key == item.key);
        _deletingPreferenceKeys.remove(item.key);
      });
    } catch (e) {
      _logger.severe('Failed to delete preference item: $e');
      if (!mounted) return;
      setState(() => _deletingPreferenceKeys.remove(item.key));
      NotificationService.instance.error('deleteFailed'.tr, '$e');
    }
  }

  void _onTabChanged(_MemoryTab tab) {
    if (tab == _currentTab) return;
    setState(() => _currentTab = tab);
    if (tab == _MemoryTab.memory && _memoryRecords.isEmpty) {
      _loadMemoryRecords();
    } else if (tab == _MemoryTab.preference && _preferenceItems.isEmpty) {
      _loadPreferenceItems();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    if (_showDebugPage) {
      final kernelService = _kernelService;
      if (kernelService != null) {
        return MemoryDebugPage(
          kernelService: kernelService,
          onBack: () => setState(() => _showDebugPage = false),
        );
      }
      setState(() => _showDebugPage = false);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.memory,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 16),
            Text(
              'memoryTitle'.tr,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                color: primaryTextColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Spacer(),
            _SegmentControl(
              currentTab: _currentTab,
              onTabChanged: _onTabChanged,
              isDark: isDark,
              onDebugActivated: () =>
                  setState(() => _showDebugPage = true),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  icon: Icon(Icons.refresh, color: primaryTextColor),
                  onPressed: () {
                    if (_currentTab == _MemoryTab.memory) {
                      _loadMemoryRecords();
                    } else {
                      _loadPreferenceItems();
                    }
                  },
                  tooltip: 'refresh'.tr,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Expanded(
          child: _currentTab == _MemoryTab.memory
              ? _buildMemoryList(isDark)
              : _buildPreferenceList(isDark),
        ),
      ],
    );
  }

  Widget _buildMemoryList(bool isDark) {
    if (_kernelService == null) {
      return _buildEmptyState(
        isDark,
        Icons.memory,
        'kernelNotStarted'.tr,
        'kernelNotStartedHint'.tr,
      );
    }
    if (_memoryLoading && _memoryRecords.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: widget.color,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'loadingMemory'.tr,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white38 : Colors.grey.shade500,
              ),
            ),
          ],
        ),
      );
    }
    if (_memoryRecords.isEmpty) {
      return _buildEmptyState(
        isDark,
        Icons.auto_awesome,
        'noMemoryRecords'.tr,
        'noMemoryRecordsHint'.tr,
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollEndNotification &&
            notification.metrics.extentAfter < 100) {
          _loadMoreMemory();
        }
        return false;
      },
      child: ListView.builder(
        padding: EdgeInsets.zero,
        itemCount: _memoryRecords.length + (_memoryHasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _memoryRecords.length) {
            return _memoryLoading
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: widget.color,
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink();
          }
          final item = _memoryRecords[index];
          final isDeleting = _deletingMemoryIds.contains(item.id);
          return _MemoryRecordTile(
            text: item.text,
            timestamp: item.timestamp,
            isDark: isDark,
            isDeleting: isDeleting,
            accentColor: widget.color,
            onDelete: () => _deleteMemoryRecord(item),
          );
        },
      ),
    );
  }

  Widget _buildPreferenceList(bool isDark) {
    if (_kernelService == null) {
      return _buildEmptyState(
        isDark,
        Icons.tune,
        'kernelNotStarted'.tr,
        'kernelNotStartedHint'.tr,
      );
    }
    if (_preferenceLoading && _preferenceItems.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: widget.color,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'loadingPreferences'.tr,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white38 : Colors.grey.shade500,
              ),
            ),
          ],
        ),
      );
    }
    if (_preferenceItems.isEmpty) {
      return _buildEmptyState(
        isDark,
        Icons.tune,
        'noPreferences'.tr,
        'noPreferencesHint'.tr,
      );
    }

    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _preferenceItems.length,
      itemBuilder: (context, index) {
        final item = _preferenceItems[index];
        final isDeleting = _deletingPreferenceKeys.contains(item.key);
        return _PreferenceItemTile(
          itemKey: item.key,
          text: item.text,
          isDark: isDark,
          isDeleting: isDeleting,
          accentColor: widget.color,
          onDelete: () => _deletePreferenceItem(item),
        );
      },
    );
  }

  Widget _buildEmptyState(
    bool isDark,
    IconData icon,
    String title,
    String subtitle,
  ) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              size: 28,
              color: widget.color.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white60 : Colors.grey.shade600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white30 : Colors.grey.shade400,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Segment Control
// ---------------------------------------------------------------------------

class _SegmentControl extends StatefulWidget {
  final _MemoryTab currentTab;
  final ValueChanged<_MemoryTab> onTabChanged;
  final bool isDark;
  final VoidCallback? onDebugActivated;

  const _SegmentControl({
    required this.currentTab,
    required this.onTabChanged,
    required this.isDark,
    this.onDebugActivated,
  });

  @override
  State<_SegmentControl> createState() => _SegmentControlState();
}

class _SegmentControlState extends State<_SegmentControl> {
  static const _accent = Color(0xFFAF52DE);
  static const _debugTapThreshold = 10;
  static const _debugTapWindow = Duration(seconds: 5);

  int _consecutiveTaps = 0;
  DateTime? _firstTapTime;

  void _handleSegmentTap(_MemoryTab tab) {
    final now = DateTime.now();
    if (_firstTapTime == null ||
        now.difference(_firstTapTime!) > _debugTapWindow) {
      _consecutiveTaps = 0;
      _firstTapTime = now;
    }
    _consecutiveTaps++;
    if (_consecutiveTaps >= _debugTapThreshold) {
      _consecutiveTaps = 0;
      _firstTapTime = null;
      _openDebugPage();
      return;
    }
    widget.onTabChanged(tab);
  }

  void _openDebugPage() {
    widget.onDebugActivated?.call();
  }

  @override
  Widget build(BuildContext context) {
    final borderColor = widget.isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.grey.shade300;

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: borderColor, width: 1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSegmentItem(0, 'memoryTab'.tr, Icons.auto_awesome, isFirst: true),
          Container(width: 1, height: 28, color: borderColor),
          _buildSegmentItem(1, 'preferenceTab'.tr, Icons.tune, isLast: true),
        ],
      ),
    );
  }

  Widget _buildSegmentItem(
    int index,
    String label,
    IconData icon, {
    bool isFirst = false,
    bool isLast = false,
  }) {
    final tab = index == 0 ? _MemoryTab.memory : _MemoryTab.preference;
    final isSelected = widget.currentTab == tab;

    final bgColor = isSelected
        ? (widget.isDark
            ? _accent.withValues(alpha: 0.15)
            : _accent.withValues(alpha: 0.08))
        : Colors.transparent;
    final textColor = isSelected
        ? _accent
        : (widget.isDark ? Colors.white60 : Colors.grey.shade600);

    return GestureDetector(
      onTap: () => _handleSegmentTap(tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minWidth: 88),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.horizontal(
            left: isFirst ? const Radius.circular(7) : Radius.zero,
            right: isLast ? const Radius.circular(7) : Radius.zero,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 14),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: textColor),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                    color: textColor,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Memory summary list item
// ---------------------------------------------------------------------------

class _MemoryRecordTile extends StatefulWidget {
  final String text;
  final DateTime timestamp;
  final bool isDark;
  final bool isDeleting;
  final Color accentColor;
  final VoidCallback onDelete;

  const _MemoryRecordTile({
    required this.text,
    required this.timestamp,
    required this.isDark,
    required this.isDeleting,
    required this.accentColor,
    required this.onDelete,
  });

  @override
  State<_MemoryRecordTile> createState() => _MemoryRecordTileState();
}

class _MemoryRecordTileState extends State<_MemoryRecordTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.isDark ? Colors.white : const Color(0xFF1D1D1F);
    final normalBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.04)
        : Colors.black.withValues(alpha: 0.02);
    final hoverBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.05);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _hovered ? hoverBg : normalBg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 3,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: SelectableText(
                  widget.text,
                  style: TextStyle(
                    fontSize: 13,
                    color: textColor,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Align(
                alignment: Alignment.center,
                child: _buildDeleteButton(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeleteButton() {
    if (widget.isDeleting) {
      return const SizedBox(
        width: 32,
        height: 32,
        child: Padding(
          padding: EdgeInsets.all(8),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
        ),
      );
    }
    if (_hovered) {
      return _DeleteIconButton(
        isDark: widget.isDark,
        onPressed: widget.onDelete,
      );
    }
    return const SizedBox(width: 32, height: 32);
  }
}

// ---------------------------------------------------------------------------
// Generic small delete button
// ---------------------------------------------------------------------------

class _DeleteIconButton extends StatefulWidget {
  final bool isDark;
  final VoidCallback onPressed;

  const _DeleteIconButton({
    required this.isDark,
    required this.onPressed,
  });

  @override
  State<_DeleteIconButton> createState() => _DeleteIconButtonState();
}

class _DeleteIconButtonState extends State<_DeleteIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hoverBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.1)
        : Colors.black.withValues(alpha: 0.06);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Tooltip(
          message: 'delete'.tr,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _hovered ? hoverBg : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.delete_outline,
              size: 15,
              color: widget.isDark ? Colors.white54 : Colors.grey.shade500,
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Preference list item
// ---------------------------------------------------------------------------

class _PreferenceItemTile extends StatefulWidget {
  final String itemKey;
  final String text;
  final bool isDark;
  final bool isDeleting;
  final Color accentColor;
  final VoidCallback onDelete;

  const _PreferenceItemTile({
    required this.itemKey,
    required this.text,
    required this.isDark,
    required this.isDeleting,
    required this.accentColor,
    required this.onDelete,
  });

  @override
  State<_PreferenceItemTile> createState() => _PreferenceItemTileState();
}

class _PreferenceItemTileState extends State<_PreferenceItemTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.isDark ? Colors.white : const Color(0xFF1D1D1F);
    final normalBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.04)
        : Colors.black.withValues(alpha: 0.02);
    final hoverBg = widget.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.05);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _hovered ? hoverBg : normalBg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 3,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      widget.text,
                      style: TextStyle(
                        fontSize: 13,
                        color: textColor,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: widget.isDark
                            ? Colors.white.withValues(alpha: 0.06)
                            : Colors.black.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        widget.itemKey,
                        style: TextStyle(
                          fontSize: 11,
                          color: widget.isDark
                              ? Colors.white38
                              : Colors.grey.shade400,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Align(
                alignment: Alignment.center,
                child: _buildDeleteButton(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeleteButton() {
    if (widget.isDeleting) {
      return const SizedBox(
        width: 32,
        height: 32,
        child: Padding(
          padding: EdgeInsets.all(8),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 1.5),
          ),
        ),
      );
    }
    if (_hovered) {
      return _DeleteIconButton(
        isDark: widget.isDark,
        onPressed: widget.onDelete,
      );
    }
    return const SizedBox(width: 32, height: 32);
  }
}
