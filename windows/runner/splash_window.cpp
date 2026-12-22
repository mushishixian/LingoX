#include "splash_window.h"

#include <windows.h>
#include <wincodec.h>

#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace lingox_splash {
namespace {

constexpr UINT kMsgDismiss = WM_USER + 101;
constexpr UINT kTimerId = 1;
constexpr int kSizeDip = 420;       // splash window size at 96 dpi
constexpr int kLogoDip = 150;       // logo size at 96 dpi
constexpr ULONGLONG kFadeInMs = 260;
constexpr ULONGLONG kFadeOutMs = 180;
constexpr ULONGLONG kAutoDismissMs = 20000;

std::atomic<bool> g_shown{false};
std::atomic<bool> g_dismiss_requested{false};
std::atomic<HWND> g_hwnd{nullptr};

std::wstring ExeDir() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return L"";
  std::wstring dir(path, length);
  dir.resize(dir.find_last_of(L"\\/") + 1);
  return dir;
}

// Decoded straight-alpha RGBA pixels (row-major, top-down).
struct Pixels {
  int width = 0;
  int height = 0;
  std::vector<uint8_t> rgba;
};

bool LoadPng(const std::wstring& path, Pixels& out) {
  Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                 CLSCTX_INPROC_SERVER,
                                 IID_PPV_ARGS(&factory)))) {
    return false;
  }
  Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromFilename(
          path.c_str(), nullptr, GENERIC_READ,
          WICDecodeMetadataCacheOnDemand, &decoder))) {
    return false;
  }
  Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame))) return false;
  Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
  if (FAILED(factory->CreateFormatConverter(&converter))) return false;
  if (FAILED(converter->Initialize(
          frame.Get(), GUID_WICPixelFormat32bppRGBA,
          WICBitmapDitherTypeNone, nullptr, 0.0,
          WICBitmapPaletteTypeCustom))) {
    return false;
  }
  UINT width = 0;
  UINT height = 0;
  if (FAILED(converter->GetSize(&width, &height)) || width == 0 ||
      height == 0) {
    return false;
  }
  out.width = static_cast<int>(width);
  out.height = static_cast<int>(height);
  out.rgba.resize(static_cast<size_t>(width) * height * 4);
  if (FAILED(converter->CopyPixels(nullptr, width * 4,
                                   static_cast<UINT>(out.rgba.size()),
                                   out.rgba.data()))) {
    return false;
  }
  return true;
}

struct State {
  Pixels logo;
  ULONGLONG start_ms = 0;
  UINT dpi = 96;
  int window_size = 0;  // physical px
  bool dismissing = false;
  ULONGLONG dismiss_start_ms = 0;
  int dismiss_from_alpha = 255;
  // Persistent layered-window back buffer (top-down 32bpp DIB section).
  HDC mem_dc = nullptr;
  HBITMAP bitmap = nullptr;
  HGDIOBJ old_bitmap = nullptr;
  uint8_t* bits = nullptr;
};

int CurrentAlpha(const State& s, ULONGLONG now) {
  if (s.dismissing) {
    const double t =
        static_cast<double>(now - s.dismiss_start_ms) / kFadeOutMs;
    if (t >= 1.0) return 0;
    return static_cast<int>(s.dismiss_from_alpha * (1.0 - t));
  }
  const double t = static_cast<double>(now - s.start_ms) / kFadeInMs;
  if (t >= 1.0) return 255;
  return static_cast<int>(255 * t);
}

// The logo itself does not move: fixed size, only the window fades.
double CurrentScale(const State& s, ULONGLONG now) {
  (void)s;
  (void)now;
  return 1.0;
}

// Clears the back buffer to transparent, draws the (bilinear) logo in
// premultiplied form, then pushes it to the layered window.
void RenderFrame(HWND hwnd, State& s, ULONGLONG now) {
  const int size = s.window_size;
  // Transparent backdrop: only the icon itself is drawn (premultiplied
  // into the layered window, per-pixel alpha), so the desktop shows
  // around it. The Dart splash takes over with the light canvas once
  // the engine's first frame is up.
  uint8_t* bits = s.bits;
  std::memset(bits, 0, static_cast<size_t>(size) * size * 4);
  if (s.logo.width > 0) {
    const double scale = CurrentScale(s, now);
    const int dst_size =
        static_cast<int>(::MulDiv(kLogoDip, s.dpi, 96) * scale);
    const int origin_x = (size - dst_size) / 2;
    const int origin_y = (size - dst_size) / 2;
    const Pixels& src = s.logo;
    for (int dy = 0; dy < dst_size; ++dy) {
      const int dest_y = origin_y + dy;
      if (dest_y < 0 || dest_y >= size) continue;
      const double src_y =
          (dy + 0.5) * src.height / dst_size - 0.5;
      const int y0 = std::max(0, static_cast<int>(std::floor(src_y)));
      const int y1 = std::min(src.height - 1, y0 + 1);
      const double fy = std::min(1.0, std::max(0.0, src_y - y0));
      for (int dx = 0; dx < dst_size; ++dx) {
        const int dest_x = origin_x + dx;
        if (dest_x < 0 || dest_x >= size) continue;
        const double src_x =
            (dx + 0.5) * src.width / dst_size - 0.5;
        const int x0 = std::max(0, static_cast<int>(std::floor(src_x)));
        const int x1 = std::min(src.width - 1, x0 + 1);
        const double fx = std::min(1.0, std::max(0.0, src_x - x0));
        // Accumulate premultiplied samples: correct alpha edges without
        // halos from fully transparent source pixels.
        double pr = 0, pg = 0, pb = 0, pa = 0;
        const int xs[2] = {x0, x1};
        const int ys[2] = {y0, y1};
        for (int j = 0; j < 2; ++j) {
          for (int i = 0; i < 2; ++i) {
            const double w = ((i == 0) ? (1 - fx) : fx) *
                             ((j == 0) ? (1 - fy) : fy);
            const uint8_t* p =
                &src.rgba[(static_cast<size_t>(ys[j]) * src.width + xs[i]) * 4];
            const double sa = (p[3] / 255.0) * w;
            pr += p[0] * sa;
            pg += p[1] * sa;
            pb += p[2] * sa;
            pa += p[3] * w;
          }
        }
        uint8_t* dest = &bits[(static_cast<size_t>(dest_y) * size + dest_x) * 4];
        dest[0] = static_cast<uint8_t>(std::clamp(pb, 0.0, 255.0));
        dest[1] = static_cast<uint8_t>(std::clamp(pg, 0.0, 255.0));
        dest[2] = static_cast<uint8_t>(std::clamp(pr, 0.0, 255.0));
        dest[3] = static_cast<uint8_t>(std::clamp(pa, 0.0, 255.0));
      }
    }
  }

  POINT pt_zero{0, 0};
  SIZE win_size{size, size};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha =
      static_cast<BYTE>(std::clamp(CurrentAlpha(s, now), 0, 255));
  // Per-pixel alpha from the premultiplied DIB (transparent surround).
  blend.AlphaFormat = AC_SRC_ALPHA;
  ::UpdateLayeredWindow(hwnd, nullptr, nullptr, &win_size, s.mem_dc,
                        &pt_zero, 0, &blend, ULW_ALPHA);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) {
  auto* state = reinterpret_cast<State*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  switch (message) {
    case WM_NCCREATE: {
      auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                          reinterpret_cast<LONG_PTR>(create->lpCreateParams));
      return TRUE;
    }
    case WM_TIMER: {
      if (!state) return 0;
      const ULONGLONG now = ::GetTickCount64();
      if (!state->dismissing && g_dismiss_requested.load()) {
        state->dismissing = true;
        state->dismiss_start_ms = now;
        state->dismiss_from_alpha = CurrentAlpha(*state, now);
      }
      if (!state->dismissing && now - state->start_ms > kAutoDismissMs) {
        state->dismissing = true;
        state->dismiss_start_ms = now;
        state->dismiss_from_alpha = CurrentAlpha(*state, now);
      }
      if (state->dismissing &&
          now - state->dismiss_start_ms >= kFadeOutMs) {
        ::DestroyWindow(hwnd);
        return 0;
      }
      RenderFrame(hwnd, *state, now);
      return 0;
    }
    case WM_ERASEBKGND:
      return 1;
    case WM_DESTROY:
      ::PostQuitMessage(0);
      return 0;
    default:
      if (message == kMsgDismiss && state && !state->dismissing) {
        const ULONGLONG now = ::GetTickCount64();
        state->dismissing = true;
        state->dismiss_start_ms = now;
        state->dismiss_from_alpha = CurrentAlpha(*state, now);
        return 0;
      }
      return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }
}

void ThreadMain() {
  if (FAILED(::CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
    g_shown = false;
    return;
  }

  State state;
  state.start_ms = ::GetTickCount64();
  state.dpi = ::GetDpiForSystem();
  LoadPng(ExeDir() + L"lingox_splash.png", state.logo);

  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  WNDCLASSW wc{};
  wc.lpfnWndProc = WndProc;
  wc.hInstance = instance;
  wc.lpszClassName = L"LingoxSplash";
  ::RegisterClassW(&wc);

  state.window_size = ::MulDiv(kSizeDip, state.dpi, 96);
  const int size = state.window_size;
  RECT work{};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int x = work.left + ((work.right - work.left) - size) / 2;
  const int y = work.top + ((work.bottom - work.top) - size) / 2;

  HWND hwnd = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      wc.lpszClassName, L"", WS_POPUP, x, y, size, size, nullptr, nullptr,
      instance, &state);
  if (!hwnd) {
    ::CoUninitialize();
    g_shown = false;
    return;
  }
  g_hwnd = hwnd;

  // Persistent top-down 32bpp DIB section backing the layered window.
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = size;
  info.bmiHeader.biHeight = -size;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  state.mem_dc = ::CreateCompatibleDC(nullptr);
  state.bitmap = ::CreateDIBSection(state.mem_dc, &info, DIB_RGB_COLORS,
                                    reinterpret_cast<void**>(&state.bits),
                                    nullptr, 0);
  state.old_bitmap = state.bitmap
                         ? ::SelectObject(state.mem_dc, state.bitmap)
                         : nullptr;

  RenderFrame(hwnd, state, ::GetTickCount64());
  ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  ::SetTimer(hwnd, kTimerId, 16, nullptr);

  MSG msg;
  while (::GetMessageW(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessageW(&msg);
  }

  if (state.mem_dc && state.old_bitmap) {
    ::SelectObject(state.mem_dc, state.old_bitmap);
  }
  if (state.bitmap) ::DeleteObject(state.bitmap);
  if (state.mem_dc) ::DeleteDC(state.mem_dc);
  g_hwnd = nullptr;
  g_shown = false;
  ::CoUninitialize();
}

}  // namespace

void Show() {
  bool expected = false;
  if (!g_shown.compare_exchange_strong(expected, true)) return;
  try {
    std::thread(ThreadMain).detach();
  } catch (...) {
    g_shown = false;
  }
}

void Dismiss() {
  g_dismiss_requested = true;
  if (HWND hwnd = g_hwnd.load()) {
    ::PostMessageW(hwnd, kMsgDismiss, 0, 0);
  }
}

}  // namespace lingox_splash
