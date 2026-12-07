#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <stdlib.h>
#include <windows.h>

#include <iostream>
#include <string>
#include <vector>

namespace {

// 窗口尺寸**单独一份文件**：`<exe 目录>\AppData\config\window.json`。
//
// 为什么不塞进 settings.json：那份文件由 Dart 侧（JsonFileStore）整份读改写成，
// runner 再来改其中一段，两边就会互相盖掉对方的改动——窗口缩放结束的一瞬间
// 正好有设置在保存，用户刚改的设置就没了。这份文件只有 runner 读写，不存在
// 竞争。
//
// 装到 `Program Files` 这类只读位置时 exe 同级写不进去，退到
// `%LOCALAPPDATA%\QBackup`：窗口尺寸是纯本机 UI 状态，不参与备份，落在这里
// 也不会跟 Dart 的数据根打架。
constexpr const wchar_t kDataFolder[] = L"AppData";
constexpr const wchar_t kConfigFolder[] = L"config";
constexpr const wchar_t kWindowFileName[] = L"window.json";
constexpr const wchar_t kFallbackFolderName[] = L"QBackup";

const std::string::size_type kNotFound = std::string::npos;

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

// <exe 目录>\AppData\config；取不到 exe 路径时返回空串。
std::wstring PrimaryWindowDirectory() {
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return std::wstring();
  }
  return dir + kDataFolder + L"\\" + kConfigFolder;
}

// %LOCALAPPDATA%\QBackup；环境变量缺失时返回空串。
std::wstring FallbackWindowDirectory() {
  // GetEnvironmentVariableW 没有 _wgetenv 的 C4996 弃用告警：CI 把告警当错误。
  const DWORD size = ::GetEnvironmentVariableW(L"LOCALAPPDATA", nullptr, 0);
  if (size == 0) {
    return std::wstring();
  }
  std::wstring local(size, L'\0');
  const DWORD written = ::GetEnvironmentVariableW(
      L"LOCALAPPDATA", local.data(), size);
  if (written == 0 || written >= size) {
    return std::wstring();
  }
  local.resize(written);
  return local + L"\\" + kFallbackFolderName;
}

// 逐级建目录（CreateDirectory 不会自动建父级）。
void EnsureDirectory(const std::wstring& path) {
  if (path.empty()) {
    return;
  }
  ::CreateDirectoryW(path.c_str(), nullptr);
}

bool IsSpace(char c) {
  return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

size_t SkipSpace(const std::string& text, size_t pos) {
  while (pos < text.size() && IsSpace(text[pos])) {
    ++pos;
  }
  return pos;
}

// 整个文件读进内存；不存在或超过上限（8MB）返回 false。
bool ReadFileText(const std::wstring& path, std::string* out) {
  // 允许别人同时读写：文件可能正被替换。
  HANDLE file = ::CreateFileW(
      path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER size{};
  if (!::GetFileSizeEx(file, &size) || size.QuadPart < 0 ||
      size.QuadPart > (8 << 20)) {
    ::CloseHandle(file);
    return false;
  }
  out->resize(static_cast<size_t>(size.QuadPart));
  DWORD read = 0;
  const BOOL ok =
      out->empty()
          ? TRUE
          : ::ReadFile(file, &(*out)[0], static_cast<DWORD>(out->size()),
                       &read, nullptr);
  ::CloseHandle(file);
  if (!ok) {
    return false;
  }
  out->resize(read);
  return true;
}

// 跳过 UTF-8 BOM：用户手改过文件时可能会带上。
size_t SkipBom(const std::string& text) {
  if (text.size() >= 3 && static_cast<unsigned char>(text[0]) == 0xEF &&
      static_cast<unsigned char>(text[1]) == 0xBB &&
      static_cast<unsigned char>(text[2]) == 0xBF) {
    return 3;
  }
  return 0;
}

// 从 [from, ...) 找 "key" 的值起点：跳过空白后必须紧跟 ':'，否则继续往后找。
size_t FindMemberValue(const std::string& text, const char* key, size_t from) {
  const std::string quoted = std::string("\"") + key + "\"";
  size_t pos = from;
  while ((pos = text.find(quoted, pos)) != kNotFound) {
    const size_t cursor = SkipSpace(text, pos + quoted.size());
    if (cursor < text.size() && text[cursor] == ':') {
      return SkipSpace(text, cursor + 1);
    }
    pos += quoted.size();
  }
  return kNotFound;
}

// 在 [begin, end) 内读一个正整数成员；没有或不是数字返回 0。
int ReadPositiveInt(const std::string& text, size_t begin, size_t end,
                    const char* key) {
  size_t pos = FindMemberValue(text, key, begin);
  if (pos == kNotFound || pos >= end) {
    return 0;
  }
  int value = 0;
  bool has_digit = false;
  while (pos < end && text[pos] >= '0' && text[pos] <= '9') {
    value = value * 10 + (text[pos] - '0');
    has_digit = true;
    ++pos;
  }
  return has_digit ? value : 0;
}

// 先写 .tmp 再整体替换：写到一半崩掉不会留下半个文件。
bool WriteTextAtomically(const std::wstring& path, const std::string& text) {
  const std::wstring tmp = path + L".tmp";
  HANDLE file = ::CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    // 装到只读目录时写不进去：记不住尺寸不该影响退出。
    return false;
  }
  DWORD written = 0;
  const BOOL ok =
      text.empty() ? TRUE
                   : ::WriteFile(file, text.data(),
                                 static_cast<DWORD>(text.size()), &written,
                                 nullptr);
  ::CloseHandle(file);
  if (!ok || !::MoveFileExW(tmp.c_str(), path.c_str(),
                            MOVEFILE_REPLACE_EXISTING |
                                MOVEFILE_WRITE_THROUGH)) {
    ::DeleteFileW(tmp.c_str());
    return false;
  }
  return true;
}

// 候选目录：先 exe 同级，再 %LOCALAPPDATA%。
std::vector<std::wstring> WindowDirectories() {
  std::vector<std::wstring> dirs;
  const std::wstring primary = PrimaryWindowDirectory();
  if (!primary.empty()) {
    dirs.push_back(primary);
  }
  const std::wstring fallback = FallbackWindowDirectory();
  if (!fallback.empty()) {
    dirs.push_back(fallback);
  }
  return dirs;
}

}  // namespace

bool LoadWindowSize(int* width, int* height) {
  if (width == nullptr || height == nullptr) {
    return false;
  }
  // 只读不建目录：没有记录就用默认尺寸，别为了读一个尺寸去动安装目录。
  for (const std::wstring& dir : WindowDirectories()) {
    std::string text;
    if (!ReadFileText(dir + L"\\" + kWindowFileName, &text)) {
      continue;
    }
    const size_t base = SkipBom(text);
    const int saved_width = ReadPositiveInt(text, base, text.size(), "width");
    const int saved_height = ReadPositiveInt(text, base, text.size(), "height");
    // 太小或者大得离谱（换了显示器/分辨率）就当没有记录，用默认尺寸。
    if (saved_width < 320 || saved_height < 240 || saved_width > 20000 ||
        saved_height > 20000) {
      continue;
    }
    *width = saved_width;
    *height = saved_height;
    return true;
  }
  return false;
}

void SaveWindowSize(int width, int height) {
  if (width <= 0 || height <= 0) {
    return;
  }
  const std::string text = "{\n  \"width\": " + std::to_string(width) +
                           ",\n  \"height\": " + std::to_string(height) +
                           "\n}\n";
  const std::wstring exe_dir = ExecutableDirectory();
  for (const std::wstring& dir : WindowDirectories()) {
    // 主位置要先补出 AppData 与 config 两层；回落位置只有一层。
    if (!exe_dir.empty() && dir.rfind(exe_dir, 0) == 0) {
      EnsureDirectory(exe_dir + kDataFolder);
      EnsureDirectory(exe_dir + kDataFolder + L"\\" + kConfigFolder);
    } else {
      EnsureDirectory(dir);
    }
    if (WriteTextAtomically(dir + L"\\" + kWindowFileName, text)) {
      return;
    }
  }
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
