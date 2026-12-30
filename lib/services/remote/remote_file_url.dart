import 'package:agentos_auth/agentos_auth.dart';

const _filesDownloadPath = '/api/v1/files/download';

/// When displaying, join the server file path into a download URL without modifying the original data.
String? resolveRemoteFileUrl(String? serverAddress, String? filePath) {
  final raw = filePath?.trim();
  if (raw == null || raw.isEmpty) return null;

  final lower = raw.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return raw;
  }

  final base = serverAddress?.trim();
  if (base == null || base.isEmpty) return null;

  final apiBase = serverApiBase(base);
  return '$apiBase$_filesDownloadPath'
      '?filePath=${Uri.encodeComponent(raw)}';
}
