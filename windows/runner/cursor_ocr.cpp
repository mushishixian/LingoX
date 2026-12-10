#include "cursor_ocr.h"

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cstring>

namespace {

namespace global = winrt::Windows::Globalization;
namespace imaging = winrt::Windows::Graphics::Imaging;
namespace ocr = winrt::Windows::Media::Ocr;
namespace streams = winrt::Windows::Storage::Streams;

// Source strip size in physical px, centred on the cursor.
constexpr int kStripWidth = 1000;
constexpr int kStripHeight = 200;
// At or below this DPI the strip is captured at 2x so OCR can read small
// text; above it the native resolution is enough.
constexpr UINT kUpscaleMaxDpi = 120;

// The en-US engine when available (the feature reads English text),
// otherwise whatever languages the user profile has.
ocr::OcrEngine CreateEngine(bool* english_supported) {
  const bool english =
      ocr::OcrEngine::IsLanguageSupported(global::Language(L"en-US"));
  if (english_supported) *english_supported = english;
  if (english) {
    return ocr::OcrEngine::TryCreateFromLanguage(global::Language(L"en-US"));
  }
  return ocr::OcrEngine::TryCreateFromUserProfileLanguages();
}

std::wstring ToWideString(const winrt::hstring& value) {
  return std::wstring(value.c_str(), value.size());
}

// Horizontal distance from |x| to the span [left, right] (0 when inside).
double HorizontalDistance(double x, double left, double right) {
  if (x < left) return left - x;
  if (x > right) return x - right;
  return 0;
}

}  // namespace

bool CaptureScreenStrip(POINT cursor, UINT dpi, ScreenShot* out) {
  if (!out) return false;
  *out = ScreenShot();

  const int virtual_x = GetSystemMetrics(SM_XVIRTUALSCREEN);
  const int virtual_y = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int virtual_w = GetSystemMetrics(SM_CXVIRTUALSCREEN);
  const int virtual_h = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  if (virtual_w <= 0 || virtual_h <= 0) return false;

  // Centred on the cursor, clamped into the virtual screen.
  int src_w = std::min(kStripWidth, virtual_w);
  int src_h = std::min(kStripHeight, virtual_h);
  int src_x = cursor.x - src_w / 2;
  int src_y = cursor.y - src_h / 2;
  src_x = std::clamp(src_x, virtual_x, virtual_x + virtual_w - src_w);
  src_y = std::clamp(src_y, virtual_y, virtual_y + virtual_h - src_h);

  const int scale = dpi <= kUpscaleMaxDpi ? 2 : 1;
  const int dest_w = src_w * scale;
  const int dest_h = src_h * scale;

  HDC screen_dc = GetDC(nullptr);
  if (!screen_dc) return false;
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  if (!mem_dc) {
    ReleaseDC(nullptr, screen_dc);
    return false;
  }

  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = dest_w;
  info.bmiHeader.biHeight = -dest_h;  // Top-down: first row is the top.
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP dib = CreateDIBSection(screen_dc, &info, DIB_RGB_COLORS, &bits,
                                 nullptr, 0);
  if (!dib || !bits) {
    if (dib) DeleteObject(dib);
    DeleteDC(mem_dc);
    ReleaseDC(nullptr, screen_dc);
    return false;
  }

  HGDIOBJ previous = SelectObject(mem_dc, dib);
  // HALFTONE keeps the upscale from aliasing small glyphs into noise;
  // the brush origin keeps the halftone pattern aligned to the pixels.
  SetStretchBltMode(mem_dc, HALFTONE);
  SetBrushOrgEx(mem_dc, 0, 0, nullptr);
  const BOOL blitted = StretchBlt(mem_dc, 0, 0, dest_w, dest_h, screen_dc,
                                  src_x, src_y, src_w, src_h,
                                  SRCCOPY | CAPTUREBLT);

  const size_t bytes = static_cast<size_t>(dest_w) * dest_h * 4;
  out->bgra.assign(bytes, 0);
  if (blitted) std::memcpy(out->bgra.data(), bits, bytes);

  SelectObject(mem_dc, previous);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  ReleaseDC(nullptr, screen_dc);
  if (!blitted) {
    *out = ScreenShot();
    return false;
  }

  // Screen DIBs carry alpha 0, which OCR would read as transparent/black.
  for (size_t i = 3; i < out->bgra.size(); i += 4) {
    out->bgra[i] = 255;
  }
  out->width = dest_w;
  out->height = dest_h;
  out->cursor_x = (cursor.x - src_x) * static_cast<double>(scale);
  out->cursor_y = (cursor.y - src_y) * static_cast<double>(scale);
  out->scale = static_cast<double>(scale);
  return true;
}

CursorOcrResult RecognizeWordAt(const ScreenShot& shot) {
  CursorOcrResult result;
  if (shot.width <= 0 || shot.height <= 0 || shot.bgra.empty()) {
    result.error = "ocr-failed";
    return result;
  }

  bool apartment_initialized = false;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    apartment_initialized = true;

    ocr::OcrEngine engine = CreateEngine(nullptr);
    if (!engine) {
      result.error = "ocr-unavailable";
    } else {
      const size_t bytes = shot.bgra.size();
      if (bytes > 0xFFFFFFFFu) {
        result.error = "ocr-failed";
      } else {
        imaging::SoftwareBitmap bitmap(imaging::BitmapPixelFormat::Bgra8,
                                       shot.width, shot.height,
                                       imaging::BitmapAlphaMode::Ignore);
        streams::Buffer buffer(static_cast<uint32_t>(bytes));
        std::memcpy(buffer.data(), shot.bgra.data(), bytes);
        buffer.Length(static_cast<uint32_t>(bytes));
        bitmap.CopyFromBuffer(buffer);

        const ocr::OcrResult ocr_result = engine.RecognizeAsync(bitmap).get();
        const double scale = shot.scale > 0 ? shot.scale : 1.0;
        const double contain_tolerance = 3.0 * scale;
        const double near_tolerance = 12.0 * scale;
        const double cursor_x = shot.cursor_x;
        const double cursor_y = shot.cursor_y;
        // First choice: a word whose rect contains the cursor.
        bool found = false;
        for (const auto& line : ocr_result.Lines()) {
          if (found) break;
          for (const auto& word : line.Words()) {
            const auto rect = word.BoundingRect();
            if (cursor_x >= rect.X - contain_tolerance &&
                cursor_x <= rect.X + rect.Width + contain_tolerance &&
                cursor_y >= rect.Y - contain_tolerance &&
                cursor_y <= rect.Y + rect.Height + contain_tolerance) {
              result.word = ToWideString(word.Text());
              result.context = ToWideString(line.Text());
              found = true;
              break;
            }
          }
        }
        // Otherwise: the nearest word on a line whose (vertically
        // expanded) span contains the cursor, within a small gap.
        if (!found) {
          double best_distance = 0;
          bool have_best = false;
          for (const auto& line : ocr_result.Lines()) {
            for (const auto& word : line.Words()) {
              const auto rect = word.BoundingRect();
              const double vertical_expand = 0.30 * rect.Height;
              if (cursor_y < rect.Y - vertical_expand ||
                  cursor_y > rect.Y + rect.Height + vertical_expand) {
                continue;
              }
              const double distance = HorizontalDistance(
                  cursor_x, rect.X, rect.X + rect.Width);
              if (distance <= near_tolerance &&
                  (!have_best || distance < best_distance)) {
                have_best = true;
                best_distance = distance;
                result.word = ToWideString(word.Text());
                result.context = ToWideString(line.Text());
              }
            }
          }
        }
      }
    }
  } catch (const winrt::hresult_error&) {
    result.word.clear();
    result.context.clear();
    result.error = "ocr-failed";
  }

  if (apartment_initialized) {
    try {
      winrt::uninit_apartment();
    } catch (...) {
      // The thread is going away anyway; nothing useful left to report.
    }
  }
  return result;
}

OcrStatusInfo GetOcrStatus() {
  OcrStatusInfo status;
  try {
    bool english = false;
    const ocr::OcrEngine engine = CreateEngine(&english);
    status.english = english;
    status.available = engine != nullptr;
    status.language =
        status.available
            ? winrt::to_string(engine.RecognizerLanguage().LanguageTag())
            : std::string();
  } catch (const winrt::hresult_error&) {
    status = OcrStatusInfo();
  }
  return status;
}
