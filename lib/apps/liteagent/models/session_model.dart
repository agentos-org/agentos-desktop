// Session data model
import 'package:get/get.dart';

/// Session information
class SessionInfo {
  final String sessionId;
  final String? agentId;
  final DateTime createTime;
  final String? topic;

  SessionInfo({
    required this.sessionId,
    this.agentId,
    required this.createTime,
    this.topic,
  });

  factory SessionInfo.fromJson(Map<String, dynamic> json) {
    return SessionInfo(
      sessionId: json['sessionId'] as String? ?? '',
      agentId: json['agentId'] as String?,
      createTime: json['createTime'] != null
          ? DateTime.parse(json['createTime'] as String)
          : DateTime.now(),
      topic: json['topic'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
        if (agentId != null) 'agentId': agentId,
        'createTime': createTime.toIso8601String(),
        if (topic != null) 'topic': topic,
      };

  String get displayTitle => topic?.isNotEmpty == true ? topic! : 'chatWithId'.trParams({'id': sessionId});

  /// Format the creation time
  String get formattedCreateTime {
    final now = DateTime.now();
    final diff = now.difference(createTime);

    if (diff.inDays > 0) {
      if (diff.inDays == 1) {
        return '${'yesterday'.tr} ${_formatTime(createTime)}';
      } else if (diff.inDays < 7) {
        return 'daysAgo'.trParams({'count': '${diff.inDays}'});
      } else {
        return '${createTime.month}/${createTime.day} ${_formatTime(createTime)}';
      }
    } else if (diff.inHours > 0) {
      return 'hoursAgo'.trParams({'count': '${diff.inHours}'});
    } else if (diff.inMinutes > 0) {
      return 'minutesAgo'.trParams({'count': '${diff.inMinutes}'});
    } else {
      return 'justNow'.tr;
    }
  }

  String _formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
}

/// Session DTO (simplified, contains only sessionId)
class SessionDto {
  final String sessionId;

  SessionDto({required this.sessionId});

  factory SessionDto.fromJson(Map<String, dynamic> json) {
    return SessionDto(
      sessionId: json['sessionId'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'sessionId': sessionId,
      };
}
