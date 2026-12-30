/// Hard-coded product identity for AgentOS Desktop (community).
///
/// A downstream build that needs different values can replace this file or use build-time defines.

/// Product name shown in the window title.
const String productDisplayName = 'AgentOS Desktop';

/// Base URL of the update feed. `null` means the community default.
const String? editionUpdateServerBase = null;

/// Root URL of the Agent Store catalog API for release builds. `null` means the community default.
const String? editionCatalogApiBaseUrlRelease = null;

/// Root URL of the Agent Store catalog API for debug builds. `null` means the community default.
const String? editionCatalogApiBaseUrlDebug = null;
