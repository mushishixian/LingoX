#ifndef RUNNER_SPLASH_WINDOW_H_
#define RUNNER_SPLASH_WINDOW_H_

// Native launch splash: a borderless window on its own thread showing
// lingox_splash.png (next to the exe) from the moment the process
// starts, so a double-click shows the logo immediately while the
// Flutter engine loads. The Dart splash screen takes over seamlessly
// once its first frame is up (it signals via the "lingox/splash"
// channel), which calls Dismiss() here. Without the PNG the window is
// a plain branded backdrop; without a signal it dismisses itself
// after a timeout.
namespace lingox_splash {

void Show();
void Dismiss();

}  // namespace lingox_splash

#endif  // RUNNER_SPLASH_WINDOW_H_
