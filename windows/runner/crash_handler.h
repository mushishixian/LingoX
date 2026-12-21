#ifndef RUNNER_CRASH_HANDLER_H_
#define RUNNER_CRASH_HANDLER_H_

// Installs the process-wide unhandled-exception filter that writes a compact
// JSON crash report (exception + module-relative stack frames) into
// %USERPROFILE%\.lingox\crashes\, matching Dart's localDataDirectory().
void InstallCrashHandler();

#endif  // RUNNER_CRASH_HANDLER_H_
