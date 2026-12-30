#ifndef RUNNER_NATIVE_NOTIFICATION_MANAGER_H_
#define RUNNER_NATIVE_NOTIFICATION_MANAGER_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <memory>
#include <string>

// Posted to the top-level window after the COM toast activator queued a user
// action. The window procedure must call NativeNotificationManager::DrainEvents
// on the platform thread when it receives this message.
constexpr UINT kNativeNotificationEventMessage = WM_APP + 0x41;

// Bridges Flutter to Windows toast notifications.
//
// Channel: "dev.agentos.desktop/notification"
//   Dart -> native: initialize / show / update / remove / ready
//   native -> Dart: onEvent  (activated / action)
//
// Implementation notes:
// - Toasts are shown through the WinRT ABI (WRL) so the runner does not need
//   C++/WinRT, and the WinRT headers stay out of every other translation unit.
// - A COM activator (INotificationActivationCallback) registered for this
//   process receives every click, including clicks on toast buttons and clicks
//   after the app was closed (Windows then launches the exe with
//   "-ToastActivated" and waits for the class object).
// - The activation arguments carry the full payload, so a click is still
//   routable after a cold start. Events are queued until Dart calls "ready".
class NativeNotificationManager {
 public:
  NativeNotificationManager(flutter::BinaryMessenger* messenger, HWND window);
  ~NativeNotificationManager();

  NativeNotificationManager(const NativeNotificationManager&) = delete;
  NativeNotificationManager& operator=(const NativeNotificationManager&) =
      delete;

  // Platform thread only: forward queued user events to Dart (if ready).
  void DrainEvents();

  // Any thread: called by the COM activator with the toast's activation
  // arguments. Queues the event and wakes the platform thread.
  void EnqueueActivation(const std::wstring& invoked_args);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_NATIVE_NOTIFICATION_MANAGER_H_
