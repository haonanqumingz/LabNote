#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Older builds use this same notebook but do not understand v0.2 deletions.
  if (HWND other = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"LabNote")) {
    ::ShowWindow(other, SW_RESTORE);
    ::SetForegroundWindow(other);
    ::MessageBoxW(other,
                  L"\u5df2\u6709 LabNote \u7a97\u53e3\u6253\u5f00\u3002\n"
                  L"\u5982\u9700\u66f4\u65b0\uff0c\u8bf7\u5148\u4fdd\u5b58\u5e76\u9000\u51fa\u65e7\u7248\uff0c\u518d\u542f\u52a8\u65b0\u7248\u3002",
                  L"LabNote", MB_OK | MB_ICONINFORMATION);
    return EXIT_SUCCESS;
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"LabNote", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
