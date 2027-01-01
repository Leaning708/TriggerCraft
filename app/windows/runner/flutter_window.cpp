#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "system_font_list.h"

namespace {

constexpr UINT_PTR kViewSubclassId = 1;
constexpr LONG kMinWindowWidth = 860;
constexpr LONG kMinWindowHeight = 580;
constexpr int kResizeBorderLogicalPx = 6;

HWND g_main_hwnd = nullptr;

int GetResizeBorderPx(HWND hwnd) {
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  return static_cast<int>(kResizeBorderLogicalPx * scale);
}

LRESULT HitTestResizeBorder(HWND hwnd, LPARAM lparam) {
  if (IsZoomed(hwnd)) {
    return HTNOWHERE;
  }
  RECT rc{};
  GetWindowRect(hwnd, &rc);
  const int x = GET_X_LPARAM(lparam);
  const int y = GET_Y_LPARAM(lparam);
  const int border = GetResizeBorderPx(hwnd);

  const bool left = x >= rc.left && x < rc.left + border;
  const bool right = x < rc.right && x >= rc.right - border;
  const bool top = y >= rc.top && y < rc.top + border;
  const bool bottom = y < rc.bottom && y >= rc.bottom - border;

  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  if (left) return HTLEFT;
  if (right) return HTRIGHT;
  if (top) return HTTOP;
  if (bottom) return HTBOTTOM;
  return HTNOWHERE;
}

void RegisterWindowControlChannel(flutter::BinaryMessenger* messenger) {
  static const auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "triggercraft/window",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        HWND hwnd = g_main_hwnd;
        if (hwnd == nullptr) {
          result->Success(flutter::EncodableValue(false));
          return;
        }
        const auto& method = call.method_name();
        if (method == "startDragging") {
          ReleaseCapture();
          PostMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (method == "minimize") {
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
        } else if (method == "toggleMaximize") {
          ShowWindow(hwnd, IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "isMaximized") {
          result->Success(flutter::EncodableValue(IsZoomed(hwnd) != 0));
        } else if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

// Workaround for upstream Flutter 3.47-3.50 Windows AccessibilityBridge crash
// (0xc0000005 / 0xc000041d inside flutter_windows.dll on resize/layout):
// Background utilities (remote desktop drivers, IME, etc.) send WM_GETOBJECT,
// which permanently activates Flutter's AXTree bridge and triggers null-pointer
// dereferences during reparent/resize updates.
LRESULT CALLBACK FlutterViewSubclassProc(HWND hwnd,
                                         UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam,
                                         UINT_PTR subclass_id,
                                         DWORD_PTR ref_data) noexcept {
  if (message == WM_GETOBJECT) {
    return DefWindowProc(hwnd, message, wparam, lparam);
  }
  if (message == WM_NCHITTEST) {
    HWND parent = GetParent(hwnd);
    if (parent != nullptr && HitTestResizeBorder(parent, lparam) != HTNOWHERE) {
      return HTTRANSPARENT;
    }
  }
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  g_main_hwnd = GetHandle();

  // Remove the default Windows title bar while keeping native drop shadow and
  // rounded corners via a 1px DWM top margin.
  MARGINS margins = {0, 0, 1, 0};
  DwmExtendFrameIntoClientArea(GetHandle(), &margins);
  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);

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
  RegisterWindowControlChannel(flutter_controller_->engine()->messenger());
  RegisterSystemFontListChannel(flutter_controller_->engine()->messenger());

  flutter_view_hwnd_ = flutter_controller_->view()->GetNativeWindow();
  if (flutter_view_hwnd_ != nullptr) {
    SetWindowSubclass(flutter_view_hwnd_, FlutterViewSubclassProc,
                      kViewSubclassId, 0);
  }
  SetChildContent(flutter_view_hwnd_);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (g_main_hwnd == GetHandle()) {
    g_main_hwnd = nullptr;
  }
  if (flutter_view_hwnd_ != nullptr) {
    RemoveWindowSubclass(flutter_view_hwnd_, FlutterViewSubclassProc,
                         kViewSubclassId);
    flutter_view_hwnd_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Prevent unsolicited WM_GETOBJECT queries from activating Flutter's AXTree
  // accessibility bridge (known crash on Windows resize in Flutter 3.47-3.50).
  if (message == WM_GETOBJECT) {
    return DefWindowProc(hwnd, message, wparam, lparam);
  }

  // Frameless window: remove standard non-client caption/border.
  if (message == WM_NCCALCSIZE && wparam == TRUE) {
    auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
    if (IsZoomed(hwnd)) {
      HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
      UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
      if (dpi == 0) dpi = 96;
      const int fx = GetSystemMetricsForDpi(SM_CXFRAME, dpi) +
                     GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      const int fy = GetSystemMetricsForDpi(SM_CYFRAME, dpi) +
                     GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      params->rgrc[0].left += fx;
      params->rgrc[0].right -= fx;
      params->rgrc[0].top += fy;
      params->rgrc[0].bottom -= fy;
    }
    return 0;
  }

  // Enable 8-direction edge resizing when not maximized.
  if (message == WM_NCHITTEST) {
    const LRESULT hit = HitTestResizeBorder(hwnd, lparam);
    if (hit != HTNOWHERE) {
      return hit;
    }
  }

  // Enforce a safe minimum window size so the D3D swapchain never collapses.
  if (message == WM_GETMINMAXINFO) {
    auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
    HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
    mmi->ptMinTrackSize.x = static_cast<LONG>(kMinWindowWidth * scale);
    mmi->ptMinTrackSize.y = static_cast<LONG>(kMinWindowHeight * scale);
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
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
