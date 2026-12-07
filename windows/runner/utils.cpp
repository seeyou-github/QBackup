#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>
#include <string>

namespace {

// 数据目录跟 Dart 侧（lib/core/app_paths.dart）保持一致：
// <exe 目录>\AppData\config\window.ini。**不写注册表**——应用的全部状态
// 都留在自己的目录里，用户拷走 exe 旁边的 AppData 就是完整的一份配置。
constexpr const wchar_t kDataFolder[] = L"AppData";
constexpr const wchar_t kConfigFolder[] = L"config";
constexpr const wchar_t kWindowFileName[] = L"window.ini";

// <exe 目录>；取不到时返回空串。
std::wstring ExecutableDirectory() {
  wchar_t buffer[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, buffer, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return std::wstring();
  }
  std::wstring path(buffer, length);
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return std::wstring();
  }
  return path.substr(0, slash + 1);
}

// <exe 目录>\AppData\config\window.ini；取不到 exe 路径时返回空串。
std::wstring WindowSizeFilePath() {
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return std::wstring();
  }
  return dir + kDataFolder + L"\\" + kConfigFolder + L"\\" + kWindowFileName;
}

// 逐级建目录（CreateDirectory 不会自动建父级）。
void EnsureDirectory(const std::wstring& path) {
  if (path.empty()) {
    return;
  }
  ::CreateDirectoryW(path.c_str(), nullptr);
}

// 从 "width=1280\nheight=720\n" 里取一个值；没有该键时返回 0。
int ParseIniValue(const std::string& text, const char* key) {
  const std::string prefix = std::string(key) + '=';
  const size_t start = text.find(prefix);
  if (start == std::string::npos) {
    return 0;
  }
  size_t cursor = start + prefix.size();
  int value = 0;
  bool has_digit = false;
  while (cursor < text.size() && text[cursor] >= '0' && text[cursor] <= '9') {
    value = value * 10 + (text[cursor] - '0');
    has_digit = true;
    ++cursor;
  }
  return has_digit ? value : 0;
}

}  // namespace

bool LoadWindowSize(int* width, int* height) {
  if (width == nullptr || height == nullptr) {
    return false;
  }
  const std::wstring path = WindowSizeFilePath();
  if (path.empty()) {
    return false;
  }
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ,
                              nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                              nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  char buffer[128] = {0};
  DWORD read = 0;
  const BOOL ok = ::ReadFile(file, buffer, sizeof(buffer) - 1, &read, nullptr);
  ::CloseHandle(file);
  if (!ok) {
    return false;
  }
  const std::string text(buffer, read);
  const int saved_width = ParseIniValue(text, "width");
  const int saved_height = ParseIniValue(text, "height");
  // 太小或者大得离谱（换了显示器/分辨率）就当没有记录，用默认尺寸。
  if (saved_width < 320 || saved_height < 240 || saved_width > 20000 ||
      saved_height > 20000) {
    return false;
  }
  *width = saved_width;
  *height = saved_height;
  return true;
}

void SaveWindowSize(int width, int height) {
  if (width <= 0 || height <= 0) {
    return;
  }
  const std::wstring path = WindowSizeFilePath();
  if (path.empty()) {
    return;
  }
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return;
  }
  EnsureDirectory(dir + kDataFolder);
  EnsureDirectory(dir + kDataFolder + L"\\" + kConfigFolder);

  const std::string text = "width=" + std::to_string(width) + "\nheight=" +
                           std::to_string(height) + "\n";
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    // 装到只读目录时写不进去：记不住尺寸不该影响退出。
    return;
  }
  DWORD written = 0;
  ::WriteFile(file, text.c_str(), static_cast<DWORD>(text.size()), &written,
              nullptr);
  ::CloseHandle(file);
}

void CenterWindow(HWND window) {
  if (window == nullptr) {
    return;
  }
  RECT rect;
  if (!::GetWindowRect(window, &rect)) {
    return;
  }
  HMONITOR monitor = ::MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(MONITORINFO);
  if (!::GetMonitorInfo(monitor, &info)) {
    return;
  }
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  const int work_width = info.rcWork.right - info.rcWork.left;
  const int work_height = info.rcWork.bottom - info.rcWork.top;
  const int x = info.rcWork.left + (work_width - width) / 2;
  const int y = info.rcWork.top + (work_height - height) / 2;
  ::SetWindowPos(window, nullptr, x, y, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}
