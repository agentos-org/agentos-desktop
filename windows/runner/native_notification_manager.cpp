#include "native_notification_manager.h"

#include <windows.h>

#include <roapi.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <windows.data.xml.dom.h>
#include <windows.foundation.collections.h>
#include <windows.ui.notifications.h>

#include <NotificationActivationCallback.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <cstdio>
#include <cwchar>
#include <deque>
#include <map>
#include <mutex>
#include <new>
#include <string>
#include <utility>
#include <vector>

// NOTE: keep this file ASCII-only (the runner is compiled without /utf-8).

namespace {

using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;

namespace un = ABI::Windows::UI::Notifications;
namespace dom = ABI::Windows::Data::Xml::Dom;

// Must match SetCurrentProcessExplicitAppUserModelID in main.cpp and the
// installer shortcut (AppUserModelID).
constexpr wchar_t kAumid[] = L"net.djbird.AgentOSDesktop";
constexpr wchar_t kDisplayName[] = L"AgentOS Desktop";

// COM class that Windows activates when a toast (or one of its buttons) is
// clicked. Also referenced by the installer shortcut
// (AppUserModelToastActivatorCLSID).
const CLSID kActivatorClsid = {0x8F3A1C52,
                               0x6D47,
                               0x4B1E,
                               {0x9A, 0x2D, 0x5C, 0x7E, 0x0B, 0x4F, 0x1A,
                                0x93}};
constexpr wchar_t kActivatorClsidString[] =
    L"{8F3A1C52-6D47-4B1E-9A2D-5C7E0B4F1A93}";

constexpr char kArgsMarker[] = "agentos-toast";

// ---------------------------------------------------------------------------
// String helpers
// ---------------------------------------------------------------------------

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int size = ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                         static_cast<int>(utf8.size()), nullptr,
                                         0);
  if (size <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                        static_cast<int>(utf8.size()), &out[0], size);
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                         static_cast<int>(wide.size()), nullptr,
                                         0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                        &out[0], size, nullptr, nullptr);
  return out;
}

std::wstring XmlEscape(const std::wstring& in) {
  std::wstring out;
  out.reserve(in.size() + 16);
  for (wchar_t c : in) {
    switch (c) {
      case L'&':
        out += L"&amp;";
        break;
      case L'<':
        out += L"&lt;";
        break;
      case L'>':
        out += L"&gt;";
        break;
      case L'"':
        out += L"&quot;";
        break;
      case L'\'':
        out += L"&apos;";
        break;
      default:
        // Drop control characters that are illegal in XML 1.0.
        if (c >= 0x20 || c == L'\t' || c == L'\n' || c == L'\r') {
          out.push_back(c);
        }
        break;
    }
  }
  return out;
}

bool IsUnreserved(unsigned char c) {
  return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
         (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' ||
         c == '~';
}

// Percent-encodes UTF-8 bytes. [keep] lists extra ASCII characters left as-is.
std::wstring PercentEncode(const std::string& utf8, const char* keep = "") {
  static const char kHex[] = "0123456789ABCDEF";
  std::wstring out;
  out.reserve(utf8.size() * 2);
  for (unsigned char c : utf8) {
    bool keep_char = IsUnreserved(c);
    for (const char* k = keep; !keep_char && *k != '\0'; ++k) {
      keep_char = (static_cast<unsigned char>(*k) == c);
    }
    if (keep_char) {
      out.push_back(static_cast<wchar_t>(c));
    } else {
      out.push_back(L'%');
      out.push_back(static_cast<wchar_t>(kHex[(c >> 4) & 0xF]));
      out.push_back(static_cast<wchar_t>(kHex[c & 0xF]));
    }
  }
  return out;
}

int HexValue(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

std::string PercentDecode(const std::string& in) {
  std::string out;
  out.reserve(in.size());
  for (size_t i = 0; i < in.size(); ++i) {
    // A valid escape needs two more characters after the '%'.
    if (in[i] == '%' && i + 2 < in.size() && HexValue(in[i + 1]) >= 0 &&
        HexValue(in[i + 2]) >= 0) {
      out.push_back(static_cast<char>((HexValue(in[i + 1]) << 4) |
                                      HexValue(in[i + 2])));
      i += 2;
    } else {
      out.push_back(in[i]);
    }
  }
  return out;
}

// Toast Tag / Group are limited to 64 characters.
std::wstring ClampTag(const std::wstring& in) {
  constexpr size_t kMax = 64;
  if (in.size() <= kMax) return in;
  // Keep a recognizable prefix and make the rest unique with a hash.
  unsigned long long hash = 1469598103934665603ULL;
  for (wchar_t c : in) {
    hash ^= static_cast<unsigned long long>(c);
    hash *= 1099511628211ULL;
  }
  wchar_t suffix[24] = {};
  swprintf_s(suffix, L"-%016llx", hash);
  return in.substr(0, kMax - 17) + suffix;
}

std::wstring FileUri(const std::string& utf8_path) {
  std::string normalized = utf8_path;
  for (char& c : normalized) {
    if (c == '\\') c = '/';
  }
  return L"file:///" + PercentEncode(normalized, "/:");
}

// ---------------------------------------------------------------------------
// EncodableValue helpers
// ---------------------------------------------------------------------------

const flutter::EncodableValue* FindValue(const flutter::EncodableMap& map,
                                         const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

std::string GetString(const flutter::EncodableMap& map, const char* key) {
  const auto* value = FindValue(map, key);
  if (value != nullptr) {
    if (const auto* s = std::get_if<std::string>(value)) return *s;
  }
  return std::string();
}

bool GetBool(const flutter::EncodableMap& map, const char* key, bool fallback) {
  const auto* value = FindValue(map, key);
  if (value != nullptr) {
    if (const auto* b = std::get_if<bool>(value)) return *b;
  }
  return fallback;
}

bool GetNumber(const flutter::EncodableMap& map, const char* key,
               double* out) {
  const auto* value = FindValue(map, key);
  if (value == nullptr) return false;
  if (const auto* d = std::get_if<double>(value)) {
    *out = *d;
    return true;
  }
  if (const auto* i = std::get_if<int32_t>(value)) {
    *out = static_cast<double>(*i);
    return true;
  }
  if (const auto* l = std::get_if<int64_t>(value)) {
    *out = static_cast<double>(*l);
    return true;
  }
  return false;
}

void JsonEscape(const std::string& in, std::string* out) {
  out->push_back('"');
  for (unsigned char c : in) {
    switch (c) {
      case '"':
        *out += "\\\"";
        break;
      case '\\':
        *out += "\\\\";
        break;
      case '\n':
        *out += "\\n";
        break;
      case '\r':
        *out += "\\r";
        break;
      case '\t':
        *out += "\\t";
        break;
      default:
        if (c < 0x20) {
          char buf[8] = {};
          snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
          *out += buf;
        } else {
          out->push_back(static_cast<char>(c));
        }
        break;
    }
  }
  out->push_back('"');
}

void ToJson(const flutter::EncodableValue& value, std::string* out) {
  if (value.IsNull()) {
    *out += "null";
  } else if (const auto* b = std::get_if<bool>(&value)) {
    *out += *b ? "true" : "false";
  } else if (const auto* i = std::get_if<int32_t>(&value)) {
    *out += std::to_string(*i);
  } else if (const auto* l = std::get_if<int64_t>(&value)) {
    *out += std::to_string(*l);
  } else if (const auto* d = std::get_if<double>(&value)) {
    char buf[64] = {};
    snprintf(buf, sizeof(buf), "%.17g", *d);
    *out += buf;
  } else if (const auto* s = std::get_if<std::string>(&value)) {
    JsonEscape(*s, out);
  } else if (const auto* list = std::get_if<flutter::EncodableList>(&value)) {
    out->push_back('[');
    bool first = true;
    for (const auto& item : *list) {
      if (!first) out->push_back(',');
      first = false;
      ToJson(item, out);
    }
    out->push_back(']');
  } else if (const auto* map = std::get_if<flutter::EncodableMap>(&value)) {
    out->push_back('{');
    bool first = true;
    for (const auto& entry : *map) {
      const auto* key = std::get_if<std::string>(&entry.first);
      if (key == nullptr) continue;
      if (!first) out->push_back(',');
      first = false;
      JsonEscape(*key, out);
      out->push_back(':');
      ToJson(entry.second, out);
    }
    out->push_back('}');
  } else {
    *out += "null";
  }
}

// ---------------------------------------------------------------------------
// Toast request model
// ---------------------------------------------------------------------------

struct ToastAction {
  std::string id;
  std::string title;
  bool foreground = false;
};

struct ToastRequest {
  std::string id;
  std::string title;
  std::string body;
  std::string subtitle;
  std::string group_id;
  std::string kind;
  std::string icon_path;
  std::string payload_json;
  bool silent = true;
  bool has_progress = false;
  double progress = 0.0;
  std::vector<ToastAction> actions;
};

ToastRequest ParseRequest(const flutter::EncodableMap& args) {
  ToastRequest r;
  r.id = GetString(args, "id");
  r.title = GetString(args, "title");
  r.body = GetString(args, "body");
  r.subtitle = GetString(args, "subtitle");
  r.group_id = GetString(args, "groupId");
  r.kind = GetString(args, "kind");
  r.icon_path = GetString(args, "iconPath");
  r.silent = GetBool(args, "silent", true);
  r.has_progress = GetNumber(args, "progress", &r.progress);

  const auto* payload = FindValue(args, "payload");
  if (payload != nullptr && !payload->IsNull()) {
    ToJson(*payload, &r.payload_json);
  }

  const auto* actions = FindValue(args, "actions");
  if (actions != nullptr) {
    if (const auto* list = std::get_if<flutter::EncodableList>(actions)) {
      for (const auto& item : *list) {
        const auto* map = std::get_if<flutter::EncodableMap>(&item);
        if (map == nullptr) continue;
        ToastAction action;
        action.id = GetString(*map, "id");
        action.title = GetString(*map, "title");
        action.foreground = GetBool(*map, "foreground", false);
        if (!action.id.empty() && !action.title.empty()) {
          r.actions.push_back(std::move(action));
        }
      }
    }
  }
  return r;
}

// Activation arguments: agentos-toast&v=1&t=<activated|action>&i=<id>
//                       [&a=<actionId>][&p=<payload json>]  (values %-encoded)
std::wstring BuildActivationArgs(const wchar_t* type, const std::string& id,
                                 const std::string& action_id,
                                 const std::string& payload_json) {
  std::wstring args = Utf8ToWide(kArgsMarker);
  args += L"&v=1&t=";
  args += type;
  args += L"&i=" + PercentEncode(id);
  if (!action_id.empty()) args += L"&a=" + PercentEncode(action_id);
  if (!payload_json.empty()) {
    // Windows limits the launch / arguments strings (about 2 KB on older
    // builds). When the payload would not fit, drop it: the click is still
    // delivered (id + action), only the cold-start payload is lost.
    const std::wstring encoded = PercentEncode(payload_json);
    if (args.size() + encoded.size() + 3 <= 1800) args += L"&p=" + encoded;
  }
  return args;
}

bool ParseActivationArgs(const std::wstring& wide_args,
                         std::map<std::string, std::string>* out) {
  const std::string args = WideToUtf8(wide_args);
  const std::string marker = kArgsMarker;
  if (args.compare(0, marker.size(), marker) != 0) return false;

  size_t pos = marker.size();
  while (pos < args.size()) {
    if (args[pos] == '&') ++pos;
    size_t end = args.find('&', pos);
    if (end == std::string::npos) end = args.size();
    const std::string pair = args.substr(pos, end - pos);
    const size_t eq = pair.find('=');
    if (eq != std::string::npos) {
      (*out)[pair.substr(0, eq)] = PercentDecode(pair.substr(eq + 1));
    }
    pos = end;
  }
  return true;
}

std::wstring BuildToastXml(const ToastRequest& r) {
  const std::wstring launch =
      BuildActivationArgs(L"activated", r.id, std::string(), r.payload_json);

  std::wstring xml = L"<toast launch=\"" + XmlEscape(launch) +
                     L"\" activationType=\"foreground\"";
  // "reminder" keeps the toast on screen until the user acts; Windows only
  // honors it when the toast has at least one button.
  if (r.kind == "decision" && !r.actions.empty()) {
    xml += L" scenario=\"reminder\"";
  }
  xml += L"><visual><binding template=\"ToastGeneric\">";

  if (!r.icon_path.empty()) {
    xml += L"<image placement=\"appLogoOverride\" hint-crop=\"circle\" src=\"" +
           XmlEscape(FileUri(r.icon_path)) + L"\"/>";
  }
  xml += L"<text>" + XmlEscape(Utf8ToWide(r.title)) + L"</text>";
  if (r.has_progress) {
    xml +=
        L"<progress value=\"{progressValue}\" "
        L"valueStringOverride=\"{progressValueString}\" "
        L"status=\"{progressStatus}\"/>";
  } else if (!r.body.empty()) {
    xml += L"<text>" + XmlEscape(Utf8ToWide(r.body)) + L"</text>";
  }
  if (!r.subtitle.empty()) {
    xml += L"<text placement=\"attribution\">" +
           XmlEscape(Utf8ToWide(r.subtitle)) + L"</text>";
  }
  xml += L"</binding></visual>";

  if (!r.actions.empty()) {
    xml += L"<actions>";
    for (const auto& action : r.actions) {
      const std::wstring args = BuildActivationArgs(
          L"action", r.id, action.id, r.payload_json);
      xml += L"<action content=\"" + XmlEscape(Utf8ToWide(action.title)) +
             L"\" arguments=\"" + XmlEscape(args) + L"\" activationType=\"" +
             (action.foreground ? L"foreground" : L"background") + L"\"/>";
    }
    xml += L"</actions>";
  }

  if (r.silent) xml += L"<audio silent=\"true\"/>";
  xml += L"</toast>";
  return xml;
}

std::wstring FormatProgressValue(double progress) {
  if (progress < 0.0) progress = 0.0;
  if (progress > 1.0) progress = 1.0;
  const int milli = static_cast<int>(progress * 1000.0 + 0.5);
  wchar_t buf[24] = {};
  swprintf_s(buf, L"%d.%03d", milli / 1000, milli % 1000);
  return buf;
}

std::wstring FormatPercent(double progress) {
  if (progress < 0.0) progress = 0.0;
  if (progress > 1.0) progress = 1.0;
  wchar_t buf[24] = {};
  swprintf_s(buf, L"%d%%", static_cast<int>(progress * 100.0 + 0.5));
  return buf;
}

// ---------------------------------------------------------------------------
// WinRT helpers
// ---------------------------------------------------------------------------

template <typename T>
HRESULT GetFactory(const wchar_t* class_name, T** out) {
  const HStringReference class_id(
      class_name, static_cast<unsigned int>(wcslen(class_name)));
  return ::RoGetActivationFactory(class_id.Get(), __uuidof(T),
                                  reinterpret_cast<void**>(out));
}

HRESULT LoadXml(const std::wstring& xml, ComPtr<dom::IXmlDocument>* out) {
  ComPtr<IInspectable> inspectable;
  HRESULT hr = ::RoActivateInstance(
      HStringReference(RuntimeClass_Windows_Data_Xml_Dom_XmlDocument).Get(),
      &inspectable);
  if (FAILED(hr)) return hr;
  ComPtr<dom::IXmlDocument> doc;
  hr = inspectable.As(&doc);
  if (FAILED(hr)) return hr;
  ComPtr<dom::IXmlDocumentIO> io;
  hr = doc.As(&io);
  if (FAILED(hr)) return hr;
  hr = io->LoadXml(
      HStringReference(xml.c_str(), static_cast<unsigned int>(xml.size()))
          .Get());
  if (FAILED(hr)) return hr;
  *out = doc;
  return S_OK;
}

HRESULT MakeProgressData(double progress, const std::wstring& value_string,
                         const std::wstring& status, unsigned int sequence,
                         ComPtr<un::INotificationData>* out) {
  ComPtr<IInspectable> inspectable;
  HRESULT hr = ::RoActivateInstance(
      HStringReference(RuntimeClass_Windows_UI_Notifications_NotificationData)
          .Get(),
      &inspectable);
  if (FAILED(hr)) return hr;
  ComPtr<un::INotificationData> data;
  hr = inspectable.As(&data);
  if (FAILED(hr)) return hr;

  ComPtr<ABI::Windows::Foundation::Collections::IMap<HSTRING, HSTRING>> values;
  hr = data->get_Values(&values);
  if (FAILED(hr)) return hr;

  const std::wstring progress_text = FormatProgressValue(progress);
  boolean replaced = FALSE;
  hr = values->Insert(HStringReference(L"progressValue").Get(),
                      HStringReference(progress_text.c_str(),
                                       static_cast<unsigned int>(
                                           progress_text.size()))
                          .Get(),
                      &replaced);
  if (FAILED(hr)) return hr;
  hr = values->Insert(
      HStringReference(L"progressValueString").Get(),
      HStringReference(value_string.c_str(),
                       static_cast<unsigned int>(value_string.size()))
          .Get(),
      &replaced);
  if (FAILED(hr)) return hr;
  hr = values->Insert(
      HStringReference(L"progressStatus").Get(),
      HStringReference(status.c_str(),
                       static_cast<unsigned int>(status.size()))
          .Get(),
      &replaced);
  if (FAILED(hr)) return hr;

  hr = data->put_SequenceNumber(sequence);
  if (FAILED(hr)) return hr;
  *out = data;
  return S_OK;
}

// ---------------------------------------------------------------------------
// Registration of the toast identity (no installer / shortcut required)
// ---------------------------------------------------------------------------

bool SetRegString(HKEY key, const wchar_t* name, const std::wstring& value) {
  return ::RegSetValueExW(key, name, 0, REG_SZ,
                          reinterpret_cast<const BYTE*>(value.c_str()),
                          static_cast<DWORD>((value.size() + 1) *
                                             sizeof(wchar_t))) == ERROR_SUCCESS;
}

// Registers, under HKCU only:
//   AppUserModelId\<AUMID>   DisplayName / IconUri / CustomActivator
//   CLSID\<activator>\LocalServer32  "<exe>" -ToastActivated
// so Windows can display toasts for this unpackaged app and launch it when a
// toast is clicked while it is not running.
void RegisterToastIdentity() {
  wchar_t exe[MAX_PATH] = {};
  const DWORD len = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) return;
  const std::wstring exe_path(exe, len);

  std::wstring icon_path = exe_path;
  const size_t slash = exe_path.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    const std::wstring candidate = exe_path.substr(0, slash + 1) + L"app_icon.ico";
    if (::GetFileAttributesW(candidate.c_str()) != INVALID_FILE_ATTRIBUTES) {
      icon_path = candidate;
    }
  }

  HKEY key = nullptr;
  const std::wstring aumid_key =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAumid;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, aumid_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    SetRegString(key, L"DisplayName", kDisplayName);
    SetRegString(key, L"IconUri", icon_path);
    SetRegString(key, L"CustomActivator", kActivatorClsidString);
    ::RegCloseKey(key);
  }

  const std::wstring server_key =
      std::wstring(L"Software\\Classes\\CLSID\\") + kActivatorClsidString +
      L"\\LocalServer32";
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, server_key.c_str(), 0, nullptr, 0,
                        KEY_WRITE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    SetRegString(key, nullptr, L"\"" + exe_path + L"\" -ToastActivated");
    ::RegCloseKey(key);
  }
}

// ---------------------------------------------------------------------------
// COM activator (receives toast clicks)
// ---------------------------------------------------------------------------

std::mutex g_manager_mutex;
NativeNotificationManager* g_manager = nullptr;

void DispatchActivation(const std::wstring& args) {
  std::lock_guard<std::mutex> lock(g_manager_mutex);
  if (g_manager != nullptr) g_manager->EnqueueActivation(args);
}

class ToastActivator : public INotificationActivationCallback {
 public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) return E_POINTER;
    if (riid == __uuidof(IUnknown) ||
        riid == __uuidof(INotificationActivationCallback)) {
      *ppv = static_cast<INotificationActivationCallback*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) delete this;
    return static_cast<ULONG>(count);
  }

  HRESULT STDMETHODCALLTYPE Activate(LPCWSTR app_user_model_id,
                                     LPCWSTR invoked_args,
                                     const NOTIFICATION_USER_INPUT_DATA* data,
                                     ULONG data_count) override {
    // Let the app take focus when the user clicked the toast body.
    ::AllowSetForegroundWindow(ASFW_ANY);
    DispatchActivation(invoked_args != nullptr ? std::wstring(invoked_args)
                                               : std::wstring());
    return S_OK;
  }

 private:
  LONG ref_count_ = 1;
};

class ToastActivatorFactory : public IClassFactory {
 public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) return E_POINTER;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IClassFactory)) {
      *ppv = static_cast<IClassFactory*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) delete this;
    return static_cast<ULONG>(count);
  }

  HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer, REFIID riid,
                                           void** ppv) override {
    if (ppv == nullptr) return E_POINTER;
    *ppv = nullptr;
    if (outer != nullptr) return CLASS_E_NOAGGREGATION;
    ToastActivator* activator = new (std::nothrow) ToastActivator();
    if (activator == nullptr) return E_OUTOFMEMORY;
    const HRESULT hr = activator->QueryInterface(riid, ppv);
    activator->Release();
    return hr;
  }

  HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override { return S_OK; }

 private:
  LONG ref_count_ = 1;
};

}  // namespace

// ---------------------------------------------------------------------------
// NativeNotificationManager::Impl
// ---------------------------------------------------------------------------

struct NativeNotificationManager::Impl {
  struct Live {
    ComPtr<un::IToastNotification> toast;
    std::wstring tag;
    std::wstring group;
    std::wstring status;
    unsigned int sequence = 0;
  };

  HWND window = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;

  ComPtr<un::IToastNotificationManagerStatics> manager;
  ComPtr<un::IToastNotifier> notifier;
  bool supported = false;
  DWORD class_cookie = 0;
  bool class_registered = false;

  // Only touched on the platform thread.
  std::map<std::string, Live> live;

  // Shared with the COM activator thread.
  std::mutex mutex;
  std::deque<flutter::EncodableMap> pending;
  bool dart_ready = false;

  ~Impl() {
    if (class_registered) {
      ::CoRevokeClassObject(class_cookie);
      class_registered = false;
    }
  }

  void Init(flutter::BinaryMessenger* messenger) {
    channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
        messenger, "dev.agentos.desktop/notification",
        &flutter::StandardMethodCodec::GetInstance());
    channel->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) { HandleCall(call, std::move(result)); });

    // The activator must be registered before the first toast can be clicked,
    // and (after a cold start by the OS) as early as possible: Windows waits
    // for the class object.
    ToastActivatorFactory* factory = new (std::nothrow) ToastActivatorFactory();
    if (factory != nullptr) {
      const HRESULT hr =
          ::CoRegisterClassObject(kActivatorClsid, factory, CLSCTX_LOCAL_SERVER,
                                  REGCLS_MULTIPLEUSE, &class_cookie);
      class_registered = SUCCEEDED(hr);
      factory->Release();
    }

    HRESULT hr = GetFactory<un::IToastNotificationManagerStatics>(
        RuntimeClass_Windows_UI_Notifications_ToastNotificationManager,
        manager.GetAddressOf());
    if (SUCCEEDED(hr)) {
      hr = manager->CreateToastNotifierWithId(
          HStringReference(kAumid).Get(), notifier.GetAddressOf());
    }
    supported = SUCCEEDED(hr) && notifier != nullptr;
  }

  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    const std::string& method = call.method_name();
    const flutter::EncodableMap* args = nullptr;
    if (call.arguments() != nullptr) {
      args = std::get_if<flutter::EncodableMap>(call.arguments());
    }
    const flutter::EncodableMap empty;
    if (args == nullptr) args = &empty;

    if (method == "initialize") {
      flutter::EncodableMap caps;
      caps[flutter::EncodableValue("supported")] =
          flutter::EncodableValue(supported);
      caps[flutter::EncodableValue("supportsProgressUpdate")] =
          flutter::EncodableValue(supported);
      caps[flutter::EncodableValue("supportsActions")] =
          flutter::EncodableValue(supported);
      result->Success(flutter::EncodableValue(caps));
    } else if (method == "ready") {
      {
        std::lock_guard<std::mutex> lock(mutex);
        dart_ready = true;
      }
      result->Success(flutter::EncodableValue());
      FlushEvents();
    } else if (method == "show") {
      result->Success(flutter::EncodableValue(Show(*args)));
    } else if (method == "update") {
      UpdateProgress(*args);
      result->Success(flutter::EncodableValue());
    } else if (method == "remove") {
      const auto* ids = FindValue(*args, "ids");
      if (ids != nullptr) {
        if (const auto* list = std::get_if<flutter::EncodableList>(ids)) {
          for (const auto& item : *list) {
            if (const auto* id = std::get_if<std::string>(&item)) Remove(*id);
          }
        }
      }
      result->Success(flutter::EncodableValue());
    } else {
      result->NotImplemented();
    }
  }

  std::string Show(const flutter::EncodableMap& args) {
    if (!supported) return "unavailable";

    un::NotificationSetting setting = un::NotificationSetting_Enabled;
    if (SUCCEEDED(notifier->get_Setting(&setting)) &&
        setting != un::NotificationSetting_Enabled) {
      return "denied";
    }

    const ToastRequest request = ParseRequest(args);
    if (request.id.empty()) return "failed";

    ComPtr<dom::IXmlDocument> doc;
    if (FAILED(LoadXml(BuildToastXml(request), &doc))) return "failed";

    ComPtr<un::IToastNotificationFactory> factory;
    if (FAILED(GetFactory<un::IToastNotificationFactory>(
            RuntimeClass_Windows_UI_Notifications_ToastNotification,
            factory.GetAddressOf()))) {
      return "failed";
    }
    ComPtr<un::IToastNotification> toast;
    if (FAILED(factory->CreateToastNotification(doc.Get(), &toast))) {
      return "failed";
    }

    Live entry;
    entry.tag = ClampTag(Utf8ToWide(request.id));
    entry.group = ClampTag(Utf8ToWide(
        request.group_id.empty() ? std::string("agentos") : request.group_id));
    entry.status = Utf8ToWide(request.body);
    entry.sequence = 1;

    // Tag + Group identify the toast, so showing the same id again replaces it
    // and Update()/Remove() can address it later.
    ComPtr<un::IToastNotification2> toast2;
    if (SUCCEEDED(toast.As(&toast2))) {
      toast2->put_Tag(HStringReference(entry.tag.c_str(),
                                       static_cast<unsigned int>(
                                           entry.tag.size()))
                          .Get());
      toast2->put_Group(HStringReference(entry.group.c_str(),
                                         static_cast<unsigned int>(
                                             entry.group.size()))
                            .Get());
    }

    if (request.has_progress) {
      ComPtr<un::INotificationData> data;
      ComPtr<un::IToastNotification4> toast4;
      if (FAILED(MakeProgressData(request.progress,
                                  FormatPercent(request.progress), entry.status,
                                  entry.sequence, &data)) ||
          FAILED(toast.As(&toast4)) || FAILED(toast4->put_Data(data.Get()))) {
        return "failed";
      }
    }

    if (FAILED(notifier->Show(toast.Get()))) return "failed";

    entry.toast = toast;
    live[request.id] = std::move(entry);
    return "delivered";
  }

  void UpdateProgress(const flutter::EncodableMap& args) {
    if (!supported) return;
    const std::string id = GetString(args, "id");
    const auto it = live.find(id);
    if (it == live.end()) return;
    double progress = 0.0;
    if (!GetNumber(args, "progress", &progress)) return;

    ComPtr<un::IToastNotifier2> notifier2;
    if (FAILED(notifier.As(&notifier2))) return;

    Live& entry = it->second;
    std::wstring value_string = Utf8ToWide(GetString(args, "statusText"));
    if (value_string.empty()) value_string = FormatPercent(progress);

    ComPtr<un::INotificationData> data;
    if (FAILED(MakeProgressData(progress, value_string, entry.status,
                                ++entry.sequence, &data))) {
      return;
    }
    un::NotificationUpdateResult update_result = un::NotificationUpdateResult_Failed;
    // The ABI headers rename the tag+group overload of IToastNotifier2::Update to UpdateWithTagAndGroup.
    notifier2->UpdateWithTagAndGroup(
        data.Get(),
        HStringReference(entry.tag.c_str(),
                         static_cast<unsigned int>(entry.tag.size()))
            .Get(),
        HStringReference(entry.group.c_str(),
                         static_cast<unsigned int>(entry.group.size()))
            .Get(),
        &update_result);
  }

  void Remove(const std::string& id) {
    const auto it = live.find(id);
    if (it == live.end()) return;
    Live& entry = it->second;

    if (notifier != nullptr && entry.toast != nullptr) {
      notifier->Hide(entry.toast.Get());
    }
    // Also drop it from the Action Center (the history API takes the AUMID for
    // unpackaged apps).
    ComPtr<un::IToastNotificationManagerStatics2> statics2;
    if (manager != nullptr && SUCCEEDED(manager.As(&statics2))) {
      ComPtr<un::IToastNotificationHistory> history;
      if (SUCCEEDED(statics2->get_History(&history)) && history != nullptr) {
        history->RemoveGroupedTagWithId(
            HStringReference(entry.tag.c_str(),
                             static_cast<unsigned int>(entry.tag.size()))
                .Get(),
            HStringReference(entry.group.c_str(),
                             static_cast<unsigned int>(entry.group.size()))
                .Get(),
            HStringReference(kAumid).Get());
      }
    }
    live.erase(it);
  }

  void FlushEvents() {
    std::deque<flutter::EncodableMap> batch;
    {
      std::lock_guard<std::mutex> lock(mutex);
      if (!dart_ready) return;
      batch.swap(pending);
    }
    for (auto& event : batch) {
      channel->InvokeMethod(
          "onEvent",
          std::make_unique<flutter::EncodableValue>(std::move(event)));
    }
  }
};

// ---------------------------------------------------------------------------
// NativeNotificationManager
// ---------------------------------------------------------------------------

NativeNotificationManager::NativeNotificationManager(
    flutter::BinaryMessenger* messenger, HWND window)
    : impl_(new Impl()) {
  impl_->window = window;
  RegisterToastIdentity();
  {
    std::lock_guard<std::mutex> lock(g_manager_mutex);
    g_manager = this;
  }
  impl_->Init(messenger);
}

NativeNotificationManager::~NativeNotificationManager() {
  {
    std::lock_guard<std::mutex> lock(g_manager_mutex);
    if (g_manager == this) g_manager = nullptr;
  }
  // Impl's destructor revokes the COM class object.
}

void NativeNotificationManager::DrainEvents() { impl_->FlushEvents(); }

void NativeNotificationManager::EnqueueActivation(
    const std::wstring& invoked_args) {
  std::map<std::string, std::string> fields;
  if (!ParseActivationArgs(invoked_args, &fields)) return;

  const auto type_it = fields.find("t");
  const auto id_it = fields.find("i");
  if (type_it == fields.end() || id_it == fields.end()) return;

  flutter::EncodableMap event;
  event[flutter::EncodableValue("type")] = flutter::EncodableValue(
      type_it->second == "action" ? std::string("action")
                                  : std::string("activated"));
  event[flutter::EncodableValue("id")] =
      flutter::EncodableValue(id_it->second);
  const auto action_it = fields.find("a");
  if (action_it != fields.end() && !action_it->second.empty()) {
    event[flutter::EncodableValue("actionId")] =
        flutter::EncodableValue(action_it->second);
  }
  const auto payload_it = fields.find("p");
  if (payload_it != fields.end() && !payload_it->second.empty()) {
    event[flutter::EncodableValue("payloadJSON")] =
        flutter::EncodableValue(payload_it->second);
  }

  {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->pending.push_back(std::move(event));
  }
  // Marshal onto the platform thread; the channel must only be used there.
  ::PostMessage(impl_->window, kNativeNotificationEventMessage, 0, 0);
}
