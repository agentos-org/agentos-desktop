import 'dart:convert';

import 'package:agentos_runtime/kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../services/gateway/kernel_memory_debug_service.dart';
import '../../../services/system/notification_service.dart';

enum _DebugTab { records, summaries, preferences }

class MemoryDebugPage extends StatefulWidget {
  final KernelMemoryDebugService kernelService;
  final VoidCallback? onBack;

  const MemoryDebugPage({super.key, required this.kernelService, this.onBack});

  @override
  State<MemoryDebugPage> createState() => _MemoryDebugPageState();
}

class _MemoryDebugPageState extends State<MemoryDebugPage> {
  static const _accent = Color(0xFFAF52DE);
  static const _pageSize = 50;

  _DebugTab _currentTab = _DebugTab.records;

  List<MemoryRecord> _records = [];
  bool _recordsLoading = false;
  bool _recordsHasMore = true;
  int _recordsOffset = 0;

  List<MemoryRecord> _summaries = [];
  bool _summariesLoading = false;

  List<PreferenceListItem> _preferences = [];
  bool _preferencesLoading = false;

  bool _actionRunning = false;

  @override
  void initState() {
    super.initState();
    _loadRecords();
  }

  Future<void> _loadRecords({bool reset = true}) async {
    if (_recordsLoading) return;
    setState(() {
      _recordsLoading = true;
      if (reset) {
        _recordsOffset = 0;
        _records = [];
        _recordsHasMore = true;
      }
    });
    try {
      final records = await widget.kernelService.listRawMemoryRecords(
        offset: _recordsOffset,
        limit: _pageSize,
        descending: true,
      );
      if (!mounted) return;
      setState(() {
        _records = reset ? records : [..._records, ...records];
        _recordsHasMore = records.length >= _pageSize;
        _recordsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _recordsLoading = false);
      NotificationService.instance.error('loadFailed'.tr, '$e');
    }
  }

  Future<void> _loadMoreRecords() async {
    if (_recordsLoading || !_recordsHasMore) return;
    _recordsOffset += _pageSize;
    await _loadRecords(reset: false);
  }

  Future<void> _loadSummaries() async {
    if (_summariesLoading) return;
    setState(() {
      _summariesLoading = true;
      _summaries = [];
    });
    try {
      final all = await widget.kernelService.listAllMemoryRecords(
        type: memorySummaryType,
        offset: 0,
        limit: 200,
        descending: true,
      );
      if (!mounted) return;
      setState(() {
        _summaries = all;
        _summariesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _summariesLoading = false);
      NotificationService.instance.error('loadFailed'.tr, '$e');
    }
  }

  Future<void> _loadPreferences() async {
    if (_preferencesLoading) return;
    setState(() {
      _preferencesLoading = true;
      _preferences = [];
    });
    try {
      final items = await widget.kernelService.listPreferenceItems();
      if (!mounted) return;
      setState(() {
        _preferences = items;
        _preferencesLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _preferencesLoading = false);
      NotificationService.instance.error('loadFailed'.tr, '$e');
    }
  }

  void _onTabChanged(_DebugTab tab) {
    if (tab == _currentTab) return;
    setState(() => _currentTab = tab);
    switch (tab) {
      case _DebugTab.records:
        if (_records.isEmpty) _loadRecords();
        break;
      case _DebugTab.summaries:
        if (_summaries.isEmpty) _loadSummaries();
        break;
      case _DebugTab.preferences:
        if (_preferences.isEmpty) _loadPreferences();
        break;
    }
  }

  Future<void> _deleteRecord(MemoryRecord record) async {
    final id = record.id;
    if (id == null || id.isEmpty) return;
    try {
      await widget.kernelService.deleteMemoryRecord(id);
      if (!mounted) return;
      setState(() {
        _records.removeWhere((item) => item.id == id);
        _summaries.removeWhere((item) => item.id == id);
      });
    } catch (e) {
      NotificationService.instance.error('deleteFailed'.tr, '$e');
    }
  }

  Future<void> _deletePreference(PreferenceListItem item) async {
    try {
      await widget.kernelService.deletePreferenceKey(item.key);
      if (!mounted) return;
      setState(() {
        _preferences.removeWhere((entry) => entry.key == item.key);
      });
    } catch (e) {
      NotificationService.instance.error('deleteFailed'.tr, '$e');
    }
  }

  Future<void> _triggerSummarization() async {
    if (_actionRunning) return;
    setState(() => _actionRunning = true);
    try {
      final result = await widget.kernelService.triggerMemorySummarization();
      if (!mounted) return;
      if (result.reason == MemorySummarizationTriggerResult.reasonGenerated) {
        NotificationService.instance.success(
          'completed'.tr,
          'generatedSummaries'.trParams({'count': '${result.summaries.length}'}),
        );
      } else {
        NotificationService.instance.info(
          'noSummaryGenerated'.tr,
          _summarizationReasonText(result),
        );
      }
      await _loadSummaries();
      await _loadRecords();
    } catch (e) {
      NotificationService.instance.error('executeFailed'.tr, '$e');
    } finally {
      if (mounted) setState(() => _actionRunning = false);
    }
  }

  Future<void> _clearPreferences() async {
    final confirmed = await _confirmDialog('clearAllPreferencesConfirm'.tr);
    if (!confirmed) return;
    setState(() => _actionRunning = true);
    try {
      await widget.kernelService.clearPreferences();
      if (!mounted) return;
      setState(() => _preferences = []);
      NotificationService.instance.success('cleared'.tr, 'preferenceDataCleared'.tr);
    } catch (e) {
      NotificationService.instance.error('deleteFailed'.tr, '$e');
    } finally {
      if (mounted) setState(() => _actionRunning = false);
    }
  }

  Future<void> _triggerPreferenceExtraction() async {
    if (_actionRunning) return;
    setState(() => _actionRunning = true);
    try {
      final extracted = await widget.kernelService
          .triggerPreferenceExtraction();
      if (!mounted) return;
      if (extracted.reason ==
          PreferenceExtractionTriggerResult.reasonGenerated) {
        NotificationService.instance.success(
          'completed'.tr,
          'extractedPreferences'.trParams({'count': '${extracted.preferences.length}'}),
        );
      } else {
        NotificationService.instance.info(
          'noPreferenceGenerated'.tr,
          _preferenceReasonText(extracted),
        );
      }
      await _loadPreferences();
    } catch (e) {
      NotificationService.instance.error('executeFailed'.tr, '$e');
    } finally {
      if (mounted) setState(() => _actionRunning = false);
    }
  }

  Future<void> _deleteAllRawMemory() async {
    final confirmed = await _confirmDialog('clearAllRecordsConfirm'.tr);
    if (!confirmed) return;
    setState(() => _actionRunning = true);
    try {
      await widget.kernelService.deleteAllRawMemoryRecords();
      if (!mounted) return;
      setState(() {
        _records = [];
        _recordsHasMore = false;
      });
      NotificationService.instance.success('cleared'.tr, 'rawMemoryCleared'.tr);
    } catch (e) {
      NotificationService.instance.error('clearFailed'.tr, '$e');
    } finally {
      if (mounted) setState(() => _actionRunning = false);
    }
  }

  Future<void> _deleteAllSummaries() async {
    final confirmed = await _confirmDialog('clearAllSummariesConfirm'.tr);
    if (!confirmed) return;
    setState(() => _actionRunning = true);
    try {
      await widget.kernelService.deleteAllMemorySummaries();
      if (!mounted) return;
      setState(() {
        _summaries = [];
      });
      NotificationService.instance.success('cleared'.tr, 'summariesCleared'.tr);
    } catch (e) {
      NotificationService.instance.error('clearFailed'.tr, '$e');
    } finally {
      if (mounted) setState(() => _actionRunning = false);
    }
  }

  Future<bool> _confirmDialog(String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('confirm'.tr),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('cancel'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text('confirm'.tr),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
    final cardColor = isDark ? const Color(0xFF2C2C2E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1D1D1F);

    return Container(
      color: bgColor,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                if (widget.onBack != null)
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: textColor, size: 20),
                    onPressed: widget.onBack,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                if (widget.onBack != null) const SizedBox(width: 4),
                Text(
                  'memoryAndPreferenceDebug'.tr,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _TabBar(
              currentTab: _currentTab,
              onChanged: _onTabChanged,
              isDark: isDark,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _buildContent(isDark, cardColor, textColor)),
        ],
      ),
    );
  }

  Widget _buildContent(bool isDark, Color cardColor, Color textColor) {
    switch (_currentTab) {
      case _DebugTab.records:
        return _buildRecordsTab(isDark, cardColor, textColor);
      case _DebugTab.summaries:
        return _buildSummariesTab(isDark, cardColor, textColor);
      case _DebugTab.preferences:
        return _buildPreferencesTab(isDark, cardColor, textColor);
    }
  }

  Widget _buildRecordsTab(bool isDark, Color cardColor, Color textColor) {
    return Column(
      children: [
        _Toolbar(
          cardColor: cardColor,
          textColor: textColor,
          actions: [
            _ToolbarAction(
              icon: Icons.refresh,
              label: 'refresh'.tr,
              onTap: _recordsLoading ? null : () => _loadRecords(),
            ),
            _ToolbarAction(
              icon: Icons.delete_sweep,
              label: 'clear'.tr,
              destructive: true,
              onTap: _actionRunning ? null : _deleteAllRawMemory,
            ),
          ],
        ),
        Expanded(
          child: _recordsLoading && _records.isEmpty
              ? _buildLoading(_accent)
              : _records.isEmpty
              ? _buildEmpty(textColor, 'noRawMemoryRecords'.tr)
              : NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is ScrollEndNotification &&
                        notification.metrics.extentAfter < 120) {
                      _loadMoreRecords();
                    }
                    return false;
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: _records.length + (_recordsHasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= _records.length) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        );
                      }
                      final record = _records[index];
                      return _MemoryRecordTile(
                        record: record,
                        cardColor: cardColor,
                        textColor: textColor,
                        typeColor: _typeColor(record.type),
                        onCopy: () => _copyText(_prettyJson(record.data)),
                        onDelete: () => _deleteRecord(record),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildSummariesTab(bool isDark, Color cardColor, Color textColor) {
    return Column(
      children: [
        _Toolbar(
          cardColor: cardColor,
          textColor: textColor,
          actions: [
            _ToolbarAction(
              icon: Icons.refresh,
              label: 'refresh'.tr,
              onTap: _summariesLoading ? null : _loadSummaries,
            ),
            _ToolbarAction(
              icon: Icons.auto_awesome,
              label: 'generateSummary'.tr,
              onTap: _actionRunning ? null : _triggerSummarization,
            ),
            _ToolbarAction(
              icon: Icons.delete_sweep,
              label: 'clearSummaries'.tr,
              destructive: true,
              onTap: _actionRunning ? null : _deleteAllSummaries,
            ),
          ],
        ),
        Expanded(
          child: _summariesLoading && _summaries.isEmpty
              ? _buildLoading(_accent)
              : _summaries.isEmpty
              ? _buildEmpty(textColor, 'noSummaryRecords'.tr)
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: _summaries.length,
                  itemBuilder: (context, index) {
                    final record = _summaries[index];
                    return _MemoryRecordTile(
                      record: record,
                      cardColor: cardColor,
                      textColor: textColor,
                      typeColor: _typeColor(record.type),
                      onCopy: () => _copyText(_prettyJson(record.data)),
                      onDelete: () => _deleteRecord(record),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPreferencesTab(bool isDark, Color cardColor, Color textColor) {
    return Column(
      children: [
        _Toolbar(
          cardColor: cardColor,
          textColor: textColor,
          actions: [
            _ToolbarAction(
              icon: Icons.refresh,
              label: 'refresh'.tr,
              onTap: _preferencesLoading ? null : _loadPreferences,
            ),
            _ToolbarAction(
              icon: Icons.auto_awesome,
              label: 'generatePreference'.tr,
              onTap: _actionRunning ? null : _triggerPreferenceExtraction,
            ),
            _ToolbarAction(
              icon: Icons.delete_sweep,
              label: 'clear'.tr,
              destructive: true,
              onTap: _actionRunning ? null : _clearPreferences,
            ),
          ],
        ),
        Expanded(
          child: _preferencesLoading && _preferences.isEmpty
              ? _buildLoading(_accent)
              : _preferences.isEmpty
              ? _buildEmpty(textColor, 'noPreferenceData'.tr)
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: _preferences.length,
                  itemBuilder: (context, index) {
                    final item = _preferences[index];
                    return _PreferenceTile(
                      item: item,
                      cardColor: cardColor,
                      textColor: textColor,
                      onCopy: () => _copyText(item.text),
                      onDelete: () => _deletePreference(item),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildLoading(Color color) {
    return Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      ),
    );
  }

  Widget _buildEmpty(Color textColor, String text) {
    return Center(
      child: Text(
        text,
        style: TextStyle(fontSize: 13, color: textColor.withValues(alpha: 0.5)),
      ),
    );
  }

  void _copyText(String text) {
    Clipboard.setData(ClipboardData(text: text));
    NotificationService.instance.success('copied'.tr, 'copiedToClipboard'.tr);
  }

  Color _typeColor(String type) {
    switch (type) {
      case memorySummaryType:
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  String _prettyJson(Map<String, dynamic>? data) {
    if (data == null || data.isEmpty) return '{}';
    try {
      return const JsonEncoder.withIndent('  ').convert(data);
    } catch (_) {
      return data.toString();
    }
  }

  static String formatTime(DateTime time) {
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${pad(time.month)}-${pad(time.day)} '
        '${pad(time.hour)}:${pad(time.minute)}:${pad(time.second)}';
  }

  String _summarizationReasonText(MemorySummarizationTriggerResult result) {
    switch (result.reason) {
      case MemorySummarizationTriggerResult.reasonEmpty:
        return 'noRawMemoryForSummary'.tr;
      case MemorySummarizationTriggerResult.reasonInsufficientRecords:
        return 'insufficientRecords'.trParams({'current': '${result.memoryItemCount}', 'required': '${result.minRequired}'});
      case MemorySummarizationTriggerResult.reasonNoNewSummary:
        return 'noNewSummary'.tr;
      case MemorySummarizationTriggerResult.reasonGenerated:
        return 'summaryGenerated'.trParams({'count': '${result.summaries.length}'});
      default:
        return 'summaryNotGenerated'.trParams({'reason': result.reason});
    }
  }

  String _preferenceReasonText(PreferenceExtractionTriggerResult result) {
    switch (result.reason) {
      case PreferenceExtractionTriggerResult.reasonEmpty:
        return 'noRawMemoryForPreference'.tr;
      case PreferenceExtractionTriggerResult.reasonInsufficientRecords:
        return 'insufficientPreferenceRecords'.trParams({'current': '${result.sourceRecordCount}', 'required': '${result.minRequired}'});
      case PreferenceExtractionTriggerResult.reasonNoNewPreference:
        return 'noNewPreference'.tr;
      case PreferenceExtractionTriggerResult.reasonGenerated:
        return 'extractedPreferencesDetail'.trParams({'count': '${result.preferences.length}'});
      default:
        return 'preferenceNotGenerated'.trParams({'reason': result.reason});
    }
  }
}

class _TabBar extends StatelessWidget {
  final _DebugTab currentTab;
  final ValueChanged<_DebugTab> onChanged;
  final bool isDark;

  const _TabBar({
    required this.currentTab,
    required this.onChanged,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.black.withValues(alpha: 0.04);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          _TabButton(
            label: 'Raw Memory',
            selected: currentTab == _DebugTab.records,
            onTap: () => onChanged(_DebugTab.records),
          ),
          _TabButton(
            label: 'Summaries',
            selected: currentTab == _DebugTab.summaries,
            onTap: () => onChanged(_DebugTab.summaries),
          ),
          _TabButton(
            label: 'Preferences',
            selected: currentTab == _DebugTab.preferences,
            onTap: () => onChanged(_DebugTab.preferences),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 30,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFAF52DE) : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarAction {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  const _ToolbarAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });
}

class _Toolbar extends StatelessWidget {
  final Color cardColor;
  final Color textColor;
  final List<_ToolbarAction> actions;

  const _Toolbar({
    required this.cardColor,
    required this.textColor,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Row(
              children: actions.map((action) {
                final color = action.destructive
                    ? Colors.red
                    : const Color(0xFFAF52DE);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextButton.icon(
                    onPressed: action.onTap,
                    icon: Icon(action.icon, size: 16, color: color),
                    label: Text(
                      action.label,
                      style: TextStyle(color: color, fontSize: 12),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      backgroundColor: color.withValues(alpha: 0.08),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemoryRecordTile extends StatefulWidget {
  final MemoryRecord record;
  final Color cardColor;
  final Color textColor;
  final Color typeColor;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  const _MemoryRecordTile({
    required this.record,
    required this.cardColor,
    required this.textColor,
    required this.typeColor,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  State<_MemoryRecordTile> createState() => _MemoryRecordTileState();
}

class _MemoryRecordTileState extends State<_MemoryRecordTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final text = _primaryText(record);
    return GestureDetector(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: widget.cardColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: widget.typeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    _typeLabel(record),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: widget.typeColor,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  _MemoryDebugPageState.formatTime(record.timestamp),
                  style: TextStyle(
                    fontSize: 11,
                    color: widget.textColor.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: widget.onCopy,
                  child: Icon(
                    Icons.copy,
                    size: 15,
                    color: widget.textColor.withValues(alpha: 0.35),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: widget.onDelete,
                  child: Icon(
                    Icons.delete_outline,
                    size: 16,
                    color: Colors.red.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: widget.textColor,
              ),
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
            ),
            if (_expanded && record.data != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(record.data),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  fontFamily: 'monospace',
                  color: widget.textColor.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _primaryText(MemoryRecord record) {
    final summaryText = record.data?['text'];
    if (summaryText is String && summaryText.trim().isNotEmpty) {
      return summaryText.trim();
    }
    final content = record.data?['content'];
    if (content is String && content.trim().isNotEmpty) {
      return content.trim();
    }
    return record.type;
  }

  String _typeLabel(MemoryRecord record) {
    final bucket = record.data?['bucket'];
    if (bucket is String && bucket.trim().isNotEmpty) {
      return 'SUMMARY:${bucket.toUpperCase()}';
    }
    switch (record.type) {
      case memorySummaryType:
        return 'SUMMARY';
      case 'SHORT_TERM_MEMORY':
        return 'SUMMARY:RECENT';
      case 'LONG_TERM_MEMORY':
        return 'SUMMARY:ARCHIVE';
      default:
        return record.type;
    }
  }
}

class _PreferenceTile extends StatefulWidget {
  final PreferenceListItem item;
  final Color cardColor;
  final Color textColor;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  const _PreferenceTile({
    required this.item,
    required this.cardColor,
    required this.textColor,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  State<_PreferenceTile> createState() => _PreferenceTileState();
}

class _PreferenceTileState extends State<_PreferenceTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return GestureDetector(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: widget.cardColor,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.key,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFAF52DE),
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: widget.onCopy,
                  child: Icon(
                    Icons.copy,
                    size: 15,
                    color: widget.textColor.withValues(alpha: 0.35),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: widget.onDelete,
                  child: Icon(
                    Icons.delete_outline,
                    size: 16,
                    color: Colors.red.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.text,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: widget.textColor,
              ),
              maxLines: _expanded ? null : 3,
              overflow: _expanded ? null : TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
