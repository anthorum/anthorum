#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // A test copy beside the real app (ANTHORUM_INSTANCE=<name>, with its own
  // ANTHORUM_HOME and vault: tool/persona_audit/desktop_round.py) has its own
  // lock and window title, so it neither blocks nor finds the real app.
  std::wstring test_copy;
  {
    wchar_t value[64];
    DWORD length = ::GetEnvironmentVariableW(L"ANTHORUM_INSTANCE", value, 64);
    if (length > 0 && length < 64) test_copy.assign(value, length);
  }
  const std::wstring title =
      test_copy.empty() ? L"Anthorum" : L"Anthorum " + test_copy;

  // One app per user session: two copies sync and index the same vault
  // side by side (found 2026-12-10: four copies on the Studio). A second
  // start brings the running window forward instead.
  const std::wstring lock_name =
      L"Local\\Anthorum.SingleInstance" +
      (test_copy.empty() ? std::wstring() : L"." + test_copy);
  ::CreateMutexW(nullptr, TRUE, lock_name.c_str());
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // A login start (--hidden) while Anthorum already runs has nothing to do.
    std::vector<std::string> start_arguments = GetCommandLineArguments();
    if (std::find(start_arguments.begin(), start_arguments.end(),
                  "--hidden") != start_arguments.end()) {
      return EXIT_SUCCESS;
    }
    // A double-clicked .anthorumshare while Anthorum runs: hand the path to the
    // running app through its open inbox (lib/open_requests.dart).
    std::vector<std::string> arguments = GetCommandLineArguments();
    wchar_t local[MAX_PATH];
    DWORD length = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (!arguments.empty() && length > 0 && length < MAX_PATH) {
      std::wstring folder = std::wstring(local) + L"\\Anthorum";
      ::CreateDirectoryW(folder.c_str(), nullptr);
      folder += L"\\open-inbox" +
                (test_copy.empty() ? std::wstring() : L"-" + test_copy);
      ::CreateDirectoryW(folder.c_str(), nullptr);
      // The process id keeps two files opened at the same moment apart.
      std::wstring file = folder + L"\\" +
                          std::to_wstring(::GetTickCount64()) + L"-" +
                          std::to_wstring(::GetCurrentProcessId()) + L".txt";
      HANDLE handle = ::CreateFileW(file.c_str(), GENERIC_WRITE, 0, nullptr,
                                    CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (handle != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        ::WriteFile(handle, arguments[0].data(),
                    static_cast<DWORD>(arguments[0].size()), &written, nullptr);
        ::CloseHandle(handle);
      }
    }
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", title.c_str());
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

  // Started at login (lib/login_start.dart): stay in the tray.
  const bool start_hidden =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--hidden") != command_line_arguments.end();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  window.SetStartHidden(start_hidden);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(title, origin, size)) {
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
