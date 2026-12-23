#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  frame_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "rusdi/window",
      &flutter::StandardMethodCodec::GetInstance());
  frame_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* dark = std::get_if<bool>(call.arguments());
    if (call.method_name() != "dark" || !dark) {
      result->NotImplemented();
      return;
    }
    BOOL on = *dark;
    DwmSetWindowAttribute(GetHandle(), DWMWA_USE_IMMERSIVE_DARK_MODE, &on, sizeof(on));
    result->Success();
  });

  file_drop_ = new FileDrop(
      flutter_controller_->view()->GetNativeWindow(),
      [this](const char* event, POINT point, const std::vector<std::string>& paths) {
        flutter::EncodableList list(paths.begin(), paths.end());
        frame_->InvokeMethod(
            event, std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                       {flutter::EncodableValue("x"), flutter::EncodableValue(static_cast<int32_t>(point.x))},
                       {flutter::EncodableValue("y"), flutter::EncodableValue(static_cast<int32_t>(point.y))},
                       {flutter::EncodableValue("paths"), flutter::EncodableValue(list)},
                   }));
      });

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
  if (file_drop_) {
    file_drop_->Stop();
    file_drop_->Release();
    file_drop_ = nullptr;
  }
  frame_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
