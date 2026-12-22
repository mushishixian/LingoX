cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "capture_popup_window.cpp"
  "crash_handler.cpp"
  "splash_window.cpp"
  "cursor_ocr.cpp"
  "flutter_window.cpp"
  "tts_windows.cpp"
  "uia_selection.cpp"
  "win_focus.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})
# Serialize parallel CL.EXE writes to the shared vc*.pdb (prevents MSVC C1041).
target_compile_options(${BINARY_NAME} PRIVATE /FS)

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "uiautomationcore.lib" "ole32.lib" "oleaut32.lib")
# C++/WinRT speech synthesis (tts_windows.cpp).
target_link_libraries(${BINARY_NAME} PRIVATE "WindowsApp.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Copy the Rust core library next to the executable when it has been built
# (tools/dev_windows.sh and release builds run `cargo build --release` in
# rust/ first). Without it the Dart store is used instead.
set(LINGOX_RUST_LIB "${CMAKE_CURRENT_SOURCE_DIR}/../../rust/target/release/lingox_core.dll")
if(EXISTS "${LINGOX_RUST_LIB}")
  add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${LINGOX_RUST_LIB}" "$<TARGET_FILE_DIR:${BINARY_NAME}>/lingox_core.dll")
endif()
set(LINGOX_SPLASH_PNG "${CMAKE_CURRENT_SOURCE_DIR}/../../assets/brand/lingox_logo.png")
if(EXISTS "${LINGOX_SPLASH_PNG}")
  add_custom_command(TARGET ${BINARY_NAME} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${LINGOX_SPLASH_PNG}" "$<TARGET_FILE_DIR:${BINARY_NAME}>/lingox_splash.png")
endif()
