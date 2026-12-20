#include "flutter_window.h"

#include <optional>
#include <chrono>
#include <cstdio>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool keep_running)
    : project_(project), keep_running_(keep_running) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  const auto start = std::chrono::steady_clock::now();
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  const auto ready = std::chrono::steady_clock::now();
  RegisterPlugins(flutter_controller_->engine());
  const auto finish = std::chrono::steady_clock::now();
  wchar_t profile[2] = {};
  if (GetEnvironmentVariableW(L"GETMAN_PROFILE_STARTUP", profile, 2) == 1 &&
      profile[0] == L'1') {
    using namespace std::chrono;
    std::fprintf(stderr, "Getman startup window_us=%lld plugins_us=%lld\n",
                 duration_cast<microseconds>(ready - start).count(),
                 duration_cast<microseconds>(finish - ready).count());
  }
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Leave WM_CLOSE and session termination to Flutter for normal flushing.
  if (keep_running_ && message == WM_SYSCOMMAND &&
      (wparam & 0xFFF0) == SC_CLOSE && !(GetKeyState(VK_SHIFT) & 0x8000)) {
    ShowWindow(hwnd, SW_MINIMIZE);
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
