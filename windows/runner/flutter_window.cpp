#include "flutter_window.h"

#include <optional>

#include <shellapi.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayCallbackMessage = WM_APP + 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

// Asks Windows to start Anthorum again after a crash, so sync and the workers do
// not stay off unnoticed. Windows does it only when the app ran for a minute,
// so a crash at start cannot loop. A quit, a forced stop, a hang, an update or
// a reboot does not restart it.
void RestartAfterCrash(bool hidden) {
  RegisterApplicationRestart(
      hidden ? L"--hidden" : L"",
      RESTART_NO_HANG | RESTART_NO_PATCH | RESTART_NO_REBOOT);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Explorer broadcasts this after it restarts; the icon must be added again.
  taskbar_created_message_ = RegisterWindowMessage(L"TaskbarCreated");
  tray_added_ = AddTrayIcon();
  RestartAfterCrash(start_hidden_ && tray_added_);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // A login start stays in the tray, unless the tray is not there yet
    // (Explorer still starting): then show the window rather than nothing.
    if (!(start_hidden_ && tray_added_)) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

bool FlutterWindow::AddTrayIcon() {
  NOTIFYICONDATA data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = kTrayIconId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayCallbackMessage;
  data.hIcon = static_cast<HICON>(LoadImage(
      GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  wcscpy_s(data.szTip, L"Anthorum");
  return Shell_NotifyIcon(NIM_ADD, &data) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_) return;
  NOTIFYICONDATA data = {};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = kTrayIconId;
  Shell_NotifyIcon(NIM_DELETE, &data);
  tray_added_ = false;
}

void FlutterWindow::ShowMainWindow() {
  HWND window = GetHandle();
  if (!window) return;
  if (IsIconic(window)) {
    ShowWindow(window, SW_RESTORE);
  } else {
    ShowWindow(window, SW_SHOW);
  }
  SetForegroundWindow(window);
}

void FlutterWindow::ShowTrayMenu() {
  HWND window = GetHandle();
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  AppendMenu(menu, MF_STRING, kMenuOpen, L"Open Anthorum");
  AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenu(menu, MF_STRING, kMenuQuit, L"Quit Anthorum");
  SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT cursor;
  GetCursorPos(&cursor);
  // Required so the menu closes when the user clicks elsewhere.
  SetForegroundWindow(window);
  UINT command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY |
                                          TPM_RIGHTBUTTON,
                                cursor.x, cursor.y, 0, window, nullptr);
  DestroyMenu(menu);
  if (command == kMenuOpen) {
    ShowMainWindow();
  } else if (command == kMenuQuit) {
    quitting_ = true;
    // A crash while shutting down must not undo the quit.
    UnregisterApplicationRestart();
    // Through WM_CLOSE so Flutter asks Dart to shut down cleanly first.
    PostMessage(window, WM_CLOSE, 0, 0);
  }
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // With the tray icon in place, closing the window only hides it: the
  // worker, vault watcher and sync keep running. Quit lives in the tray menu.
  if (message == WM_CLOSE && tray_added_ && !quitting_) {
    ShowWindow(hwnd, SW_HIDE);
    return 0;
  }
  // Come back the way it was: in the tray, or with the window open.
  if (message == WM_SHOWWINDOW && lparam == 0 && !quitting_) {
    RestartAfterCrash(wparam == FALSE);
  }
  if (message == kTrayCallbackMessage) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case WM_LBUTTONDBLCLK:
        ShowMainWindow();
        break;
      case WM_RBUTTONUP:
      case WM_CONTEXTMENU:
        ShowTrayMenu();
        break;
    }
    return 0;
  }
  if (taskbar_created_message_ != 0 && message == taskbar_created_message_) {
    tray_added_ = AddTrayIcon();
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
