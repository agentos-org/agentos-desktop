import 'package:agentos_auth/agentos_auth.dart';

/// The base URL to show for a benefit card's model API.
///
/// The server builds it from its configured public address, and sends only the relative path
/// (`/agentos-server`) when that address is not configured, which is useless on the desktop. In
/// that case the address of the server the user is logged in to is used instead; it yields the
/// same value the server would have built (`<address>/agentos-server`).
///
/// Returns null when the server sent no base URL, or when it sent a relative path and there is no
/// server address to resolve it against, so callers hide the row instead of showing a broken value.
String? resolveBenefitCardBaseUrl(String? baseUrl, String? serverAddress) {
  final raw = baseUrl?.trim() ?? '';
  if (raw.isEmpty) return null;

  final uri = Uri.tryParse(raw);
  final isAbsolute =
      uri != null &&
      uri.host.isNotEmpty &&
      (uri.scheme == 'http' || uri.scheme == 'https');
  if (isAbsolute) return raw;

  final server = serverAddress == null ? '' : trimServerAddress(serverAddress);
  if (server.isEmpty) return null;
  return serverApiBase(server);
}
