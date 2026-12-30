import 'package:opentool_daemon/opentool_daemon_client.dart';

extension OpenToolServerDtoDesktop on OpenToolServerDto {
  String get displayName => '$namespace/$name:$version';
  bool get isBuiltin => source?.kind == 'builtin';
  bool get isProtected => policy?.protected ?? false;
  bool get canRun => capabilities?.canRun ?? false;
  bool get canRemove => capabilities?.canRemove ?? false;
  bool get isAvailable => state == null || state == 'available';
  bool get canRunNow => canRun && isAvailable;
  String get platformLabel {
    final value = platform;
    return value == null ? '-' : '${value.os}/${value.arch}/${value.abi}';
  }
}

extension ToolDtoDesktop on ToolDto {
  bool get isRunning => status == 'running';
  bool get isBroken => contentState == 'broken';
  bool get isUpdatePending => contentState == 'updatePending';
  String get endpoint => isRunning ? 'http://$host:$port' : '-';
  String? get serverDisplayName {
    final value = server;
    return value == null
        ? null
        : '${value.namespace}/${value.name}:${value.version}';
  }
}
