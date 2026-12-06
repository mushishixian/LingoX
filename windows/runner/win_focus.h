#ifndef RUNNER_WIN_FOCUS_H_
#define RUNNER_WIN_FOCUS_H_

#include <windows.h>

// Makes |target| the foreground window. Falls back to attaching to the
// current foreground thread, which lets SetForegroundWindow succeed when
// Windows' foreground lock would otherwise refuse it.
void ForceForeground(HWND target);

#endif  // RUNNER_WIN_FOCUS_H_
