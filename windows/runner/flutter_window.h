#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // 命令行模式（`--cli`）：全程不显示窗口，也不启兜底显示定时器。
  void set_cli_mode(bool value) { cli_mode_ = value; }

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // `app.qbackup/window`：Dart 侧首帧画完后调 ready，这时才真正显示窗口。
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // 兜底显示定时器：Dart 侧出问题（崩溃/老版本）时窗口也必须出现。
  static constexpr UINT_PTR kShowFallbackTimer = 0x5142;

  bool cli_mode_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
