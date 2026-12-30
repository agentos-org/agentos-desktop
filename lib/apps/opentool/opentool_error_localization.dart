import 'package:get/get.dart';

import '../../services/opentool/opentool_daemon_facade.dart';

const Map<String, String> _openToolErrorKeys = {
  'DAEMON_UNAVAILABLE': 'opentoolErrorDaemonUnavailable',
  'DAEMON_VERSION_MISMATCH': 'opentoolErrorDaemonIncompatible',
  'CAPABILITY_REQUIRED': 'opentoolErrorDaemonIncompatible',
  'HOST_AUTH_REQUIRED': 'opentoolErrorDaemonAuth',
  'INVALID_REQUEST': 'opentoolErrorInvalidRequest',
  'INVALID_REFERENCE': 'opentoolErrorInvalidRequest',
  'INVALID_TOOL_REFERENCE': 'opentoolErrorInvalidRequest',
  'SERVER_NOT_FOUND': 'opentoolErrorServerNotFound',
  'TOOL_NOT_FOUND': 'opentoolErrorToolNotFound',
  'TOOL_NOT_STARTABLE': 'opentoolErrorToolNotStartable',
  'TOOL_START_FAILED': 'opentoolErrorToolStartFailed',
  'TOOL_NOT_READY': 'opentoolErrorToolNotReady',
  'TOOL_STOP_TIMEOUT': 'opentoolErrorToolStopTimeout',
  'TOOL_DELETE_LOCKED': 'opentoolErrorToolDeleteLocked',
  'TOOL_DELETE_FAILED': 'opentoolErrorToolDeleteFailed',
  'TOOL_RESTART_CONFLICT': 'opentoolErrorToolPortInUse',
  'TOOL_ENDPOINT_CONFLICT': 'opentoolErrorToolPortInUse',
  'SERVER_PROTECTED': 'systemServerCannotDelete',
  'SERVER_IN_USE': 'serverInUse',
  'MATERIALIZATION_FAILED': 'materializationFailed',
  'PLATFORM_MISMATCH': 'serverImportPlatformMismatch',
  'PLATFORM_NOT_SUPPORTED': 'serverImportPlatformMismatch',
  'SYSTEM_MISMATCH': 'serverImportPlatformMismatch',
  'ARTIFACT_DOWNLOAD_FAILED': 'artifactDownloadFailed',
  'ARTIFACT_SIZE_MISMATCH': 'artifactVerificationFailed',
  'ARTIFACT_DIGEST_MISMATCH': 'artifactVerificationFailed',
  'ARTIFACT_INVALID': 'artifactVerificationFailed',
  'ARTIFACT_STORAGE_UNAVAILABLE': 'legacyArtifactUnavailable',
  'ARTIFACT_SOURCE_CONFLICT': 'opentoolErrorArtifactConflict',
  'HUB_UNAVAILABLE': 'opentoolErrorHubUnavailable',
  'HUB_INVALID_RESPONSE': 'opentoolErrorHubResponse',
  'PULL_IN_PROGRESS': 'opentoolErrorPullInProgress',
  'PULL_INCOMPLETE': 'opentoolErrorPullFailed',
  'PULL_FAILED': 'opentoolErrorPullFailed',
  'PULL_CANCELLED': 'pullStageCancelled',
  'INSTALL_CANCELLED': 'pullStageCancelled',
  'TOOL_VERSION_DEPRECATED': 'deprecatedUnavailable',
  'TOOL_VERSION_YANKED': 'yankedUnavailable',
  'TOOL_VERSION_UNAVAILABLE': 'versionUnavailable',
  'TOOL_VERSION_NOT_FOUND': 'versionUnavailable',
  'DISK_WRITE_FAILED': 'opentoolErrorStorage',
  'INSUFFICIENT_STORAGE': 'opentoolErrorStorage',
  'BUILD_COMMAND_FAILED': 'opentoolErrorBuildFailed',
  'REGISTER_FAILED': 'opentoolErrorRegisterFailed',
  'DAEMON_HTTP_ERROR': 'opentoolOperationFailed',
  'DAEMON_API_ERROR': 'opentoolOperationFailed',
  'INTERNAL_ERROR': 'opentoolOperationFailed',
  'OPENTOOL_OPERATION_FAILED': 'opentoolOperationFailed',
  'NPX_NOT_FOUND': 'skillInstallNodeMissing',
  'NPX_TIMEOUT': 'skillInstallTimeout',
  'NPX_FAILED': 'skillInstallFailedGeneric',
  'NPX_INVALID_ARGV': 'skillInstallFailedGeneric',
};

String localizedOpenToolError(
  OpenToolOperationError? error, {
  String fallbackKey = 'opentoolOperationFailed',
}) => localizedOpenToolErrorCode(error?.code, fallbackKey: fallbackKey);

String localizedOpenToolErrorCode(
  String? code, {
  String fallbackKey = 'opentoolOperationFailed',
}) {
  final key = code == null ? null : _openToolErrorKeys[code];
  return (key ?? fallbackKey).tr;
}
