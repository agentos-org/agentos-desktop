import 'package:agentos_runtime/kernel.dart';
import 'package:agentos_runtime/agentos_runtime.dart';

/// Desktop-specific kernel memory debug service entry point
extension GatewayHostDesktop on GatewayHost {
  KernelMemoryDebugService? get kernelMemoryDebugService {
    final ks = kernelService;
    if (ks == null) {
      return null;
    }
    return KernelMemoryDebugService(kernelService: ks);
  }
}

const String memorySummaryType = 'MEMORY_SUMMARY';

class MemoryRecord {
  final String? id;
  final String type;
  final String? scope;
  final Map<String, dynamic>? data;
  final DateTime timestamp;
  final String? jobId;
  final String? userId;
  final String? sessionId;

  const MemoryRecord({
    required this.id,
    required this.type,
    required this.scope,
    required this.data,
    required this.timestamp,
    this.jobId,
    this.userId,
    this.sessionId,
  });
}

class MemoryRecordListItem {
  final String id;
  final String text;
  final DateTime timestamp;

  const MemoryRecordListItem({
    required this.id,
    required this.text,
    required this.timestamp,
  });
}

class PreferenceSignal {
  final String text;
  final DateTime timestamp;
  final Map<String, dynamic>? metadata;
  final String userId;

  const PreferenceSignal({
    required this.text,
    required this.timestamp,
    required this.userId,
    this.metadata,
  });
}

class PreferenceListItem {
  final String key;
  final String text;

  const PreferenceListItem({required this.key, required this.text});
}

class PreferenceSnapshot {
  final Map<String, dynamic>? preferences;

  const PreferenceSnapshot({this.preferences});
}

class KernelMemoryDebugService {
  static const String _defaultUserId = 'default';

  final KernelService _kernelService;

  const KernelMemoryDebugService({required KernelService kernelService})
    : _kernelService = kernelService;

  KernelAdminService get _admin => _kernelService.admin;

  bool get debugMemorySummarizerAvailable => true;

  bool get debugPreferenceAggregatorAvailable => false;

  Future<List<MemoryRecordListItem>> listMemoryRecords({
    int pageNum = 0,
    int pageSize = 50,
  }) async {
    final offset = pageNum < 0 ? 0 : pageNum * pageSize;
    final summaries = await _admin.listMemorySummaries(
      offset: offset,
      limit: pageSize,
    );
    return summaries
        .map(
          (summary) => MemoryRecordListItem(
            id: summary.id,
            text: summary.text,
            timestamp: summary.updatedAt,
          ),
        )
        .toList(growable: false);
  }

  Future<List<MemoryRecord>> listAllMemoryRecords({
    String? type,
    int offset = 0,
    int limit = 50,
    bool descending = false,
  }) async {
    final normalizedType = type?.trim();
    const summaryTypes = {memorySummaryType};

    final records = <MemoryRecord>[];
    if (normalizedType == null || !summaryTypes.contains(normalizedType)) {
      final items = await _admin.listMemoryItems(
        type: normalizedType,
        offset: 0,
        limit: 0,
        descending: descending,
      );
      records.addAll(items.map(_memoryRecordFromItem));
    }

    if (normalizedType == null || summaryTypes.contains(normalizedType)) {
      final summaries = await _admin.listMemorySummaries(offset: 0, limit: 0);
      records.addAll(
        summaries
            .map(_memoryRecordFromSummary)
            .where(
              (record) =>
                  normalizedType == null || record.type == normalizedType,
            ),
      );
    }

    records.sort(
      (a, b) => descending
          ? b.timestamp.compareTo(a.timestamp)
          : a.timestamp.compareTo(b.timestamp),
    );
    if (offset >= records.length) {
      return const [];
    }
    final sliced = records.skip(offset);
    if (limit <= 0) {
      return sliced.toList(growable: false);
    }
    return sliced.take(limit).toList(growable: false);
  }

  Future<List<MemoryRecord>> listRawMemoryRecords({
    String? type,
    int offset = 0,
    int limit = 50,
    bool descending = false,
  }) async {
    final items = await _admin.listMemoryItems(
      type: type?.trim(),
      offset: offset,
      limit: limit,
      descending: descending,
    );
    return items.map(_memoryRecordFromItem).toList(growable: false);
  }

  Future<List<PreferenceSignal>> listPreferenceSignals() async {
    return const [];
  }

  Future<List<PreferenceListItem>> listPreferenceItems() async {
    final items = await _admin.listPreferences(
      userId: _defaultUserId,
      offset: 0,
      limit: 0,
    );
    return items
        .map((item) => PreferenceListItem(key: item.id, text: item.text))
        .toList(growable: false);
  }

  Future<List<String>> listMemoryScopes() async {
    final items = await _admin.listMemoryItems(
      offset: 0,
      limit: 0,
      descending: true,
    );
    final seen = <String>{};
    final scopes = <String>[];
    for (final item in items) {
      final scope = item.sourceId.trim();
      if (scope.isEmpty || !seen.add(scope)) {
        continue;
      }
      scopes.add(scope);
    }
    return scopes;
  }

  Future<PreferenceSnapshot?> getPreferenceSnapshot() async {
    final items = await listPreferenceItems();
    return PreferenceSnapshot(
      preferences: {
        'items': items
            .map((item) => {'id': item.key, 'text': item.text})
            .toList(growable: false),
      },
    );
  }

  Future<MemorySummarizationTriggerResult> triggerMemorySummarization() {
    return _admin.triggerMemorySummarization();
  }

  Future<PreferenceExtractionTriggerResult> triggerPreferenceExtraction() {
    return _admin.triggerPreferenceExtraction();
  }

  Future<void> deleteAllRawMemoryRecords() async {
    final items = await _admin.listMemoryItems(offset: 0, limit: 0);
    for (final item in items) {
      await _admin.deleteMemoryItem(item.id);
    }
  }

  Future<void> deleteAllMemorySummaries() async {
    final summaries = await _admin.listMemorySummaries(offset: 0, limit: 0);
    for (final summary in summaries) {
      await _admin.deleteMemorySummary(summary.id);
    }
  }

  Future<void> clearPreferences() {
    return _admin.clearPreferences(userId: _defaultUserId);
  }

  Future<void> deleteMemoryRecord(String id) async {
    final items = await _admin.listMemoryItems(offset: 0, limit: 0);
    if (items.any((item) => item.id == id)) {
      await _admin.deleteMemoryItem(id);
      return;
    }
    final summaries = await _admin.listMemorySummaries(offset: 0, limit: 0);
    if (summaries.any((summary) => summary.id == id)) {
      await _admin.deleteMemorySummary(id);
    }
  }

  Future<void> deletePreferenceKey(String key) {
    return _admin.deletePreference(key, userId: _defaultUserId);
  }

  MemoryRecord _memoryRecordFromItem(MemoryItem item) {
    return MemoryRecord(
      id: item.id,
      type: item.type,
      scope: item.sourceId.isEmpty ? null : item.sourceId,
      data: {
        'id': item.id,
        'type': item.type,
        'sourceId': item.sourceId,
        'content': item.content,
        'timestamp': item.timestamp.toIso8601String(),
      },
      timestamp: item.timestamp,
      userId: _defaultUserId,
      sessionId: item.sourceId.isEmpty ? null : item.sourceId,
    );
  }

  MemoryRecord _memoryRecordFromSummary(MemorySummary summary) {
    return MemoryRecord(
      id: summary.id,
      type: memorySummaryType,
      scope: summary.sourceIds.isEmpty
          ? summary.bucket.name
          : summary.sourceIds.first,
      data: {
        'id': summary.id,
        'bucket': summary.bucket.name,
        'text': summary.text,
        'sourceIds': summary.sourceIds,
        'sourceStartAt': summary.sourceStartAt.toIso8601String(),
        'sourceEndAt': summary.sourceEndAt.toIso8601String(),
        'updatedAt': summary.updatedAt.toIso8601String(),
      },
      timestamp: summary.updatedAt,
      userId: _defaultUserId,
    );
  }
}
