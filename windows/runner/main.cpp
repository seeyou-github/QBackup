#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  // Windows 上的 Impeller 还在打磨：首帧要现场编译渲染管线，冷启动明显更慢，
  // 还伴随闪烁/黑屏（flutter#188635、#191050、#191069）。参考 PiliPlus 的做法
  // 关掉它，退回 Skia——首帧快、显示稳定。
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // 命令行模式全程无窗口：既不响应 ready，也不启兜底显示定时器。
  bool cli_mode = false;
  for (const auto& argument : command_line_arguments) {
    if (argument == "--cli") {
      cli_mode = true;
      break;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.set_cli_mode(cli_mode);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);

  // 恢复上次的窗口大小（物理像素）。Win32Window::Create 会按 DPI 缩放逻辑尺寸，
  // 所以这里先按主显示器的缩放比例换回逻辑像素，不然 150% 缩放下会越开越大。
  int saved_width = 0;
  int saved_height = 0;
  if (LoadWindowSize(&saved_width, &saved_height)) {
    const POINT primary_point{0, 0};
    UINT dpi = FlutterDesktopGetDpiForMonitor(
        ::MonitorFromPoint(primary_point, MONITOR_DEFAULTTOPRIMARY));
    const double scale = dpi / 96.0;
    const double logical_width = scale > 0 ? saved_width / scale : saved_width;
    const double logical_height =
        scale > 0 ? saved_height / scale : saved_height;
    size = Win32Window::Size(static_cast<unsigned int>(logical_width),
                             static_cast<unsigned int>(logical_height));
  }

  if (!window.Create(L"QBackup", origin, size)) {
    return EXIT_FAILURE;
  }
  // 启动时居中到当前显示器工作区（窗口此时还没显示，移动不会闪）。
  CenterWindow(window.GetHandle());
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
