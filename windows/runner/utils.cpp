#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <wchar.h>
#include <windows.h>

#include <iostream>
#include <string>
#include <vector>

namespace {

// 窗口尺寸存在 `settings.json` 的顶层 `window` 段：
// `<exe 目录>\AppData\config\settings.json`。
//
// 这份文件由两边共同维护：
// - Dart 侧（JsonFileStore）整份读改写设置 / 任务 / 远端 / 排除规则；
// - runner 只在窗口缩放 / 关闭结束时替换 `window` 段，其余成员原样保留。
//
// 两边都是「读整份 → 改自己那段 → 写 .tmp → rename」，所以必须用同一把锁
// （`settings.json.lock`）串行化；否则一方基于旧快照写回，就会把另一方刚保存
// 的改动盖掉。Dart 侧在 `JsonFileStore` 的跨进程锁里用同名锁文件。
//
// 数据只写 exe 同级的 `AppData`，**没有任何回退目录**：exe 所在位置不可写时
// 保存失败，直接弹框告知用户，绝不往系统目录里建文件。
constexpr const wchar_t kDataFolder[] = L"AppData";
constexpr const wchar_t kConfigFolder[] = L"config";
constexpr const wchar_t kSettingsFileName[] = L"settings.json";
constexpr const wchar_t kLockSuffix[] = L".lock";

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
std::wstring SettingsPath() {
  const std::wstring dir = ExecutableDirectory();
  if (dir.empty()) {
    return std::wstring();
  }
  return dir + kDataFolder + L"\\" + kConfigFolder + L"\\" +
         kSettingsFileName;
}

// 文件所在目录；没有分隔符时返回空串。
std::wstring ParentDirectory(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return std::wstring();
  }
  return path.substr(0, slash);
}

// 逐级建目录（CreateDirectory 不会自动建父级）。
void EnsureDirectoryTree(const std::wstring& path) {
  if (path.empty()) {
    return;
  }
  size_t start = 0;
  // 盘符（C:\）与 UNC 前缀（\\server\share）是现成的根，不能去创建。
  if (path.size() >= 2 && path[1] == L':') {
    start = 3;
  } else if (path.size() >= 2 && path[0] == L'\\' && path[1] == L'\\') {
    const size_t server = path.find(L'\\', 2);
    if (server == kNotFound) {
      return;
    }
    const size_t share = path.find(L'\\', server + 1);
    start = share == kNotFound ? path.size() : share + 1;
  }
  for (size_t i = start; i < path.size(); ++i) {
    if ((path[i] == L'\\' || path[i] == L'/') && i > start) {
      ::CreateDirectoryW(path.substr(0, i).c_str(), nullptr);
    }
  }
  ::CreateDirectoryW(path.c_str(), nullptr);
}

// 打开并独占锁定 settings.json.lock；失败返回 INVALID_HANDLE_VALUE。
// 拿不到锁也继续写：记不住窗口尺寸不该影响退出，只是会退回到无锁行为。
HANDLE AcquireSettingsLock(const std::wstring& settings_path) {
  const std::wstring lock_path = settings_path + kLockSuffix;
  HANDLE file = ::CreateFileW(
      lock_path.c_str(), GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_ALWAYS,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return INVALID_HANDLE_VALUE;
  }
  OVERLAPPED overlapped{};
  if (!::LockFileEx(file, LOCKFILE_EXCLUSIVE_LOCK, 0, MAXDWORD, MAXDWORD,
                    &overlapped)) {
    ::CloseHandle(file);
    return INVALID_HANDLE_VALUE;
  }
  return file;
}

void ReleaseSettingsLock(HANDLE file) {
  if (file == INVALID_HANDLE_VALUE) {
    return;
  }
  OVERLAPPED overlapped{};
  ::UnlockFileEx(file, 0, MAXDWORD, MAXDWORD, &overlapped);
  ::CloseHandle(file);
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
// 只用于已经圈定范围的小对象（window 块），顶层成员请用下面的函数。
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

// 在顶层对象里找 "key" 的值起点。
//
// 必须按深度匹配：`settings` 段里也可能有叫 `window` 的字符串设置，
// 按纯文本搜会误伤。字符串本身也跳过，值里带 `"window":` 不算成员。
size_t FindTopLevelMemberValue(const std::string& text, const char* key,
                               size_t from) {
  const size_t brace = text.find('{', from);
  if (brace == kNotFound) {
    return kNotFound;
  }
  const std::string expected(key);
  int depth = 0;
  bool expect_key = true;
  for (size_t i = brace; i < text.size(); ++i) {
    const char c = text[i];
    if (c == '"') {
      // 读完整字符串（键或值），处理反斜杠转义。
      std::string decoded;
      size_t end = i + 1;
      bool escaped = false;
      for (; end < text.size(); ++end) {
        const char ch = text[end];
        if (escaped) {
          decoded.push_back(ch);
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          break;
        } else {
          decoded.push_back(ch);
        }
      }
      if (end >= text.size()) {
        return kNotFound;
      }
      if (depth == 1 && expect_key) {
        const size_t colon = SkipSpace(text, end + 1);
        if (colon < text.size() && text[colon] == ':') {
          if (decoded == expected) {
            return SkipSpace(text, colon + 1);
          }
          expect_key = false;
        }
      }
      i = end;
      continue;
    }
    if (c == '{') {
      ++depth;
    } else if (c == '}') {
      --depth;
      if (depth == 0) {
        return kNotFound;
      }
    } else if (c == ',' && depth == 1) {
      expect_key = true;
    }
  }
  return kNotFound;
}

// 从 open（指向 '{'）起做括号配对，返回匹配的 '}' 下标。
// 跳过字符串内容：`{"name": "}"}` 里引号中的 '}' 不算结束。
size_t MatchBrace(const std::string& text, size_t open) {
  int depth = 0;
  bool in_string = false;
  bool escaped = false;
  for (size_t i = open; i < text.size(); ++i) {
    const char c = text[i];
    if (in_string) {
      if (escaped) {
        escaped = false;
      } else if (c == '\\') {
        escaped = true;
      } else if (c == '"') {
        in_string = false;
      }
      continue;
    }
    if (c == '"') {
      in_string = true;
    } else if (c == '{') {
      ++depth;
    } else if (c == '}') {
      --depth;
      if (depth == 0) {
        return i;
      }
    }
  }
  return kNotFound;
}

// 从 value（指向非空白字符）起返回该 JSON 值的结束下标（不含）。
// 用来替换位置已知、但类型不对的顶层值；覆盖字符串、数字、字面量、
// 对象与数组。找不到合法结束（文件被改坏）返回 kNotFound。
size_t FindValueEnd(const std::string& text, size_t value) {
  if (value >= text.size()) {
    return kNotFound;
  }
  const char first = text[value];
  if (first == '"') {
    bool escaped = false;
    for (size_t i = value + 1; i < text.size(); ++i) {
      if (escaped) {
        escaped = false;
      } else if (text[i] == '\\') {
        escaped = true;
      } else if (text[i] == '"') {
        return i + 1;
      }
    }
    return kNotFound;
  }
  if (first == '{' || first == '[') {
    const char open = first;
    const char close = first == '{' ? '}' : ']';
    int depth = 0;
    bool in_string = false;
    bool escaped = false;
    for (size_t i = value; i < text.size(); ++i) {
      const char c = text[i];
      if (in_string) {
        if (escaped) {
          escaped = false;
        } else if (c == '\\') {
          escaped = true;
        } else if (c == '"') {
          in_string = false;
        }
        continue;
      }
      if (c == '"') {
        in_string = true;
      } else if (c == open) {
        ++depth;
      } else if (c == close) {
        --depth;
        if (depth == 0) {
          return i + 1;
        }
      }
    }
    return kNotFound;
  }
  size_t i = value;
  while (i < text.size() && text[i] != ',' && text[i] != '}' &&
         text[i] != ']' && !IsSpace(text[i])) {
    ++i;
  }
  return i > value ? i : kNotFound;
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

// 把 path 的顶层 `window` 段替换成新尺寸；文件不存在或为空时起一份最小的。
bool SaveWindowSizeTo(const std::wstring& path, int width, int height) {
  if (path.empty()) {
    return false;
  }
  EnsureDirectoryTree(ParentDirectory(path));
  HANDLE lock = AcquireSettingsLock(path);

  const std::string block = "{\n    \"width\": " + std::to_string(width) +
                            ",\n    \"height\": " + std::to_string(height) +
                            "\n  }";
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  const DWORD attributes_error = ::GetLastError();
  const bool missing =
      attributes == INVALID_FILE_ATTRIBUTES &&
      (attributes_error == ERROR_FILE_NOT_FOUND ||
       attributes_error == ERROR_PATH_NOT_FOUND);

  std::string text;
  const bool read_ok = ReadFileText(path, &text);
  if (!read_ok && !missing) {
    // 文件在但读不出来（被别的进程独占、超过大小上限…）：绝不能当成空文件，
    // 否则会用一份最小的 JSON 盖掉用户全部设置。这次不写，退出照常。
    ReleaseSettingsLock(lock);
    return false;
  }
  const bool existing = read_ok;
  const size_t base = existing ? SkipBom(text) : 0;

  if (!existing || SkipSpace(text, base) == text.size()) {
    // Dart 还没写过配置文件（首次启动或文件为空）：起一份最小的，
    // 之后 Dart 写设置时会在这个基础上补齐其它段。
    text = std::string("{\n  \"version\": 1,\n  \"window\": ") + block +
           "\n}\n";
  } else {
    const size_t value = FindTopLevelMemberValue(text, "window", base);
    if (value != kNotFound) {
      const bool is_object = value < text.size() && text[value] == '{';
      const size_t end = is_object ? MatchBrace(text, value)
                                   : FindValueEnd(text, value);
      if (end == kNotFound) {
        // 文件被改坏（字符串/对象没闭合）：这次不写，别在坏文件上再叠一层。
        ReleaseSettingsLock(lock);
        return false;
      }
      // 顶层已有 window：无论旧值是不是对象都整段替换。写重复键不行——
      // Dart 的 jsonDecode 取最后一个，重复键会让它继续读到旧值。
      const size_t length = (is_object ? end + 1 : end) - value;
      text.replace(value, length, block);
    } else {
      // 还没有 window 段：插到顶层对象的开头，改动最小；Dart 写回时保持键序。
      const size_t brace = text.find('{', base);
      if (brace == kNotFound) {
        ReleaseSettingsLock(lock);
        return false;
      }
      const size_t next = SkipSpace(text, brace + 1);
      const bool empty = next < text.size() && text[next] == '}';
      const std::string member =
          empty ? std::string("\n  \"window\": ") + block + "\n"
                : std::string("\n  \"window\": ") + block + ",";
      text.insert(brace + 1, member);
    }
  }

  const bool ok = WriteTextAtomically(path, text);
  ReleaseSettingsLock(lock);
  return ok;
}

// 写失败时只提示一次：只读目录下每次拖动窗口结束都会失败，反复弹框没法用。
void ReportSaveFailure(const std::wstring& path) {
  static bool reported = false;
  if (reported) {
    return;
  }
  reported = true;
  const std::wstring target =
      path.empty() ? L"(application folder not found)" : path;
  const std::wstring message =
      L"Could not save the window size. Make sure the application folder is "
      L"writable:\n" +
      target;
  ::MessageBoxW(nullptr, message.c_str(), L"QBackup",
                MB_OK | MB_ICONERROR | MB_SETFOREGROUND);
}

}  // namespace

bool LoadWindowSize(int* width, int* height) {
  if (width == nullptr || height == nullptr) {
    return false;
  }
  // 只读不建目录：没有记录就用默认尺寸，别为了读一个尺寸去动安装目录。
  const std::wstring path = SettingsPath();
  if (path.empty()) {
    return false;
  }
  std::string text;
  if (!ReadFileText(path, &text)) {
    return false;
  }
  const size_t base = SkipBom(text);
  const size_t value = FindTopLevelMemberValue(text, "window", base);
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
  const std::wstring path = SettingsPath();
  if (path.empty() || !SaveWindowSizeTo(path, width, height)) {
    ReportSaveFailure(path);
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
