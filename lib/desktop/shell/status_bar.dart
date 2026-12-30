import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// Time display format enum
enum TimeDisplayFormat {
  hourMinute,      // HH:mm
  hourMinuteSecond, // HH:mm:ss
  fullDateTime,    // yyyy-MM-dd HH:mm
}

/// Status bar component
/// Shown at the top center of the screen, displaying the current time
class StatusBar extends StatefulWidget {
  const StatusBar({super.key});

  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  late Timer _timer;
  DateTime _currentTime = DateTime.now();
  TimeDisplayFormat _format = TimeDisplayFormat.hourMinute;

  @override
  void initState() {
    super.initState();
    // Update the time every second
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {
        _currentTime = DateTime.now();
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  /// Switch the time display format
  void _toggleFormat() {
    setState(() {
      switch (_format) {
        case TimeDisplayFormat.hourMinute:
          _format = TimeDisplayFormat.hourMinuteSecond;
          break;
        case TimeDisplayFormat.hourMinuteSecond:
          _format = TimeDisplayFormat.fullDateTime;
          break;
        case TimeDisplayFormat.fullDateTime:
          _format = TimeDisplayFormat.hourMinute;
          break;
      }
    });
  }

  /// Get the formatted time string
  String _getFormattedTime() {
    switch (_format) {
      case TimeDisplayFormat.hourMinute:
        return DateFormat('HH:mm').format(_currentTime);
      case TimeDisplayFormat.hourMinuteSecond:
        return DateFormat('HH:mm:ss').format(_currentTime);
      case TimeDisplayFormat.fullDateTime:
        return DateFormat('yyyy-MM-dd HH:mm').format(_currentTime);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 5,
      left: 0,
      right: 0,
      child: Center(
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: _toggleFormat,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                _getFormattedTime(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.5,
                  shadows: [
                    Shadow(
                      color: Colors.black45,
                      blurRadius: 4,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
