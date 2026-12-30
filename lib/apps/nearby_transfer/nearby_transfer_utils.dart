import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'nearby_transfer_models.dart';

/// Return the corresponding icon by file extension
IconData fileIcon(String name) {
  final ext = p.extension(name).toLowerCase();
  switch (ext) {
    case '.jpg':
    case '.jpeg':
    case '.png':
    case '.gif':
    case '.webp':
    case '.bmp':
      return Icons.image_outlined;
    case '.mp4':
    case '.mov':
    case '.avi':
    case '.mkv':
      return Icons.videocam_outlined;
    case '.mp3':
    case '.wav':
    case '.flac':
    case '.aac':
      return Icons.audio_file_outlined;
    case '.pdf':
      return Icons.picture_as_pdf_outlined;
    case '.zip':
    case '.tar':
    case '.gz':
    case '.7z':
    case '.rar':
      return Icons.archive_outlined;
    case '.txt':
    case '.md':
    case '.log':
      return Icons.text_snippet_outlined;
    default:
      return Icons.insert_drive_file_outlined;
  }
}

/// Format the file size
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Format the history time
String formatHistoryTime(DateTime dt) {
  final now = DateTime.now();
  final diff = now.difference(dt);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.month}/${dt.day} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
}

/// Unified card panel decoration
BoxDecoration panelDecoration(bool isDark) {
  return BoxDecoration(
    color: isDark ? const Color(0xFF2C2C2E) : Colors.white,
    borderRadius: BorderRadius.circular(14),
    boxShadow: [
      BoxShadow(
        color: isDark
            ? Colors.black.withValues(alpha: 0.3)
            : Colors.black.withValues(alpha: 0.04),
        blurRadius: 12,
        offset: const Offset(0, 4),
      ),
    ],
  );
}

/// Small action button
Widget buildSmallButton({
  required String label,
  required IconData icon,
  required Color color,
  required VoidCallback onTap,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(6),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(
                  fontSize: 12,
                  color: color,
                  fontWeight: FontWeight.w500)),
        ],
      ),
    ),
  );
}

/// Build the device avatar
///
/// As long as the device has a host and port (i.e. the device is online), always try to load the avatar through peerAvatarUrl,
/// even if avatarUrl was null at construction. PeerAvatarImage has a negative cache mechanism internally and will not request repeatedly.
Widget buildAvatar(ScanResult result, {required double size, required bool isDark}) {
  final canLoadAvatar = result.host.isNotEmpty && result.port > 0;
  final defaultIcon = buildDefaultAvatarIcon(size: size, isDark: isDark);

  return buildAvatarFrame(
    size: size,
    isDark: isDark,
    child: canLoadAvatar
        ? ClipOval(child: PeerAvatarImage(
            peerAvatarUrl: result.peerAvatarUrl,
            size: size,
            fallback: defaultIcon,
          ))
        : defaultIcon,
  );
}

/// Default device avatar icon (placeholder when there is no avatar)
Widget buildDefaultAvatarIcon({required double size, required bool isDark}) {
  return Icon(
    Icons.computer,
    size: size * 0.43,
    color: isDark ? Colors.white70 : const Color(0xFF007AFF),
  );
}

/// Circular frame of the device avatar (background + border), shared by nearby devices and this device's avatar
Widget buildAvatarFrame({
  required double size,
  required bool isDark,
  required Widget child,
}) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isDark
          ? Colors.white.withValues(alpha: 0.1)
          : const Color(0xFF007AFF).withValues(alpha: 0.08),
      border: Border.all(
        color: isDark
            ? Colors.white.withValues(alpha: 0.15)
            : const Color(0xFF007AFF).withValues(alpha: 0.2),
        width: 1.5,
      ),
    ),
    child: child,
  );
}

/// Middle-ellipsis text Widget (mimics .byTruncatingMiddle of iOS UILabel)
///
/// When the text width exceeds the available space, it keeps the beginning and end and shows "..." in the middle,
/// implemented through Row (Flexible + fixed tail), consistent with the iOS UIKit behavior.
Widget buildMiddleEllipsisText(
  String text, {
  required TextStyle style,
  TextAlign textAlign = TextAlign.center,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final maxWidth = constraints.maxWidth;

      if (maxWidth.isInfinite || text.length <= 3) {
        return Text(
          text,
          style: style,
          textAlign: textAlign,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      }

      final textDirection = Directionality.of(context);
      final textScaler = MediaQuery.textScalerOf(context);

      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final fits = painter.width <= maxWidth;
      painter.dispose();

      if (fits) {
        return Text(text, style: style, textAlign: textAlign, maxLines: 1);
      }

      final tailLen = (text.length * 0.382).ceil().clamp(1, text.length - 2);
      final head = text.substring(0, text.length - tailLen);
      final tail = text.substring(text.length - tailLen);

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              head,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: style,
            ),
          ),
          Text(
            tail,
            maxLines: 1,
            softWrap: false,
            style: style,
          ),
        ],
      );
    },
  );
}

/// Button to select files/folders
Widget buildPickerButton({
  required String label,
  required IconData icon,
  required Color color,
  required bool isDark,
  required VoidCallback onTap,
}) {
  return InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(8),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: color)),
        ],
      ),
    ),
  );
}
