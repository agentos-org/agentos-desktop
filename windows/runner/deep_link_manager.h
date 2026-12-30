#ifndef RUNNER_DEEP_LINK_MANAGER_H_
#define RUNNER_DEEP_LINK_MANAGER_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/flutter_engine.h>
#include <windows.h>

#include <memory>
#include <string>

// WM_COPYDATA payload type for forwarding agentos:// URLs to a running instance.
constexpr DWORD kAgentOsDeepLinkCopyDataType = 0x41474F53;  // 'AGOS'

/// Registers the `agentos` URL protocol (HKCU) and bridges deep links to Flutter.
class DeepLinkManager {
 public:
  explicit DeepLinkManager(flutter::BinaryMessenger* messenger);
  ~DeepLinkManager();

  DeepLinkManager(const DeepLinkManager&) = delete;
  DeepLinkManager& operator=(const DeepLinkManager&) = delete;

  /// Register `agentos://` under HKCU\Software\Classes (per-user, no admin).
  static void RegisterUrlProtocol(const std::wstring& exe_path);

  /// Register "Send with AgentOS" context menu for files and directories.
  static void RegisterContextMenu(const std::wstring& exe_path);

  /// If [command_line] contains `agentos://...`, return it.
  static std::wstring ExtractDeepLinkFromCommandLine(
      const std::wstring& command_line);

  /// Send URL to an existing top-level window; returns true if delivered.
  static bool ForwardDeepLinkToWindow(HWND target, const std::wstring& url);

  /// Handle WM_COPYDATA from a second instance.
  bool HandleCopyData(HWND hwnd, LPARAM lparam);

  /// Deliver a deep link string to Flutter (or cache until ready).
  void DeliverDeepLink(const std::wstring& url);

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::wstring pending_url_;
};

#endif  // RUNNER_DEEP_LINK_MANAGER_H_
