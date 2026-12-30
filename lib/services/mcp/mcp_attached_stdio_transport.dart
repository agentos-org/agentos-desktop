import 'dart:async';
import 'dart:typed_data';

import 'package:mcp_dart/mcp_dart.dart';
import 'package:mcp_dart/src/shared/stdio.dart' as mcp_stdio;

import 'mcp_probe_child.dart';

/// Stdio transport over a pre-launched probe child (Windows Job / cmd.exe).
class McpAttachedStdioTransport implements Transport {
  McpAttachedStdioTransport(this._child);

  final McpProbeChild _child;
  final mcp_stdio.ReadBuffer _readBuffer = mcp_stdio.ReadBuffer();
  bool _started = false;
  bool _closing = false;
  StreamSubscription<List<int>>? _stdoutSub;
  Future<void> _writeQueue = Future.value();

  @override
  void Function()? onclose;

  @override
  void Function(Error error)? onerror;

  @override
  void Function(JsonRpcMessage message)? onmessage;

  @override
  String? get sessionId => null;

  @override
  Future<void> start() async {
    if (_started) {
      throw StateError('McpAttachedStdioTransport already started');
    }
    if (_closing) {
      throw StateError('McpAttachedStdioTransport is closing');
    }
    _started = true;
    _stdoutSub = _child.stdoutStream.listen(
      _onStdoutData,
      onError: (Object error, StackTrace stackTrace) {
        onerror?.call(StateError('$error\n$stackTrace'));
      },
      onDone: () {
        if (!_closing) onclose?.call();
      },
      cancelOnError: false,
    );
  }

  void _onStdoutData(List<int> chunk) {
    if (_closing || !_started) return;
    try {
      final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      _readBuffer.append(bytes);
      while (true) {
        final message = _readBuffer.readMessage();
        if (message == null) break;
        onmessage?.call(message);
      }
    } catch (error, stackTrace) {
      onerror?.call(StateError('$error\n$stackTrace'));
    }
  }

  @override
  Future<void> send(JsonRpcMessage message, {int? relatedRequestId}) async {
    if (!_started || _closing) {
      throw StateError('Cannot send: transport is not running');
    }
    final wire = mcp_stdio.serializeMessage(message);
    final line = Uint8List.fromList('$wire\n'.codeUnits);
    final completer = Completer<void>();
    final previous = _writeQueue;
    _writeQueue = completer.future;
    await previous;
    if (!_started || _closing) {
      completer.complete();
      throw StateError('Cannot send: transport is not running');
    }
    _child.writeToStdin(line);
    completer.complete();
  }

  @override
  Future<void> close() async {
    if (_closing && !_started) return;
    _closing = true;
    _started = false;
    await _stdoutSub?.cancel();
    _stdoutSub = null;
    await _child.dispose();
    onclose?.call();
  }
}