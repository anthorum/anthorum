#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One app per user session: two copies sync and index the same vault
  // side by side (found 2026-12-10: four copies on the Studio). A second
  // start brings the running window forward instead.
  ::CreateMutexW(nullptr, TRUE, L"Local\\TyLog.SingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // A double-clicked .tylogshare while TyLog runs: hand the path to the
    // running app through its open inbox (lib/open_requests.dart).
    std::vector<std::string> arguments = GetCommandLineArguments();
    wchar_t local[MAX_PATH];
    DWORD length = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (!arguments.empty() && length > 0 && length < MAX_PATH) {
      std::wstring folder = std::wstring(local) + L"\\TyLog";
      ::CreateDirectoryW(folder.c_str(), nullptr);
      folder += L"\\open-inbox";
      ::CreateDirectoryW(folder.c_str(), nullptr);
      std::wstring file = folder + L"\\" +
                          std::to_wstring(::GetTickCount64()) + L".txt";
      HANDLE handle = ::CreateFileW(file.c_str(), GENERIC_WRITE, 0, nullptr,
                                    CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (handle != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        ::WriteFile(handle, arguments[0].data(),
                    static_cast<DWORD>(arguments[0].size()), &written, nullptr);
        ::CloseHandle(handle);
      }
    }
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"TyLog");
    if (existing) {
      // Closed to the tray, the window is hidden rather than minimised.
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else if (!::IsWindowVisible(existing)) {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::SetForegroundWindow(existing);
    }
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
  if (!window.Create(L"TyLog", origin, size)) {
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
