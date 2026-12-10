#ifndef RUNNER_CURSOR_OCR_H_
#define RUNNER_CURSOR_OCR_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

// A screen strip captured around the cursor for OCR. |bgra| holds
// width*height*4 bytes (alpha always 255); |cursor_x|/|cursor_y| are the
// cursor position in bitmap pixels, and |scale| is the bitmap-to-source
// upscale factor used for the recognition tolerances.
struct ScreenShot {
  int width = 0;
  int height = 0;
  std::vector<uint8_t> bgra;
  double cursor_x = 0;
  double cursor_y = 0;
  double scale = 1;
};

struct CursorOcrResult {
  std::wstring word;
  std::wstring context;
  std::string error;
};

struct OcrStatusInfo {
  bool available = false;
  bool english = false;
  std::string language;
};

// Captures a 1000x200 physical-px strip centred on |cursor| (clamped to
// the virtual screen), upscaled when |dpi| is low so small text stays
// legible to OCR. UI thread only (GDI). False when the capture failed.
bool CaptureScreenStrip(POINT cursor, UINT dpi, ScreenShot* out);

// Picks the word at the shot's cursor position. Runs on a worker thread
// (initialises its own MTA apartment); never call from the UI thread.
CursorOcrResult RecognizeWordAt(const ScreenShot& shot);

// Which OCR engine would be used. UI thread only, synchronous calls.
OcrStatusInfo GetOcrStatus();

#endif  // RUNNER_CURSOR_OCR_H_
