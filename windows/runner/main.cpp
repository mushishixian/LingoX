#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "crash_handler.h"
#include "flutter_window.h"
#include "splash_window.h"
#include "utils.h"

// Loads the ONNX Runtime that ships next to the exe (used by the offline
// voices, sherpa-onnx) before anything else can load another one. Windows has
// its own, older onnxruntime.dll in System32; when that copy is the one in
// the process, sherpa-onnx binds to it and the process aborts on the ORT API
// version. A missing DLL is ignored: offline voices then report the error.
static void PreloadBundledOnnxRuntime() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return;
  std::wstring dir(path, length);
  dir.resize(dir.find_last_of(L"\\/") + 1);
  ::LoadLibraryExW((dir + L"onnxruntime.dll").c_str(), nullptr,
                   LOAD_WITH_ALTERED_SEARCH_PATH);
  ::LoadLibraryExW((dir + L"sherpa-onnx-c-api.dll").c_str(), nullptr,
                   LOAD_WITH_ALTERED_SEARCH_PATH);
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Show the logo before anything else: a double-click must surface it
  // immediately, while the engine is still starting. The Dart splash
  // takes over (channel "lingox/splash") once its first frame is up.
  lingox_splash::Show();
  InstallCrashHandler();
  PreloadBundledOnnxRuntime();

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Windows defaults to Skia+ANGLE, whose raster cache repaints large
  // transformed layers badly (15-26ms raster spikes while scrolling /
  // shaking). Impeller (OpenGL ES via ANGLE) fixed those spikes in dev
  // runs; enable it here so release builds get it too.
  project.set_impeller_switch(flutter::ImpellerSwitch::Enabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 800);
  if (!window.Create(L"lingox", origin, size)) {
    lingox_splash::Dismiss();
    return EXIT_FAILURE;
  }
  // Re-assert the filter after Flutter engine startup in case the embedder
  // installed its own handler.
  InstallCrashHandler();
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  lingox_splash::Dismiss();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
