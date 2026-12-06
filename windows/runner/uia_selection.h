#ifndef RUNNER_UIA_SELECTION_H_
#define RUNNER_UIA_SELECTION_H_

#include <string>

struct IUIAutomation;

// Reads the selected text of the focused UI Automation element. The
// automation object is created lazily on the calling (UI) thread and released
// in the destructor.
class UiaSelectionReader {
 public:
  UiaSelectionReader();
  ~UiaSelectionReader();

  UiaSelectionReader(const UiaSelectionReader&) = delete;
  UiaSelectionReader& operator=(const UiaSelectionReader&) = delete;

  // Returns the joined selection text, or an empty string when the focused
  // element exposes no text pattern or nothing is selected.
  std::wstring ReadSelection();

 private:
  bool EnsureAutomation();

  IUIAutomation* automation_ = nullptr;
};

#endif  // RUNNER_UIA_SELECTION_H_
