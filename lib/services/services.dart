/// AgentOS Desktop Services
/// 
/// Export all service modules uniformly, convenient for external reference
library services;

// Services migrated to agentos_runtime (model management, daemon services, system information, etc.)
export 'package:agentos_runtime/agentos_runtime.dart';

// Registration service
export 'registry/registry.dart';

// System services
export 'system/tray_service.dart';
export 'system/installed_app_service.dart';
export 'system/bundled_app_service.dart';
export 'system/notification_service.dart';

// App updates
export 'update/app_update_service.dart';
export 'update/update_config.dart';

// Remote API service
export 'remote/remote_api_service.dart';
export 'remote/model/base_response.dart';
export 'remote/model/account.dart';
export 'remote/interceptors/log_interceptor.dart';
export 'remote/interceptors/error_interceptor.dart';
