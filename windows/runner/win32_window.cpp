#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <chrono>
#include <cstdarg>
#include <cstdio>
#include <mutex>

#include "resource.h"

#include <imm.h>
#pragma comment(lib, "imm32.lib")

#include <commctrl.h>
#pragma comment(lib, "comctl32.lib")

void ImeDebugLog(const char* format, ...) {
#if QUICK_WRITE_IME_DEBUG_LOG
  static std::mutex log_mutex;
  static bool session_header_written = false;
  std::lock_guard<std::mutex> lock(log_mutex);

  wchar_t temp_dir[MAX_PATH] = {};
  if (::GetTempPathW(MAX_PATH, temp_dir) == 0) {
    return;
  }
  wchar_t path[MAX_PATH] = {};
  if (swprintf_s(path, L"%lsquick_write_ime_debug.log", temp_dir) < 0) {
    return;
  }
  FILE* file = nullptr;
  if (_wfopen_s(&file, path, L"a") != 0) {
    return;
  }

  if (!session_header_written) {
    const auto now = std::chrono::system_clock::now()
                         .time_since_epoch()
                         .count();
    fprintf(file, "\n=== session %lld ===\n",
            static_cast<long long>(now));
    session_header_written = true;
  }

  SYSTEMTIME time = {};
  ::GetLocalTime(&time);
  fprintf(file, "%02d:%02d:%02d.%03d tid=%lu ", time.wHour, time.wMinute,
          time.wSecond, time.wMilliseconds, ::GetCurrentThreadId());

  va_list args;
  va_start(args, format);
  vfprintf(file, format, args);
  va_end(args);
  fputc('\n', file);
  fclose(file);
#else
  (void)format;
#endif
}

void ImeDebugLogImeState(HWND hwnd, const char* phase) {
#if QUICK_WRITE_IME_DEBUG_LOG
  HIMC imc = ::ImmGetContext(hwnd);
  if (imc == nullptr) {
    ImeDebugLog("%s: no HIMC hwnd=%p", phase, hwnd);
    return;
  }

  COMPOSITIONFORM composition = {};
  const bool has_composition =
      ::ImmGetCompositionWindow(imc, &composition) != FALSE;
  CANDIDATEFORM candidate = {};
  const bool has_candidate = ::ImmGetCandidateWindow(imc, 0, &candidate) != FALSE;
  POINT caret = {};
  ::GetCaretPos(&caret);

  ImeDebugLog(
      "%s: comp=%d/%lu,(%ld,%ld) cand=%d/%lu,(%ld,%ld) area=(%ld,%ld,%ld,%ld) caret=(%ld,%ld)",
      phase, has_composition,
      has_composition ? static_cast<unsigned long>(composition.dwStyle) : 0UL,
      has_composition ? composition.ptCurrentPos.x : 0,
      has_composition ? composition.ptCurrentPos.y : 0, has_candidate,
      has_candidate ? static_cast<unsigned long>(candidate.dwStyle) : 0UL,
      has_candidate ? candidate.ptCurrentPos.x : 0,
      has_candidate ? candidate.ptCurrentPos.y : 0,
      has_candidate ? candidate.rcArea.left : 0,
      has_candidate ? candidate.rcArea.top : 0,
      has_candidate ? candidate.rcArea.right : 0,
      has_candidate ? candidate.rcArea.bottom : 0, caret.x, caret.y);

  ::ImmReleaseContext(hwnd, imc);
#else
  (void)hwnd;
  (void)phase;
#endif
}

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical scaler values to physical using passed in
// scale factor
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
     case WM_IME_COMPOSITION: {
      break;
    }
    case WM_IME_NOTIFY: {
      if (wparam == IMN_SETCOMPOSITIONWINDOW) {
        ApplyImeAnchorToView(hwnd, /*composition_start=*/false);
      }
      break;
    }
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

namespace {

// Physical pixel rectangle of the IME tracking area in client coordinates.
struct ImePhysicalRect {
  LONG left = 0;
  LONG top = 0;
  LONG bottom = 16;
  LONG text_height = 16;
};

// Converts the logical tracking rect into physical client pixels.
// The conversion mirrors the Flutter engine: scale by the window DPI, then
// truncate. Sharing the same rule keeps the engine's placement and ours
// pixel-identical.
ImePhysicalRect ToPhysicalImeRect(HWND target_hwnd,
                                  const ImeCursorPosition& pos) {
  UINT dpi = 96;
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  static auto getDpiForWindow = reinterpret_cast<GetDpiForWindowFn>(
      GetProcAddress(GetModuleHandle(L"User32.dll"), "GetDpiForWindow"));
  if (getDpiForWindow) {
    dpi = getDpiForWindow(target_hwnd);
  }

  const double scale = static_cast<double>(dpi) / 96.0;
  ImePhysicalRect rect;
  rect.left = static_cast<LONG>(pos.x * scale);
  rect.top = static_cast<LONG>(pos.y * scale);
  rect.bottom = static_cast<LONG>((pos.y + pos.height) * scale);
  if (rect.bottom <= rect.top) {
    rect.bottom = rect.top + 16;
  }
  rect.text_height = static_cast<LONG>(pos.text_height * scale);
  if (rect.text_height <= 0 || rect.text_height > rect.bottom - rect.top) {
    rect.text_height = rect.bottom - rect.top;
  }
  return rect;
}

// Applies the reported tracking rect to the IME context of the target window.
//
// [composition_start] additionally moves the candidate window and the system
// caret. It is only used when a new composition starts, because that is the
// moment the IME decides where the first candidate shows up. During the
// composition itself the candidate is left to the embedder so that it is not
// moved twice within one keystroke.
bool ApplyImeAnchor(HWND target_hwnd,
                    const ImeCursorPosition& pos,
                    bool composition_start) {
  if (!pos.valid) {
    ImeDebugLog("ApplyImeAnchor skip: cache invalid");
    return false;
  }

  ImeDebugLog(
      "ApplyImeAnchor enter: start=%d seq=%lld hwnd=%p logical=(%.1f,%.1f,%.1f,%.1f)",
      composition_start, static_cast<long long>(pos.sequence), target_hwnd,
      pos.x, pos.y, pos.height, pos.text_height);

  HIMC hImc = ImmGetContext(target_hwnd);
  if (!hImc) {
    ImeDebugLog("ApplyImeAnchor skip: no HIMC hwnd=%p", target_hwnd);
    return false;
  }

  const ImePhysicalRect rect = ToPhysicalImeRect(target_hwnd, pos);
  ImeDebugLog("ApplyImeAnchor physical=(%ld,%ld,%ld) text_height=%ld",
              rect.left, rect.top, rect.bottom, rect.text_height);
  ImeDebugLogImeState(target_hwnd, "apply.before");

  // Anchor the composition window at the bottom of the text glyphs. IMEs that
  // draw the composing string inside their candidate window derive the
  // candidate position from this anchor, so anchoring at the rect top would
  // make the candidate overlap the upper half of the text line.
  LONG composition_top = rect.bottom - rect.text_height;
  if (composition_top < rect.top) {
    composition_top = rect.top;
  }
  if (composition_top > rect.bottom - 1) {
    composition_top = rect.bottom - 1;
  }

  COMPOSITIONFORM cf = {};
  cf.dwStyle = CFS_POINT;
  cf.ptCurrentPos.x = rect.left;
  cf.ptCurrentPos.y = composition_top;
  ImmSetCompositionWindow(hImc, &cf);

  const bool candidate_open = ::ImmGetOpenStatus(hImc) != FALSE;
  if (composition_start || candidate_open) {
    // Some IMEs ignore ImmSetCandidateWindow and read GetCaretPos() instead.
    // Create the caret only when it does not already belong to this window.
    GUITHREADINFO thread_info = {};
    thread_info.cbSize = sizeof(thread_info);
    const bool has_caret =
        ::GetGUIThreadInfo(0, &thread_info) != FALSE &&
        thread_info.hwndCaret == target_hwnd;
    BOOL caret_created = -1;
    if (!has_caret) {
      caret_created = ::CreateCaret(target_hwnd, nullptr, 1, 1);
    }
    BOOL caret_moved = ::SetCaretPos(rect.left, rect.bottom);
    ImeDebugLog("apply.caret: candidateOpen=%d create=%d move=%d",
                candidate_open, caret_created, caret_moved);

    // Mirror the candidate placement the embedder applies from its own caret
    // rect, but with the rect reported by the focused input.
    CANDIDATEFORM candidate_form = {};
    candidate_form.dwIndex = 0;
    candidate_form.dwStyle = CFS_EXCLUDE;
    candidate_form.ptCurrentPos.x = rect.left;
    candidate_form.ptCurrentPos.y = rect.bottom;
    candidate_form.rcArea.left = rect.left;
    candidate_form.rcArea.top = rect.top;
    candidate_form.rcArea.right = rect.left;
    candidate_form.rcArea.bottom = rect.bottom;
    ImmSetCandidateWindow(hImc, &candidate_form);
  }

  ImmReleaseContext(target_hwnd, hImc);
  ImeDebugLogImeState(target_hwnd, "apply.after");
  return true;
}

}  // namespace

void ApplyImeCompositionWindow(HWND target_hwnd, const ImeCursorPosition& pos) {
  ApplyImeAnchor(target_hwnd, pos, /*composition_start=*/false);
}

void ApplyImeCompositionStartAnchor(HWND target_hwnd,
                                    const ImeCursorPosition& pos) {
  ApplyImeAnchor(target_hwnd, pos, /*composition_start=*/true);
}

void Win32Window::ApplyImeAnchorToView(HWND hwnd, bool composition_start) {
  if (applying_ime_cursor_) return;
  applying_ime_cursor_ = true;

  // The IME context belongs to the Flutter view child window.
  HWND target_hwnd = child_content_ ? child_content_ : hwnd;
  if (composition_start) {
    ApplyImeCompositionStartAnchor(target_hwnd, ime_cursor_pos_);
  } else {
    ApplyImeCompositionWindow(target_hwnd, ime_cursor_pos_);
  }

  applying_ime_cursor_ = false;
}

void Win32Window::UpdateImeCursorPosition(double x, double y, double height,
                                          double text_height,
                                          int64_t sequence) {
  ImeDebugLog("cache.update seq=%lld: (%.1f,%.1f,%.1f) text_height=%.1f",
              static_cast<long long>(sequence), x, y, height, text_height);
  ime_cursor_pos_.x = x;
  ime_cursor_pos_.y = y;
  ime_cursor_pos_.height = (height > 0) ? height : 16;
  ime_cursor_pos_.text_height = (text_height > 0) ? text_height : 16;
  ime_cursor_pos_.sequence = sequence;
  ime_cursor_pos_.valid = true;

  if (window_handle_) {
    ApplyImeAnchorToView(window_handle_, /*composition_start=*/false);
  }
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  // Subclass the child window to intercept IME messages safely
  SetWindowSubclass(child_content_, ChildSubclassProc, 1, reinterpret_cast<DWORD_PTR>(this));

  SetFocus(child_content_);
}

LRESULT CALLBACK Win32Window::ChildSubclassProc(HWND hWnd, UINT uMsg, WPARAM wParam,
                                                LPARAM lParam, UINT_PTR uIdSubclass,
                                                DWORD_PTR dwRefData) {
  Win32Window* that = reinterpret_cast<Win32Window*>(dwRefData);
  if (that) {
    switch (uMsg) {
      case WM_IME_STARTCOMPOSITION: {
        ImeDebugLog("msg WM_IME_STARTCOMPOSITION hwnd=%p", hWnd);
        ImeDebugLogImeState(hWnd, "start.beforeEngine");
        // Call the original window proc first so Flutter creates and positions
        // its IME windows
        LRESULT result = DefSubclassProc(hWnd, uMsg, wParam, lParam);
        ImeDebugLogImeState(hWnd, "start.afterEngine");
        // Then re-anchor them from the rect reported by the focused input. The
        // embedder still uses the caret rect cached before the focus moved or
        // before the window was resized, so the first candidate of a new
        // composition would otherwise show up at the previous position.
        that->ApplyImeAnchorToView(hWnd, /*composition_start=*/true);
        ImeDebugLogImeState(hWnd, "start.afterOverride");
        return result;
      }
      case WM_IME_COMPOSITION: {
        ImeDebugLog("msg WM_IME_COMPOSITION lParam=0x%llx",
                    static_cast<unsigned long long>(lParam));
        // Call the original window proc first so Flutter does its thing
        LRESULT result = DefSubclassProc(hWnd, uMsg, wParam, lParam);
        ImeDebugLogImeState(hWnd, "composition.afterEngine");
        // Then anchor the composition window at the bottom of the text line
        that->ApplyImeAnchorToView(hWnd, /*composition_start=*/false);
        return result;
      }
      case WM_IME_NOTIFY: {
        ImeDebugLog("msg WM_IME_NOTIFY wParam=0x%llx",
                    static_cast<unsigned long long>(wParam));
        const bool open_candidate = wParam == 0x0005 /* IMN_OPENCANDIDATE */;
        if (open_candidate) {
          // The IME reads IMM state while handling this message, so the anchor
          // must already be correct when DefSubclassProc runs.
          ImeDebugLogImeState(hWnd, "openCandidate.beforePreApply");
          that->ApplyImeAnchorToView(hWnd, /*composition_start=*/true);
          ImeDebugLogImeState(hWnd, "openCandidate.afterPreApply");
        }
        LRESULT result = DefSubclassProc(hWnd, uMsg, wParam, lParam);
        ImeDebugLogImeState(hWnd, "notify.afterEngine");
        // Some IMEs move the composition window themselves; re-anchor it after
        // they do so the candidate stays below the text line
        if (open_candidate) {
          that->ApplyImeAnchorToView(hWnd, /*composition_start=*/true);
          ImeDebugLogImeState(hWnd, "notify.openCandidate.afterOverride");
        } else if (wParam == 0x000B /* IMN_SETCOMPOSITIONWINDOW */) {
          that->ApplyImeAnchorToView(hWnd, /*composition_start=*/false);
          ImeDebugLogImeState(hWnd, "notify.afterOverride");
        }
        return result;
      }
      case WM_NCDESTROY:
        RemoveWindowSubclass(hWnd, ChildSubclassProc, uIdSubclass);
        break;
    }
  }
  return DefSubclassProc(hWnd, uMsg, wParam, lParam);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
