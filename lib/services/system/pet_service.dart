import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:window_manager/window_manager.dart';

import '../../apps/_framework/app_info.dart';
import '../../shared/logging/app_logger.dart';
import 'bundled_app_service.dart';
import 'system_prefs_service.dart';

/// Kind of a [PetMenuEntry].
enum PetMenuKind { item, submenu, separator }

/// One entry of the desktop pet menu, as published by the pet process.
///
/// The pet owns its menu (labels, ids, check states), Desktop only renders it inside the tray
/// "桌宠" submenu and sends the clicked [id] back.
class PetMenuEntry {
  const PetMenuEntry({
    required this.kind,
    this.id = '',
    this.zh = '',
    this.en = '',
    this.checked,
    this.enabled = true,
    this.items = const [],
  });

  final PetMenuKind kind;

  /// Command id sent back to the pet when the entry is clicked.
  final String id;
  final String zh;
  final String en;

  /// Non-null for check items.
  final bool? checked;
  final bool enabled;

  /// Children of a [PetMenuKind.submenu].
  final List<PetMenuEntry> items;

  /// Tray labels are Chinese, like the rest of the tray menu.
  String get label => zh.isNotEmpty ? zh : en;

  /// Parse one JSON entry; returns null for unknown or malformed entries.
  static PetMenuEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    switch (json['kind']) {
      case 'separator':
        return const PetMenuEntry(kind: PetMenuKind.separator);
      case 'submenu':
        return PetMenuEntry(
          kind: PetMenuKind.submenu,
          zh: json['zh'] as String? ?? '',
          en: json['en'] as String? ?? '',
          items: parseList(json['items']),
        );
      case 'item':
        final id = json['id'];
        if (id is! String || id.isEmpty) return null;
        return PetMenuEntry(
          kind: PetMenuKind.item,
          id: id,
          zh: json['zh'] as String? ?? '',
          en: json['en'] as String? ?? '',
          checked: json['checked'] as bool?,
          enabled: json['enabled'] as bool? ?? true,
        );
    }
    return null;
  }

  static List<PetMenuEntry> parseList(Object? json) {
    if (json is! List) return const [];
    return json.map(fromJson).whereType<PetMenuEntry>().toList(growable: false);
  }

  /// [entries] without the pet's own show / hide entry (the tray has its own "隐藏"), and without
  /// the separators that would be left dangling at the start or end of the list.
  static List<PetMenuEntry> withoutVisibility(List<PetMenuEntry> entries) {
    final filtered = entries
        .where((e) => !(e.kind == PetMenuKind.item && e.id == 'visibility'))
        .toList();
    while (filtered.isNotEmpty && filtered.first.kind == PetMenuKind.separator) {
      filtered.removeAt(0);
    }
    while (filtered.isNotEmpty && filtered.last.kind == PetMenuKind.separator) {
      filtered.removeLast();
    }
    return filtered;
  }
}

/// Latest menu and visibility state announced by the pet.
class PetMenuSnapshot {
  const PetMenuSnapshot({required this.visible, required this.items});

  final bool visible;
  final List<PetMenuEntry> items;

  /// Prefix of the stdout lines that belong to the pet link protocol.
  static const String linePrefix = 'pet-link:';

  /// Parse one stdout line of the pet. Returns null for lines that are not a menu message.
  static PetMenuSnapshot? parseLine(String line) {
    if (!line.startsWith(linePrefix)) return null;
    try {
      final body = jsonDecode(line.substring(linePrefix.length));
      if (body is! Map || body['type'] != 'menu') return null;
      return PetMenuSnapshot(
        visible: body['visible'] as bool? ?? false,
        items: PetMenuEntry.parseList(body['items']),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Remembers whether the user wants the pet on the desktop.
abstract class PetVisibilityStore {
  /// Defaults to true: the pet is shown after a fresh install.
  bool get wantsVisible;

  Future<void> save(bool visible);
}

/// [PetVisibilityStore] backed by [SystemPrefsService] (Hive).
class _PrefsPetVisibilityStore implements PetVisibilityStore {
  static const String _key = 'pet.visible';

  @override
  bool get wantsVisible => SystemPrefsService.instance.getBool(_key) ?? true;

  @override
  Future<void> save(bool visible) => SystemPrefsService.instance.setBool(_key, visible);
}

/// Frame of the Desktop window in the coordinate space the pet places its own window in:
/// points with a top-left origin on the primary screen on macOS, physical pixels on Windows.
///
/// It is passed to the pet at launch (`--host-frame=x,y,width,height`) so that the pet's first
/// placement does not straddle the edge of the Desktop window. It is ignored once the pet has a
/// saved position.
@immutable
class PetHostFrame {
  const PetHostFrame({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  /// Command line flag understood by the pet.
  static const String flag = '--host-frame';

  final double x;
  final double y;
  final double width;
  final double height;

  /// Convert the result of `WindowManager.getBounds`. The plugin reports points relative to the
  /// primary screen's top-left corner on macOS, which is already the pet's space; on Windows it
  /// divides the physical window rectangle by [devicePixelRatio], so multiplying restores pixels.
  /// Returns null for bounds that cannot describe a window.
  static PetHostFrame? fromWindowBounds(
    Rect bounds, {
    required bool isWindows,
    required double devicePixelRatio,
  }) {
    final scale = isWindows && devicePixelRatio.isFinite && devicePixelRatio > 0
        ? devicePixelRatio
        : 1.0;
    final frame = PetHostFrame(
      x: bounds.left * scale,
      y: bounds.top * scale,
      width: bounds.width * scale,
      height: bounds.height * scale,
    );
    final valid = [frame.x, frame.y, frame.width, frame.height].every((v) => v.isFinite) &&
        frame.width > 0 &&
        frame.height > 0;
    return valid ? frame : null;
  }

  /// The command line argument, e.g. `--host-frame=95.0,78.0,1280.0,800.0`.
  String get argument => '$flag=${_format(x)},${_format(y)},${_format(width)},${_format(height)}';

  static String _format(double value) => value.toStringAsFixed(1);

  @override
  bool operator ==(Object other) =>
      other is PetHostFrame &&
      other.x == x &&
      other.y == y &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);

  @override
  String toString() => 'PetHostFrame($argument)';
}

/// Controls the bundled AgentOS Pet, a system built-in app without Dock / Launchpad icon.
///
/// Desktop starts the pet as a managed child process (`--desktop-link`) and talks to it over
/// stdio with one JSON object per line:
///  * pet -> Desktop: `pet-link:{"type":"menu","visible":bool,"items":[...]}`
///  * Desktop -> pet: `{"type":"command","id":"<menu id>"}` and `{"type":"quit"}`
///
/// The pet decides where to appear. On a first run it takes the bottom-right corner of the screen,
/// and the Desktop window frame ([PetHostFrame]) is passed at launch so it does not land on the
/// window's edge.
///
/// The user's last show / hide choice is persisted ([PetVisibilityStore], shown by default):
/// [restore] starts the pet at launch when it was shown, and starts nothing when it was hidden.
/// Hiding only hides the window, the process stays alive; there is no quit, it ends together with
/// Desktop ([shutdown], or stdin EOF when Desktop dies unexpectedly).
class PetService {
  PetService._() : _store = _PrefsPetVisibilityStore();

  @visibleForTesting
  PetService.withStore(PetVisibilityStore store) : _store = store;

  static final PetService instance = PetService._();
  static final _logger = AppLogger.trayService;

  /// Id of the pet under `systemApps` in `assets/bin/bundled_apps/manifest.json`.
  static const String appId = 'agentos-pet';

  static const String _linkFlag = '--desktop-link';
  static const String _visibilityCommand = 'visibility';
  static const Duration _quitTimeout = Duration(seconds: 3);

  final PetVisibilityStore _store;

  Process? _process;
  bool _starting = false;

  /// A pet process is alive (a test can fake it with [debugAttach]).
  bool _running = false;

  /// The pet has announced that it is up and showing (it shows itself as soon as it is ready).
  bool _ready = false;

  /// What the tray shows. Updated optimistically on show / hide so the menu refreshes at once,
  /// then kept in sync with what the pet reports.
  bool _visible = false;

  /// Hide was requested while the pet was still starting: hide it as soon as it is ready.
  bool _hideWhenReady = false;

  List<PetMenuEntry> _menu = const [];
  bool Function(Map<String, Object?> message)? _sendOverride;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Fires whenever the running state, visibility or menu of the pet changes.
  Stream<void> get changes => _changes.stream;

  /// The pet is only bundled for macOS and Windows.
  bool get isSupportedPlatform => Platform.isMacOS || Platform.isWindows;

  /// The pet is looked up by id among all bundled apps, including the system built-in ones that
  /// the user-facing lists hide.
  AppInfo? get _app {
    final app = BundledAppService.instance.findBundledAppById(appId);
    return app?.externalPath == null ? null : app;
  }

  /// Whether the pet process is alive (it may be hidden).
  bool get isRunning => _running;

  /// Whether the pet is currently on the desktop.
  bool get isVisible => _running && _visible;

  /// Whether the user last chose to have the pet on the desktop (true by default).
  bool get wantsVisible => _store.wantsVisible;

  /// Menu published by the pet; empty while it is not running.
  List<PetMenuEntry> get menu => _menu;

  /// Launch step: start the pet when the user wants it on the desktop.
  Future<void> restore() async {
    if (!isSupportedPlatform || _running) return;
    if (_store.wantsVisible) {
      await _start();
    }
  }

  /// Show the pet and remember the choice. Starts the process when it is not running yet.
  Future<void> show() async {
    unawaited(_store.save(true));
    if (!_running) {
      if (isSupportedPlatform) await _start();
      return;
    }
    _hideWhenReady = false;
    if (_visible) return;
    _visible = true;
    _notify();
    // Before it is ready the pet still shows itself, no command is needed.
    if (_ready) sendCommand(_visibilityCommand);
  }

  /// Hide the pet and remember the choice. The process keeps running.
  Future<void> hide() async {
    unawaited(_store.save(false));
    if (!_running || !_visible) return;
    _visible = false;
    _notify();
    if (_ready) {
      sendCommand(_visibilityCommand);
    } else {
      _hideWhenReady = true;
    }
  }

  /// Run a menu command (an `id` taken from [menu]) in the pet. Returns false when it is not running.
  bool sendCommand(String id) {
    return _send({'type': 'command', 'id': id});
  }

  /// End the pet together with Desktop. The saved show / hide choice is left untouched.
  Future<void> shutdown() async {
    final process = _process;
    if (process == null) return;
    _send({'type': 'quit'}, process: process);
    try {
      await process.stdin.close();
    } catch (_) {}
    try {
      await process.exitCode.timeout(_quitTimeout);
    } on TimeoutException {
      _logger.warning('Pet did not quit within ${_quitTimeout.inSeconds}s, force-killing');
      process.kill();
    }
  }

  Future<void> _start() async {
    if (_starting || _running) return;
    final externalPath = _app?.externalPath;
    if (externalPath == null) {
      _logger.warning('Pet is not installed, cannot show');
      return;
    }

    _starting = true;
    try {
      final executable = await _resolveExecutable(externalPath);
      if (executable == null) {
        _logger.warning('Pet executable not found: $externalPath');
        return;
      }

      final process = await Process.start(
        executable,
        [_linkFlag, ...await _hostFrameArguments()],
        workingDirectory: path.dirname(executable),
      );
      _process = process;
      _running = true;
      _ready = false;
      // The pet shows itself as soon as it is ready: report it as shown right away.
      _visible = true;
      _hideWhenReady = false;
      _menu = const [];
      // Ignore broken pipes: the process may exit while a command is being written.
      process.stdin.done.catchError((_) {});

      process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _onLine(process, line), onError: (_) {});
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) => _logger.fine('[pet] $line'), onError: (_) {});
      unawaited(process.exitCode.then((code) => _onExit(process, code)));

      _logger.info('Pet started: $executable (pid ${process.pid})');
      _notify();
    } catch (e, stackTrace) {
      _logger.warning('Failed to start pet: $externalPath', e, stackTrace);
    } finally {
      _starting = false;
    }
  }

  /// Where the Desktop window is, for the pet's first placement. Empty when the window is not on
  /// screen (hidden to the tray, minimized) or cannot be measured: the pet then uses its default.
  Future<List<String>> _hostFrameArguments() async {
    try {
      if (!await windowManager.isVisible() || await windowManager.isMinimized()) {
        return const [];
      }
      final frame = PetHostFrame.fromWindowBounds(
        await windowManager.getBounds(),
        isWindows: Platform.isWindows,
        devicePixelRatio: windowManager.getDevicePixelRatio(),
      );
      return frame == null ? const [] : [frame.argument];
    } catch (e) {
      _logger.fine('Failed to read main window position, pet uses the default position: $e');
      return const [];
    }
  }

  /// macOS: the executable inside the `.app`; Windows: the exe itself.
  Future<String?> _resolveExecutable(String externalPath) async {
    if (!Platform.isMacOS || !externalPath.toLowerCase().endsWith('.app')) {
      return await File(externalPath).exists() ? externalPath : null;
    }
    final macosDir = Directory(path.join(externalPath, 'Contents', 'MacOS'));
    if (!await macosDir.exists()) return null;
    final preferred = File(path.join(macosDir.path, appId));
    if (await preferred.exists()) return preferred.path;
    await for (final entity in macosDir.list()) {
      if (entity is File) return entity.path;
    }
    return null;
  }

  void _onLine(Process process, String line) {
    if (!identical(process, _process)) return;
    final snapshot = PetMenuSnapshot.parseLine(line);
    if (snapshot == null) {
      _logger.fine('[pet] $line');
      return;
    }
    _applySnapshot(snapshot);
  }

  void _applySnapshot(PetMenuSnapshot snapshot) {
    _menu = snapshot.items;
    if (!_ready) {
      // "Not visible" before the first visible snapshot is just the pet starting up.
      if (snapshot.visible) {
        _ready = true;
        if (_hideWhenReady) {
          _hideWhenReady = false;
          sendCommand(_visibilityCommand);
        }
      }
    } else if (snapshot.visible != _visible) {
      // Changed from inside the pet (its own context menu): that is a manual choice as well.
      _visible = snapshot.visible;
      unawaited(_store.save(_visible));
    }
    _notify();
  }

  void _onExit(Process process, int code) {
    if (!identical(process, _process)) return;
    _logger.info('Pet process exited (code $code)');
    _process = null;
    _markStopped();
  }

  void _markStopped() {
    _running = false;
    _ready = false;
    _visible = false;
    _hideWhenReady = false;
    _menu = const [];
    _notify();
  }

  bool _send(Map<String, Object?> message, {Process? process}) {
    final override = _sendOverride;
    if (override != null) return override(message);
    final target = process ?? _process;
    if (target == null) return false;
    try {
      target.stdin.writeln(jsonEncode(message));
      return true;
    } catch (e) {
      _logger.warning('Failed to send command to pet: $message', e);
      return false;
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Test hook: behave as if a pet process had just been started, with [send] as its stdin.
  @visibleForTesting
  void debugAttach({required bool Function(Map<String, Object?> message) send}) {
    _sendOverride = send;
    _running = true;
    _ready = false;
    _visible = true;
    _hideWhenReady = false;
    _menu = const [];
  }

  /// Test hook: feed one stdout line of the pet.
  @visibleForTesting
  void debugHandleLine(String line) {
    final snapshot = PetMenuSnapshot.parseLine(line);
    if (snapshot != null) _applySnapshot(snapshot);
  }

  /// Test hook: the faked pet process exited.
  @visibleForTesting
  void debugExit() => _markStopped();
}
