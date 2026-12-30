import 'package:agentos_updater/agentos_updater.dart' as updater;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/constants/app_constants.dart';
import 'app_update_service.dart';

bool _dialogOpen = false;

/// Open the app update dialog
///
/// The dialog switches content with the update state machine: new version found -> downloading -> verifying -> ready -> installing.
/// Repeated calls do not stack multiple dialogs.
///
/// Returns whether the dialog is already shown (including one opened earlier); returns false when the UI is not ready yet (no usable context),
/// and the caller decides from it whether to record "already prompted".
bool showAppUpdateDialog() {
  if (_dialogOpen) return true;
  if (Get.context == null) return false;
  _dialogOpen = true;
  Get.dialog<void>(
    const _UpdateDialog(),
    barrierDismissible: false,
  ).whenComplete(() => _dialogOpen = false);
  return true;
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog();

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final AppUpdateService _service = AppUpdateService.instance;
  bool _closing = false;

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  /// Closes automatically when the state machine returns to a state with no new version (for example it was skipped)
  void _closeLater() {
    if (_closing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _close());
  }

  Future<void> _openReleaseNotes(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Obx(() {
      final status = _service.updateStatus.value;
      final info = _service.updateInfo.value;
      final progress = _service.progress.value;
      final errorCode = _service.updateErrorCode.value;
      final errorDetail = _service.updateError.value;

      final noUpdate =
          info == null &&
          status != updater.UpdateStatus.error &&
          status != updater.UpdateStatus.checking;
      if (noUpdate) {
        _closeLater();
        return const SizedBox.shrink();
      }

      final titleColor = isDark ? Colors.white : const Color(0xFF1D1D1F);
      final subtitleColor = isDark ? Colors.white70 : Colors.grey.shade600;

      return AlertDialog(
        backgroundColor: isDark ? const Color(0xFF2C2C2E) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(
              status == updater.UpdateStatus.error
                  ? Icons.error_outline
                  : Icons.system_update_alt,
              color: status == updater.UpdateStatus.error
                  ? const Color(0xFFFF3B30)
                  : const Color(0xFF007AFF),
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _titleFor(status),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _buildContent(
                status: status,
                info: info,
                progress: progress,
                errorCode: errorCode,
                errorDetail: errorDetail,
                titleColor: titleColor,
                subtitleColor: subtitleColor,
                isDark: isDark,
              ),
            ),
          ),
        ),
        actions: _buildActions(status, info, isDark),
      );
    });
  }

  String _titleFor(updater.UpdateStatus status) {
    switch (status) {
      case updater.UpdateStatus.checking:
        return 'checkingForUpdates'.tr;
      case updater.UpdateStatus.downloading:
        return 'updateDownloading'.tr;
      case updater.UpdateStatus.preparing:
        return 'updatePreparing'.tr;
      case updater.UpdateStatus.downloaded:
        return 'updateReady'.tr;
      case updater.UpdateStatus.installing:
        return 'updateInstalling'.tr;
      case updater.UpdateStatus.error:
        return 'updateDialogErrorTitle'.tr;
      default:
        return 'updateAvailable'.tr;
    }
  }

  List<Widget> _buildContent({
    required updater.UpdateStatus status,
    required updater.UpdateInfo? info,
    required updater.UpdateProgress? progress,
    required updater.UpdateErrorCode? errorCode,
    required String? errorDetail,
    required Color titleColor,
    required Color subtitleColor,
    required bool isDark,
  }) {
    final widgets = <Widget>[];

    if (info != null) {
      widgets.add(
        Text(
          'updateDialogVersionLine'.trParams({
            'new': info.displayVersion,
            'current': AppConstants.appVersion,
          }),
          style: TextStyle(fontSize: 14, color: titleColor, height: 1.5),
        ),
      );
      if (info.length > 0) {
        widgets.add(const SizedBox(height: 4));
        widgets.add(
          Text(
            'updateDialogSize'.trParams({'size': _formatBytes(info.length)}),
            style: TextStyle(fontSize: 12, color: subtitleColor),
          ),
        );
      }
      if (info.isCritical) {
        widgets.add(const SizedBox(height: 8));
        widgets.add(
          Text(
            'updateCritical'.tr,
            style: const TextStyle(fontSize: 12, color: Color(0xFFFF9500)),
          ),
        );
      }
    }

    final showNotes =
        status == updater.UpdateStatus.available ||
        status == updater.UpdateStatus.downloaded;
    if (showNotes && info != null) {
      final notes = _plainText(info.descriptionHtml);
      if (notes.isNotEmpty) {
        widgets.add(const SizedBox(height: 12));
        widgets.add(
          Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 180),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF1C1C1E)
                  : const Color(0xFFF2F2F7),
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              child: Text(
                notes,
                style: TextStyle(
                  fontSize: 13,
                  color: titleColor,
                  height: 1.5,
                ),
              ),
            ),
          ),
        );
      }
      final url = info.releaseNotesUrl;
      if (url != null && url.isNotEmpty) {
        widgets.add(const SizedBox(height: 4));
        widgets.add(
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _openReleaseNotes(url),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'updateViewReleaseNotes'.tr,
                style: const TextStyle(fontSize: 13, color: Color(0xFF007AFF)),
              ),
            ),
          ),
        );
      }
    }

    switch (status) {
      case updater.UpdateStatus.checking:
        widgets.add(const LinearProgressIndicator(minHeight: 3));
      case updater.UpdateStatus.downloading:
        widgets.add(const SizedBox(height: 14));
        widgets.add(
          LinearProgressIndicator(value: progress?.fraction, minHeight: 4),
        );
        if (progress != null) {
          widgets.add(const SizedBox(height: 6));
          widgets.add(
            Text(_progressText(progress),
                style: TextStyle(fontSize: 12, color: subtitleColor)),
          );
        }
      case updater.UpdateStatus.preparing:
      case updater.UpdateStatus.installing:
        widgets.add(const SizedBox(height: 14));
        widgets.add(const LinearProgressIndicator(minHeight: 4));
      case updater.UpdateStatus.downloaded:
        widgets.add(const SizedBox(height: 12));
        widgets.add(
          Text(
            'installUpdateMessage'.tr,
            style: TextStyle(fontSize: 13, color: subtitleColor),
          ),
        );
      case updater.UpdateStatus.error:
        widgets.add(const SizedBox(height: 12));
        widgets.add(
          Text(
            AppUpdateService.errorText(errorCode),
            style: const TextStyle(fontSize: 13, color: Color(0xFFFF3B30)),
          ),
        );
        if (errorDetail != null && errorDetail.isNotEmpty) {
          widgets.add(const SizedBox(height: 6));
          widgets.add(
            SelectableText(
              errorDetail,
              style: TextStyle(fontSize: 11, color: subtitleColor),
            ),
          );
        }
      default:
        break;
    }
    return widgets;
  }

  List<Widget> _buildActions(
    updater.UpdateStatus status,
    updater.UpdateInfo? info,
    bool isDark,
  ) {
    final muted = isDark ? Colors.white70 : Colors.grey.shade600;
    const primary = Color(0xFF007AFF);

    Widget secondary(String key, VoidCallback onPressed) => TextButton(
      onPressed: onPressed,
      child: Text(key.tr, style: TextStyle(color: muted)),
    );
    Widget primaryBtn(String key, VoidCallback onPressed) => TextButton(
      onPressed: onPressed,
      child: Text(
        key.tr,
        style: const TextStyle(color: primary, fontWeight: FontWeight.w600),
      ),
    );

    switch (status) {
      case updater.UpdateStatus.available:
        return [
          secondary('updateSkipVersionBtn', () async {
            await _service.skipVersion();
            _close();
          }),
          secondary('updateRemindLater', _close),
          primaryBtn('updateDownloadBtn', _service.downloadUpdate),
        ];
      case updater.UpdateStatus.downloading:
        return [
          secondary('updateRemindLater', _close),
          secondary('updateCancelDownload', _service.cancelDownload),
        ];
      case updater.UpdateStatus.preparing:
        return [secondary('updateRemindLater', _close)];
      case updater.UpdateStatus.downloaded:
        return [
          secondary('installUpdateCancel', _close),
          primaryBtn('installUpdateConfirm', _service.installUpdate),
        ];
      case updater.UpdateStatus.installing:
        return const [];
      case updater.UpdateStatus.error:
        return [
          secondary('updateClose', _close),
          primaryBtn('updateRetry', () {
            if (info != null) {
              _service.downloadUpdate();
            } else {
              _close();
              _service.checkForUpdates();
            }
          }),
        ];
      default:
        return [secondary('updateClose', _close)];
    }
  }

  /// Convert the HTML in the appcast `<description>` to readable plain text
  static String _plainText(String? html) {
    if (html == null || html.trim().isEmpty) return '';
    var text = html
        .replaceAll(RegExp(r'<\s*br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</\s*(p|div|h[1-6]|li|ul|ol)\s*>',
            caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<\s*li[^>]*>', caseSensitive: false), '• ')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  static String _progressText(updater.UpdateProgress p) {
    final received = _formatBytes(p.receivedBytes);
    final total = p.totalBytes > 0 ? ' / ${_formatBytes(p.totalBytes)}' : '';
    final speed = p.bytesPerSecond > 0
        ? ' · ${_formatBytes(p.bytesPerSecond.round())}/s'
        : '';
    final percent = p.fraction == null
        ? ''
        : ' (${(p.fraction! * 100).toStringAsFixed(0)}%)';
    return '$received$total$percent$speed';
  }

  static String _formatBytes(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}
