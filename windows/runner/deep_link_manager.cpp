#include "deep_link_manager.h"

#include <flutter/standard_method_codec.h>

#include <iostream>
#include <sstream>

namespace {

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, nullptr,
                                         0, nullptr, nullptr);
  if (size <= 0) {
    return std::string();
  }
  std::string out(size - 1, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), -1, out.data(), size, nullptr,
                        nullptr);
  return out;
}

bool StartsWithIgnoreCase(const std::wstring& value, const std::wstring& prefix) {
  if (value.size() < prefix.size()) {
    return false;
  }
  for (size_t i = 0; i < prefix.size(); ++i) {
    if (::towlower(value[i]) != ::towlower(prefix[i])) {
      return false;
    }
  }
  return true;
}

}  // namespace

void DeepLinkManager::RegisterUrlProtocol(const std::wstring& exe_path) {
  if (exe_path.empty()) {
    return;
  }

  const std::wstring scheme_key = L"Software\\Classes\\agentos";
  const std::wstring command_key =
      scheme_key + L"\\shell\\open\\command";

  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, scheme_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return;
  }
  const wchar_t* default_value = L"URL:AgentOS Protocol";
  ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                  reinterpret_cast<const BYTE*>(default_value),
                  static_cast<DWORD>((wcslen(default_value) + 1) * sizeof(wchar_t)));
  const wchar_t* url_protocol = L"";
  ::RegSetValueExW(key, L"URL Protocol", 0, REG_SZ,
                  reinterpret_cast<const BYTE*>(url_protocol),
                  static_cast<DWORD>(sizeof(wchar_t)));
  ::RegCloseKey(key);

  if (::RegCreateKeyExW(HKEY_CURRENT_USER, command_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return;
  }
  const std::wstring command = L"\"" + exe_path + L"\" \"%1\"";
  ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                  reinterpret_cast<const BYTE*>(command.c_str()),
                  static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  ::RegCloseKey(key);
}

namespace {

const wchar_t* GetLocalizedLabel() {
  LANGID lang = ::GetUserDefaultUILanguage();
  WORD primary = PRIMARYLANGID(lang);
  if (primary == LANG_CHINESE) {
    return L"\x901A\x8FC7 AgentOS \x53D1\x9001";
  }
  return L"Send with AgentOS";
}

void WriteContextMenuKey(const std::wstring& root_key,
                         const std::wstring& exe_path) {
  const std::wstring shell_key = root_key + L"\\shell\\AgentOSSend";
  const std::wstring command_key = shell_key + L"\\command";

  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, shell_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    const wchar_t* label = GetLocalizedLabel();
    ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                    reinterpret_cast<const BYTE*>(label),
                    static_cast<DWORD>((wcslen(label) + 1) * sizeof(wchar_t)));
    const wchar_t* icon = exe_path.c_str();
    ::RegSetValueExW(key, L"Icon", 0, REG_SZ,
                    reinterpret_cast<const BYTE*>(icon),
                    static_cast<DWORD>((exe_path.size() + 1) * sizeof(wchar_t)));
    ::RegCloseKey(key);
  }

  if (::RegCreateKeyExW(HKEY_CURRENT_USER, command_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    const std::wstring command = L"\"" + exe_path + L"\" --nearby-send \"%1\"";
    ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                    reinterpret_cast<const BYTE*>(command.c_str()),
                    static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
    ::RegCloseKey(key);
  }
}

}  // namespace

void DeepLinkManager::RegisterContextMenu(const std::wstring& exe_path) {
  if (exe_path.empty()) return;
  WriteContextMenuKey(L"Software\\Classes\\*", exe_path);
  WriteContextMenuKey(L"Software\\Classes\\Directory", exe_path);
}

std::wstring DeepLinkManager::ExtractDeepLinkFromCommandLine(
    const std::wstring& command_line) {
  const std::wstring prefix = L"agentos://";
  size_t pos = 0;
  while (pos < command_line.size()) {
    const size_t found = command_line.find(prefix, pos);
    if (found == std::wstring::npos) {
      break;
    }
    size_t end = found + prefix.size();
    while (end < command_line.size()) {
      const wchar_t ch = command_line[end];
      if (ch == L' ' || ch == L'\t' || ch == L'"') {
        break;
      }
      ++end;
    }
    return command_line.substr(found, end - found);
  }
  return std::wstring();
}

bool DeepLinkManager::ForwardDeepLinkToWindow(HWND target,
                                              const std::wstring& url) {
  if (!target || url.empty()) {
    return false;
  }
  const std::string utf8 = WideToUtf8(url);
  COPYDATASTRUCT cds{};
  cds.dwData = kAgentOsDeepLinkCopyDataType;
  cds.cbData = static_cast<DWORD>(utf8.size() + 1);
  cds.lpData = const_cast<char*>(utf8.c_str());
  const LRESULT result =
      ::SendMessageW(target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&cds));
  return result != 0;
}

DeepLinkManager::DeepLinkManager(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "dev.agentos.desktop/deep_link",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "getInitialLink") {
          if (pending_url_.empty()) {
            result->Success(flutter::EncodableValue());
          } else {
            result->Success(flutter::EncodableValue(WideToUtf8(pending_url_)));
            pending_url_.clear();
          }
          return;
        }
        result->NotImplemented();
      });
}

DeepLinkManager::~DeepLinkManager() = default;

bool DeepLinkManager::HandleCopyData(HWND hwnd, LPARAM lparam) {
  const auto* cds = reinterpret_cast<COPYDATASTRUCT*>(lparam);
  if (!cds || cds->dwData != kAgentOsDeepLinkCopyDataType || !cds->lpData ||
      cds->cbData == 0) {
    return false;
  }
  const char* data = static_cast<const char*>(cds->lpData);
  const std::string utf8(data);
  const int wide_len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1,
                                             nullptr, 0);
  if (wide_len <= 0) {
    return false;
  }
  std::wstring wide(wide_len - 1, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), -1, wide.data(), wide_len);
  DeliverDeepLink(wide);
  return true;
}

void DeepLinkManager::DeliverDeepLink(const std::wstring& url) {
  if (url.empty() || !channel_) {
    pending_url_ = url;
    return;
  }
  pending_url_ = url;
  const std::string utf8 = WideToUtf8(url);
  channel_->InvokeMethod(
      "onDeepLink", std::make_unique<flutter::EncodableValue>(utf8));
}
