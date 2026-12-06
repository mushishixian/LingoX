#include "win_focus.h"

void ForceForeground(HWND target) {
  AllowSetForegroundWindow(ASFW_ANY);
  if (SetForegroundWindow(target)) return;
  HWND fg = GetForegroundWindow();
  DWORD fg_thread = fg ? GetWindowThreadProcessId(fg, nullptr) : 0;
  DWORD self_thread = GetCurrentThreadId();
  bool attached = fg_thread != 0 && fg_thread != self_thread &&
                  AttachThreadInput(fg_thread, self_thread, TRUE);
  BringWindowToTop(target);
  SetForegroundWindow(target);
  SetFocus(target);
  if (attached) AttachThreadInput(fg_thread, self_thread, FALSE);
}
