#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <windows.h>

#include <string>
#include <vector>

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

// Takes a null-terminated wchar_t* encoded in UTF-16 and returns a std::string
// encoded in UTF-8. Returns an empty std::string on failure.
std::string Utf8FromUtf16(const wchar_t* utf16_string);

// Gets the command line arguments passed in as a std::vector<std::string>,
// encoded in UTF-8. Returns an empty std::vector<std::string> on failure.
std::vector<std::string> GetCommandLineArguments();

// 读取上次退出时保存的窗口大小（物理像素）。
// 没有记录、或者记录明显不合理（太小）时返回 false，调用方用自己的默认值。
// 数据只来自 exe 同级 `AppData\config\settings.json` 的顶层 `window` 段，
// 没有任何回退目录，也不读注册表。
bool LoadWindowSize(int* width, int* height);

// 保存窗口大小（物理像素）到 exe 同级 `AppData\config\settings.json` 的顶层
// `window` 段，文件里其余内容（设置、任务、远端）原样保留。写之前会锁住
// `settings.json.lock`，与 Dart 侧的 JsonFileStore 串行化，避免两边基于旧快照
// 互相覆盖。写入失败直接弹框报错，**不回落**到其它目录。
void SaveWindowSize(int width, int height);

// 把窗口居中到它所在显示器的工作区。
void CenterWindow(HWND window);

#endif  // RUNNER_UTILS_H_
