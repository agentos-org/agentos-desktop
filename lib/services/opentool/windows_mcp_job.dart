import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Windows Job object so probe npx/cmd trees exit when the job handle closes.
final class WindowsMcpJob {
  WindowsMcpJob() {
    if (!Platform.isWindows) return;
    final job = CreateJobObject(nullptr, nullptr);
    if (job == 0) {
      throw WindowsException(GetLastError());
    }
    _handle = job;
    _applyKillOnClose(job);
  }

  int _handle = 0;

  static void _applyKillOnClose(int job) {
    const jobObjectExtendedLimitInformation = 9;
    const jobObjectLimitKillOnJobClose = 0x00002000;
    // sizeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION) on x64.
    const infoSize = 112;
    final info = calloc<Uint8>(infoSize);
    try {
      (info.cast<Uint32>() + 4).value = jobObjectLimitKillOnJobClose;
      final ok = SetInformationJobObject(
        job,
        jobObjectExtendedLimitInformation,
        info,
        infoSize,
      );
      if (ok == 0) {
        throw WindowsException(GetLastError());
      }
    } finally {
      calloc.free(info);
    }
  }

  void attachToDartProcess(Process process) {
    if (!Platform.isWindows || _handle == 0) return;
    final hProcess = OpenProcess(PROCESS_ALL_ACCESS, FALSE, process.pid);
    if (hProcess == 0) {
      throw WindowsException(GetLastError());
    }
    try {
      if (AssignProcessToJobObject(_handle, hProcess) == 0) {
        throw WindowsException(GetLastError());
      }
    } finally {
      CloseHandle(hProcess);
    }
  }

  void close() {
    if (_handle != 0) {
      CloseHandle(_handle);
      _handle = 0;
    }
  }
}
