import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:get/get.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;
import 'package:xterm/xterm.dart';
import '../../shared/constants/app_constants.dart';
import '../../shared/logging/app_logger.dart';

/// Terminal app
/// A fully featured terminal emulator based on xterm.dart + flutter_pty
/// Supports opentool CLI commands
class TerminalApp extends StatefulWidget {
  const TerminalApp({super.key});

  @override
  State<TerminalApp> createState() => _TerminalAppState();
}

class _TerminalAppState extends State<TerminalApp> {
  static final Logger _logger = AppLogger.terminal;

  final terminal = Terminal(maxLines: 10000);
  final terminalController = TerminalController();

  Pty? pty;
  bool _isInitialized = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.endOfFrame.then((_) {
      if (mounted) {
        _initializeTerminal();
      }
    });
  }

  Future<void> _initializeTerminal() async {
    try {
      // Start the PTY
      await _startPty();

      setState(() {
        _isInitialized = true;
      });
    } catch (e, stackTrace) {
      _logger.severe('Initialization failed: $e', e, stackTrace);
      setState(() {
        _error = 'terminalInitFailed'.trParams({'error': e.toString()});
      });
    }
  }

  Future<void> _startPty() async {
    try {
      // Get the shell
      final shell = _getDefaultShell();
      _logger.fine('Using shell: $shell');

      // Build the environment variables
      final env = await _buildEnvironment();
      _logger.fine('PATH: ${env['PATH']}');

      // Start the PTY
      pty = Pty.start(
        shell,
        columns: terminal.viewWidth,
        rows: terminal.viewHeight,
        environment: env,
        workingDirectory:
            Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'],
      );

      // Windows ConPTY sends initialization sequences such as ESC[2J (clear screen) when starting cmd.exe.
      // Strategy: first silently swallow the shell initialization output, then after initialization clear the screen and write the welcome page,
      // and then switch to the normal output listening mode.
      final bool isWindows = Platform.isWindows;
      bool shellReady = false;

      // PTY output -> terminal
      pty!.output
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((data) {
            if (!shellReady && isWindows) {
              // Silently swallow the Windows shell initialization output (ConPTY clear-screen sequences, version information, etc.)
              return;
            }
            terminal.write(data);
          });

      if (isWindows) {
        // Wait for ConPTY + cmd.exe initialization to complete, then show the welcome page
        Future.delayed(const Duration(milliseconds: 1500), () async {
          if (!mounted) return;
          shellReady = true;
          await _showWelcomeBanner();
          // Send an empty line so cmd.exe prints the prompt again
          pty?.write(const Utf8Encoder().convert('\r\n'));
        });
      } else {
        await _showWelcomeBanner();
      }

      // PTY exit handling
      pty!.exitCode.then((code) {
        terminal.write(
          '\r\n${'processExited'.trParams({'code': '$code'})}\r\n',
        );
      });

      // Terminal input -> PTY
      terminal.onOutput = (data) {
        pty?.write(const Utf8Encoder().convert(data));
      };

      // Terminal resize -> PTY
      terminal.onResize = (w, h, pw, ph) {
        _logger.fine('Resize: ${w}x$h');
        pty?.resize(h, w);
      };

      _logger.info('PTY started');
    } catch (e, stackTrace) {
      _logger.severe('Failed to start PTY: $e', e, stackTrace);
      rethrow;
    }
  }

  String _getDefaultShell() {
    if (Platform.isMacOS || Platform.isLinux) {
      return Platform.environment['SHELL'] ?? '/bin/bash';
    } else if (Platform.isWindows) {
      return 'cmd.exe';
    }
    return '/bin/sh';
  }

  Future<Map<String, String>> _buildEnvironment() async {
    // Get the opentool CLI binary path
    final opentoolCliPath = await _findOpentoolCliBinary();
    final opentoolBinDir = opentoolCliPath != null
        ? path.dirname(opentoolCliPath)
        : '';

    // Build PATH
    final originalPath = Platform.environment['PATH'] ?? '';
    final newPath = opentoolBinDir.isNotEmpty
        ? '$opentoolBinDir${Platform.isWindows ? ';' : ':'}$originalPath'
        : originalPath;

    // Build the complete environment variables
    final env = Map<String, String>.from(Platform.environment);
    env['PATH'] = newPath;
    env['TERM'] = 'xterm-256color';
    env['LANG'] = env['LANG'] ?? 'en_US.UTF-8';

    return env;
  }

  Future<String?> _findOpentoolCliBinary() async {
    final platformInfo = _detectPlatform();
    if (platformInfo == null) {
      _logger.warning('Cannot detect platform info');
      return null;
    }

    final binaryName = Platform.isWindows ? 'opentool.exe' : 'opentool';
    final binDir = 'opentool-cli';

    final possiblePaths = <String>[];

    // Path after packaging
    final executableDir = path.dirname(Platform.resolvedExecutable);
    possiblePaths.add(
      path.join(executableDir, 'bin', binDir, platformInfo, binaryName),
    );
    possiblePaths.add(
      path.join(executableDir, 'data', 'bin', binDir, platformInfo, binaryName),
    );
    possiblePaths.add(
      path.join(
        executableDir,
        '..',
        'Resources',
        'bin',
        binDir,
        platformInfo,
        binaryName,
      ),
    );

    // Development environment path
    final devPaths = [
      path.join(
        Directory.current.path,
        'assets',
        'bin',
        binDir,
        platformInfo,
        binaryName,
      ),
      path.join(
        Directory.current.path,
        '..',
        'assets',
        'bin',
        binDir,
        platformInfo,
        binaryName,
      ),
    ];
    possiblePaths.addAll(devPaths);

    for (final p in possiblePaths) {
      final normalizedPath = path.normalize(p);
      final file = File(normalizedPath);
      if (await file.exists()) {
        // macOS: remove the quarantine attributes
        if (Platform.isMacOS) {
          try {
            await Process.run('xattr', [
              '-d',
              'com.apple.quarantine',
              normalizedPath,
            ]);
          } catch (e) {
            // Ignore errors
          }
        }
        // Unix: add execute permission
        if (!Platform.isWindows) {
          try {
            await Process.run('chmod', ['+x', normalizedPath]);
          } catch (e) {
            // Ignore errors
          }
        }
        _logger.info('Found opentool CLI: $normalizedPath');
        return normalizedPath;
      }
    }

    _logger.warning('opentool CLI not found');
    return null;
  }

  /// Show the startup welcome page
  Future<void> _showWelcomeBanner() async {
    final osVersion = 'v${AppConstants.appVersion}';

    // Get this machine's IP address
    final ipAddress = await _getLocalIpAddress();

    const p = '';
    final lines = [
      '',
      '',
      '$p █████╗  ██████╗ ███████╗███╗   ██╗████████╗ ██████╗ ███████╗',
      '$p██╔══██╗██╔════╝ ██╔════╝████╗  ██║╚══██╔══╝██╔═══██╗██╔════╝',
      '$p███████║██║  ███╗█████╗  ██╔██╗ ██║   ██║   ██║   ██║███████╗',
      '$p██╔══██║██║   ██║██╔══╝  ██║╚██╗██║   ██║   ██║   ██║╚════██║',
      '$p██║  ██║╚██████╔╝███████╗██║ ╚████║   ██║   ╚██████╔╝███████║',
      '$p╚═╝  ╚═╝ ╚═════╝ ╚══════╝╚═╝  ╚═══╝   ╚═╝    ╚═════╝ ╚══════╝',
      '',
      '$p                          AgentOS',
      '$p────────────────────────────────────────────────────────────────────────',
      '',
      '${p}OS Version:            $osVersion',
      '${p}IPv4:                  $ipAddress',
      '',
      '${p}For more information, help and support:',
      '${p}https://www.agent-os.net',
      '',
      '$p────────────────────────────────────────────────────────────────────────',
      '',
      '',
    ];
    terminal.write(lines.join('\r\n'));
  }

  /// Get this machine's IPv4 address
  Future<String> _getLocalIpAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          // Prefer returning a non-loopback IPv4 address
          if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
            return addr.address;
          }
        }
      }
    } catch (e) {
      _logger.warning('Failed to get IP address: $e');
    }
    return '127.0.0.1';
  }

  String? _detectPlatform() {
    String os;
    if (Platform.isMacOS) {
      os = 'darwin';
    } else if (Platform.isLinux) {
      os = 'linux';
    } else if (Platform.isWindows) {
      os = 'windows';
    } else {
      return null;
    }

    String arch;
    final version = Platform.version;
    if (version.contains('arm64') || version.contains('aarch64')) {
      arch = 'arm64';
    } else {
      arch = 'x64';
    }

    return '$os-$arch';
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    if (!Platform.isWindows || !isCtrl) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.keyC) {
      final selection = terminalController.selection;
      if (selection != null) {
        final text = terminal.buffer.getText(selection);
        Clipboard.setData(ClipboardData(text: text));
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Container(
        color: const Color(0xFF1D1D1F),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 48),
              const SizedBox(height: 16),
              Text(
                _error!,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _error = null;
                    _isInitialized = false;
                  });
                  _initializeTerminal();
                },
                child: Text('retry'.tr),
              ),
            ],
          ),
        ),
      );
    }

    if (!_isInitialized) {
      return Container(
        color: const Color(0xFF1D1D1F),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(color: Colors.green),
              const SizedBox(height: 16),
              Text(
                'initializingTerminal'.tr,
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      color: const Color(0xFF1D1D1F),
      child: TerminalView(
        terminal,
        controller: terminalController,
        autofocus: true,
        hardwareKeyboardOnly: Platform.isWindows,
        onKeyEvent: _handleKeyEvent,
        textStyle: TerminalStyle(
          fontFamily: _getTerminalFontFamily(),
          fontSize: 14,
        ),
        theme: TerminalTheme(
          cursor: Colors.green,
          selection: Colors.white24,
          foreground: Colors.white,
          background: const Color(0xFF1D1D1F),
          black: Colors.black,
          red: const Color(0xFFCD3131),
          green: const Color(0xFF0DBC79),
          yellow: const Color(0xFFE5E510),
          blue: const Color(0xFF2472C8),
          magenta: const Color(0xFFBC3FBC),
          cyan: const Color(0xFF11A8CD),
          white: const Color(0xFFE5E5E5),
          brightBlack: const Color(0xFF666666),
          brightRed: const Color(0xFFF14C4C),
          brightGreen: const Color(0xFF23D18B),
          brightYellow: const Color(0xFFF5F543),
          brightBlue: const Color(0xFF3B8EEA),
          brightMagenta: const Color(0xFFD670D6),
          brightCyan: const Color(0xFF29B8DB),
          brightWhite: const Color(0xFFFFFFFF),
          searchHitBackground: const Color(0xFFFFFF2B),
          searchHitBackgroundCurrent: const Color(0xFF31FF26),
          searchHitForeground: Colors.black,
        ),
      ),
    );
  }

  @override
  void dispose() {
    pty?.kill();
    super.dispose();
  }
}

/// Get the cross-platform monospace terminal font
/// - macOS: Menlo (built into the system, the default font of macOS Terminal)
/// - Windows: Cascadia Mono (the default font of Windows Terminal), falling back to Consolas
/// - Linux: Ubuntu Mono (the Ubuntu default), falling back to DejaVu Sans Mono or monospace
String _getTerminalFontFamily() {
  if (Platform.isMacOS) return 'Menlo';
  if (Platform.isWindows) return 'Cascadia Mono, Consolas';
  if (Platform.isLinux) return 'Ubuntu Mono, DejaVu Sans Mono, monospace';
  return 'monospace';
}
