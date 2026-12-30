#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shobjidl.h>

#include <string>
#include <vector>

#include "deep_link_manager.h"
#include "flutter_window.h"
#include "utils.h"

// Bind the current process (and all future child processes) to a Job Object
// with KILL_ON_JOB_CLOSE. When the main process exits -- whether normally,
// via crash, or killed by the updater -- the OS kernel automatically terminates
// every child in the job. Requires Windows 8+ nested job support.
static HANDLE CreateKillOnCloseJob() {
  HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
  if (!job) return nullptr;

  JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
  info.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
  if (!::SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &info, sizeof(info))) {
    ::CloseHandle(job);
    return nullptr;
  }

  if (!::AssignProcessToJobObject(job, ::GetCurrentProcess())) {
    ::CloseHandle(job);
    return nullptr;
  }

  return job;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  HANDLE hJob = CreateKillOnCloseJob();

  wchar_t exe_path[MAX_PATH] = {};
  const DWORD exe_len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (exe_len > 0 && exe_len < MAX_PATH) {
    DeepLinkManager::RegisterUrlProtocol(exe_path);
    DeepLinkManager::RegisterContextMenu(exe_path);
  }

  std::wstring deep_link =
      DeepLinkManager::ExtractDeepLinkFromCommandLine(::GetCommandLineW());

  // Handle --nearby-send <file_path> from context menu.
  // Convert to agentos://nearby-send?files=<base64-json> deep link.
  if (deep_link.empty()) {
    int argc = 0;
    LPWSTR* argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
    if (argv) {
      std::vector<std::wstring> nearby_paths;
      for (int i = 1; i < argc; ++i) {
        if (std::wstring(argv[i]) == L"--nearby-send" && i + 1 < argc) {
          nearby_paths.push_back(argv[++i]);
        }
      }
      if (!nearby_paths.empty()) {
        // Build JSON array of paths, then base64-encode.
        std::string json = "[";
        for (size_t j = 0; j < nearby_paths.size(); ++j) {
          if (j > 0) json += ",";
          // Convert wide to UTF-8 for the path
          const int sz = ::WideCharToMultiByte(CP_UTF8, 0, nearby_paths[j].c_str(),
              -1, nullptr, 0, nullptr, nullptr);
          std::string utf8(sz - 1, '\0');
          ::WideCharToMultiByte(CP_UTF8, 0, nearby_paths[j].c_str(), -1,
              utf8.data(), sz, nullptr, nullptr);
          json += "\"";
          for (char c : utf8) {
            if (c == '"') json += "\\\"";
            else if (c == '\\') json += "\\\\";
            else json += c;
          }
          json += "\"";
        }
        json += "]";
        // Base64 encode
        static const char b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
        std::string encoded;
        size_t jlen = json.size();
        for (size_t j = 0; j < jlen; j += 3) {
          unsigned int n = (static_cast<unsigned char>(json[j]) << 16);
          if (j + 1 < jlen) n |= (static_cast<unsigned char>(json[j + 1]) << 8);
          if (j + 2 < jlen) n |= static_cast<unsigned char>(json[j + 2]);
          encoded += b64[(n >> 18) & 0x3F];
          encoded += b64[(n >> 12) & 0x3F];
          encoded += (j + 1 < jlen) ? b64[(n >> 6) & 0x3F] : '=';
          encoded += (j + 2 < jlen) ? b64[n & 0x3F] : '=';
        }
        std::wstring url = L"agentos://nearby-send?files=";
        for (char c : encoded) url += static_cast<wchar_t>(c);
        deep_link = url;
      }
      ::LocalFree(argv);
    }
  }

  // Single instance check via Named Mutex
  HANDLE hMutex = ::CreateMutexW(nullptr, FALSE, L"Global\\AgentOSDesktopSingleInstance");
  if (hMutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // Another instance is already running; find and activate its window
    HWND existingWindow = ::FindWindowW(L"AGENTOS_DESKTOP_WIN32_WINDOW", nullptr);
    if (existingWindow != nullptr) {
      if (!deep_link.empty()) {
        DeepLinkManager::ForwardDeepLinkToWindow(existingWindow, deep_link);
      }
      // Restore if minimized or hidden
      if (::IsIconic(existingWindow)) {
        ::ShowWindow(existingWindow, SW_RESTORE);
      }
      if (!::IsWindowVisible(existingWindow)) {
        ::ShowWindow(existingWindow, SW_SHOW);
      }
      ::SetForegroundWindow(existingWindow);
    }
    ::CloseHandle(hMutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  ::SetCurrentProcessExplicitAppUserModelID(L"net.djbird.AgentOSDesktop");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, deep_link);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"AgentOS Desktop", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (hMutex != nullptr) {
    ::CloseHandle(hMutex);
  }
  if (hJob != nullptr) {
    ::CloseHandle(hJob);
  }
  return EXIT_SUCCESS;
}
