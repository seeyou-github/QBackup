#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>
#include <string>

namespace {

// 数据目录跟 Dart 侧（lib/core/app_paths.dart）保持一致：
// <exe 目录>\AppData\config\settings.json。**不写注册表**——应用的全部状态
// 都留在自己的目录里，用户拷走 exe 旁边的 AppData 就是完整的一份配置。
//
// 这个文件平时由 Dart 侧（JsonFileStore）整份写；这里只负责 window 这一段：
// 启动时读出来定初始尺寸，关闭/缩放结束时把新尺寸写回去，其余内容原样保留。
constexpr const wchar_t kDataFolder[] = L"AppData";
constexpr const wchar_t kConfigFolder[] = L"config";
constexpr const wchar_t kSettingsFileName[] = L"settings.json";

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

// <exe 目录>\AppData\config\settings.json；取不到 exe 路径时返回空串。
std::wstring SettingsFilePath() {
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return std::wstring();
  }
  return dir + kDataFolder + L"\\" + kConfigFolder + L"\\" + kSettingsFileName;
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
  // 允许别人同时读写：Dart 侧可能正在替换这个文件。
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

// 跳过 UTF-8 BOM：用户用记事本改过文件时可能会带上。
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

// 从 open（指向 '{'）起做括号配对，返回匹配的 '}' 下标。
// window 段里只有数字，不涉及字符串转义，按字符计数即可。
size_t MatchBrace(const std::string& text, size_t open) {
  int depth = 0;
  for (size_t i = open; i < text.size(); ++i) {
    if (text[i] == '{') {
      ++depth;
    } else if (text[i] == '}') {
      --depth;
      if (depth == 0) {
        return i;
      }
    }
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

// 先写 .tmp 再整体替换：写到一半崩掉不会留下半个配置文件。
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

}  // namespace

bool LoadWindowSize(int* width, int* height) {
  if (width == nullptr || height == nullptr) {
    return false;
  }
  const std::wstring path = SettingsFilePath();
  if (path.empty()) {
    return false;
  }
  std::string text;
  if (!ReadFileText(path, &text)) {
    return false;
  }
  const size_t base = SkipBom(text);
  const size_t value = FindMemberValue(text, "window", base);
  if (value == kNotFound || value >= text.size() || text[value] != '{') {
    return false;
  }
  const size_t close = MatchBrace(text, value);
  if (close == kNotFound) {
    return false;
  }
  const int saved_width = ReadPositiveInt(text, value, close, "width");
  const int saved_height = ReadPositiveInt(text, value, close, "height");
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
  const std::wstring path = SettingsFilePath();
  if (path.empty()) {
    return;
  }
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return;
  }
  EnsureDirectory(dir + kDataFolder);
  EnsureDirectory(dir + kDataFolder + L"\\" + kConfigFolder);

  const std::string block = "{\n    \"width\": " + std::to_string(width) +
                            ",\n    \"height\": " + std::to_string(height) +
                            "\n  }";
  std::string text;
  const bool existing = ReadFileText(path, &text);
  const size_t base = existing ? SkipBom(text) : 0;

  if (!existing || SkipSpace(text, base) == text.size()) {
    // Dart 还没写过配置文件（首次启动或文件为空）：起一份最小的，
    // 之后 Dart 写设置时会在这个基础上补齐其它段。
    text = std::string("{\n  \"version\": 1,\n  \"window\": ") + block + "\n}\n";
  } else {
    const size_t value = FindMemberValue(text, "window", base);
    const size_t close = (value != kNotFound && value < text.size() &&
                          text[value] == '{')
                             ? MatchBrace(text, value)
                             : kNotFound;
    if (close != kNotFound) {
      text.replace(value, close - value + 1, block);
    } else {
      // 还没有 window 段：插到顶层对象的开头，保证它是第一个成员——
      // 下次读取取到的就是这个，不会跟设置里的同名字段混淆。
      const size_t brace = text.find('{', base);
      if (brace == kNotFound) {
        return;
      }
      const size_t next = SkipSpace(text, brace + 1);
      const bool empty = next < text.size() && text[next] == '}';
      const std::string member =
          empty ? std::string("\n  \"window\": ") + block + "\n"
                : std::string("\n  \"window\": ") + block + ",";
      text.insert(brace + 1, member);
    }
  }
  WriteTextAtomically(path, text);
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
