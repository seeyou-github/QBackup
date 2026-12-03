#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

namespace {

// 窗口尺寸存这里，跟窗口主题偏好一样放在当前用户下，不需要额外权限。
constexpr const wchar_t kWindowRegKey[] = L"Software\\QBackup\\Window";

}  // namespace

bool LoadWindowSize(int* width, int* height) {
  if (width == nullptr || height == nullptr) {
    return false;
  }
  DWORD saved_width = 0;
  DWORD saved_height = 0;
  DWORD size = sizeof(DWORD);
  if (::RegGetValueW(HKEY_CURRENT_USER, kWindowRegKey, L"Width",
                     RRF_RT_REG_DWORD, nullptr, &saved_width,
                     &size) != ERROR_SUCCESS) {
    return false;
  }
  size = sizeof(DWORD);
  if (::RegGetValueW(HKEY_CURRENT_USER, kWindowRegKey, L"Height",
                     RRF_RT_REG_DWORD, nullptr, &saved_height,
                     &size) != ERROR_SUCCESS) {
    return false;
  }
  // 太小或者大得离谱（换了显示器/分辨率）就当没有记录，用默认尺寸。
  if (saved_width < 320 || saved_height < 240 || saved_width > 20000 ||
      saved_height > 20000) {
    return false;
  }
  *width = static_cast<int>(saved_width);
  *height = static_cast<int>(saved_height);
  return true;
}

void SaveWindowSize(int width, int height) {
  if (width <= 0 || height <= 0) {
    return;
  }
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kWindowRegKey, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return;
  }
  DWORD value = static_cast<DWORD>(width);
  ::RegSetValueExW(key, L"Width", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&value), sizeof(value));
  value = static_cast<DWORD>(height);
  ::RegSetValueExW(key, L"Height", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&value), sizeof(value));
  ::RegCloseKey(key);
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
