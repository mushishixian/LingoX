#ifndef RUNNER_UIA_SELECTION_H_
#define RUNNER_UIA_SELECTION_H_

#include <windows.h>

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

  // Paragraph (or line) around the current selection of the focused
  // element, or an empty string when no text pattern or selection is
  // available.
  std::wstring ReadSelectionContext();

  // Word under the screen point |pt|, plus its enclosing paragraph (or
  // line) as |context|. Returns true only when a word was found at |pt|
  // and that word's bounding rectangles actually contain the point.
  bool ReadWordAtPoint(POINT pt, std::wstring* word, std::wstring* context);

 private:
  bool EnsureAutomation();

  IUIAutomation* automation_ = nullptr;
};

#endif  // RUNNER_UIA_SELECTION_H_
