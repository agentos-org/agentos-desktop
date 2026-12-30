import 'package:flutter/material.dart';

import '../../../services/remote/remote_file_url.dart';
import 'settings_card.dart';

/// Circular user avatar. The download URL is assembled at display time from the server address;
/// the stored avatar path is never modified. Falls back to a default person icon.
class AccountAvatar extends StatelessWidget {
  final String? avatarPath;
  final String? serverAddress;
  final String? accessToken;
  final double size;

  const AccountAvatar({
    super.key,
    required this.avatarPath,
    required this.serverAddress,
    required this.accessToken,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    final url = resolveRemoteFileUrl(serverAddress, avatarPath);
    if (url == null || url.isEmpty) return _fallback();

    final token = accessToken;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        headers: token != null && token.isNotEmpty
            ? {'Authorization': 'Bearer $token'}
            : null,
        errorBuilder: (context, error, stackTrace) => _fallback(),
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return Container(
            width: size,
            height: size,
            color: SettingsPalette.blue.withValues(alpha: 0.1),
            child: const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _fallback() {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: SettingsPalette.blue,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.person, color: Colors.white, size: size * 0.5),
    );
  }
}
