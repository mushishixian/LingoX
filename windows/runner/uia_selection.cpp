#include "uia_selection.h"

#include <UIAutomation.h>
#include <objbase.h>
#include <oleauto.h>

#include <algorithm>

namespace {

// Per-call timeout for UIA requests to the target application (ms). Keeps a
// hung target from stalling the hotkey path.
constexpr DWORD kUiaTimeoutMs = 150;

// Finds a TextPattern on |element|, walking up the control view if needed:
// browsers expose it on the document element, not on the leaf under the
// cursor or the focused control. Takes ownership of |element| (releases it
// and every parent reached during the walk). Returns nullptr when none of
// the elements up to 10 levels up supports it; the caller owns any returned
// pattern.
IUIAutomationTextPattern* FindTextPattern(IUIAutomation* automation,
                                          IUIAutomationElement* element) {
  if (!element) return nullptr;
  if (!automation) {
    element->Release();
    return nullptr;
  }
  IUIAutomationTextPattern* pattern = nullptr;
  IUIAutomationTreeWalker* walker = nullptr;
  IUIAutomationElement* current = element;
  for (int level = 0; level <= 10 && current && !pattern; ++level) {
    HRESULT hr = current->GetCurrentPatternAs(UIA_TextPatternId,
                                              IID_PPV_ARGS(&pattern));
    if (FAILED(hr) || !pattern) {
      pattern = nullptr;
      if (level == 10) break;
      if (!walker &&
          (FAILED(automation->get_ControlViewWalker(&walker)) || !walker)) {
        break;
      }
      IUIAutomationElement* parent = nullptr;
      if (FAILED(walker->GetParentElement(current, &parent)) || !parent) {
        break;
      }
      current->Release();
      current = parent;
    }
  }
  // |current| owns either the original element (no walk happened) or the
  // topmost parent reached; every element replaced during the walk was
  // already released when its parent took over.
  if (current) current->Release();
  current = nullptr;
  if (walker) walker->Release();
  return pattern;
}

}  // namespace

UiaSelectionReader::UiaSelectionReader() {}

UiaSelectionReader::~UiaSelectionReader() {
  if (automation_) {
    automation_->Release();
    automation_ = nullptr;
  }
}

bool UiaSelectionReader::EnsureAutomation() {
  if (automation_) return true;
  IUIAutomation* automation = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&automation));
  if (FAILED(hr) || !automation) return false;

  IUIAutomation2* automation2 = nullptr;
  if (SUCCEEDED(automation->QueryInterface(IID_PPV_ARGS(&automation2))) &&
      automation2) {
    automation2->put_ConnectionTimeout(kUiaTimeoutMs);
    automation2->put_TransactionTimeout(kUiaTimeoutMs);
    automation2->Release();
  }
  automation_ = automation;
  return true;
}

std::wstring UiaSelectionReader::ReadSelection() {
  std::wstring result;
  if (!EnsureAutomation()) return result;

  IUIAutomationElement* element = nullptr;
  if (FAILED(automation_->GetFocusedElement(&element)) || !element) {
    return result;
  }

  IUIAutomationTextPattern* pattern = nullptr;
  HRESULT hr = element->GetCurrentPatternAs(
      UIA_TextPatternId, IID_PPV_ARGS(&pattern));
  if (SUCCEEDED(hr) && pattern) {
    IUIAutomationTextRangeArray* ranges = nullptr;
    if (SUCCEEDED(pattern->GetSelection(&ranges)) && ranges) {
      int count = 0;
      ranges->get_Length(&count);
      for (int i = 0; i < count; ++i) {
        IUIAutomationTextRange* range = nullptr;
        if (FAILED(ranges->GetElement(i, &range)) || !range) continue;
        BSTR text = nullptr;
        if (SUCCEEDED(range->GetText(-1, &text)) && text) {
          result.append(text, SysStringLen(text));
          SysFreeString(text);
        }
        range->Release();
      }
      ranges->Release();
    }
    pattern->Release();
  }
  element->Release();
  return result;
}

std::wstring UiaSelectionReader::ReadSelectionContext() {
  std::wstring result;
  if (!EnsureAutomation()) return result;

  IUIAutomationElement* element = nullptr;
  if (FAILED(automation_->GetFocusedElement(&element)) || !element) {
    return result;
  }

  // FindTextPattern takes ownership of |element|.
  IUIAutomationTextPattern* pattern = FindTextPattern(automation_, element);
  element = nullptr;
  if (!pattern) return result;

  IUIAutomationTextRangeArray* ranges = nullptr;
  if (FAILED(pattern->GetSelection(&ranges)) || !ranges) {
    if (ranges) ranges->Release();
    pattern->Release();
    return result;
  }

  int count = 0;
  ranges->get_Length(&count);
  if (count <= 0) {
    ranges->Release();
    pattern->Release();
    return result;
  }

  IUIAutomationTextRange* range = nullptr;
  if (FAILED(ranges->GetElement(0, &range)) || !range) {
    if (range) range->Release();
    ranges->Release();
    pattern->Release();
    return result;
  }
  ranges->Release();

  // Context: the enclosing paragraph, falling back to the enclosing line.
  // Each attempt clones the selection range so it stays intact.
  auto context_for = [range](TextUnit unit) {
    std::wstring text;
    IUIAutomationTextRange* clone = nullptr;
    if (SUCCEEDED(range->Clone(&clone)) && clone) {
      if (SUCCEEDED(clone->ExpandToEnclosingUnit(unit))) {
        BSTR bstr = nullptr;
        if (SUCCEEDED(clone->GetText(1000, &bstr)) && bstr) {
          text.assign(bstr, SysStringLen(bstr));
          SysFreeString(bstr);
        }
      }
      clone->Release();
    }
    return text;
  };
  result = context_for(TextUnit_Paragraph);
  if (result.empty()) {
    result = context_for(TextUnit_Line);
  }

  range->Release();
  pattern->Release();
  return result;
}

bool UiaSelectionReader::ReadWordAtPoint(POINT pt, std::wstring* word,
                                         std::wstring* context) {
  if (!word || !context) return false;
  word->clear();
  context->clear();
  if (!EnsureAutomation()) return false;

  IUIAutomationElement* element = nullptr;
  if (FAILED(automation_->ElementFromPoint(pt, &element)) || !element) {
    return false;
  }

  // Find a TextPattern, walking up the control view if needed: browsers
  // expose it on the document element, not on the leaf under the cursor.
  // FindTextPattern takes ownership of |element|.
  IUIAutomationTextPattern* pattern = FindTextPattern(automation_, element);
  element = nullptr;
  if (!pattern) return false;

  IUIAutomationTextRange* range = nullptr;
  bool ok = SUCCEEDED(pattern->RangeFromPoint(pt, &range)) && range;
  if (ok) ok = SUCCEEDED(range->ExpandToEnclosingUnit(TextUnit_Word));
  if (ok) {
    BSTR text = nullptr;
    if (SUCCEEDED(range->GetText(64, &text)) && text) {
      word->assign(text, SysStringLen(text));
      SysFreeString(text);
    } else {
      ok = false;
    }
  }

  // Validate geometrically: RangeFromPoint snaps to the nearest text even
  // over images or blank space, so only accept the word when one of its
  // bounding rectangles (left, top, width, height per rect, screen px)
  // contains the point, with a small tolerance for sub-pixel edges.
  bool inside = false;
  if (ok) {
    SAFEARRAY* rects = nullptr;
    if (SUCCEEDED(range->GetBoundingRectangles(&rects)) && rects) {
      LONG lower = 0;
      LONG upper = -1;
      if (SafeArrayGetDim(rects) == 1 &&
          SUCCEEDED(SafeArrayGetLBound(rects, 1, &lower)) &&
          SUCCEEDED(SafeArrayGetUBound(rects, 1, &upper)) && upper >= lower) {
        double* data = nullptr;
        if (SUCCEEDED(SafeArrayAccessData(
                rects, reinterpret_cast<void**>(&data))) &&
            data) {
          const LONGLONG count = static_cast<LONGLONG>(upper) - lower + 1;
          for (LONGLONG i = 0; i + 3 < count; i += 4) {
            const double left = data[i];
            const double top = data[i + 1];
            const double right = left + data[i + 2];
            const double bottom = top + data[i + 3];
            const double low_x = std::min(left, right);
            const double high_x = std::max(left, right);
            const double low_y = std::min(top, bottom);
            const double high_y = std::max(top, bottom);
            if (pt.x >= low_x - 2 && pt.x <= high_x + 2 && pt.y >= low_y - 2 &&
                pt.y <= high_y + 2) {
              inside = true;
              break;
            }
          }
          SafeArrayUnaccessData(rects);
        }
      }
      SafeArrayDestroy(rects);
    }
  }

  if (!inside || word->empty()) {
    if (range) range->Release();
    pattern->Release();
    return false;
  }

  // Context: the enclosing paragraph, falling back to the enclosing line.
  // Each attempt clones the word range so the word range stays intact.
  auto context_for = [range](TextUnit unit) {
    std::wstring text;
    IUIAutomationTextRange* clone = nullptr;
    if (SUCCEEDED(range->Clone(&clone)) && clone) {
      if (SUCCEEDED(clone->ExpandToEnclosingUnit(unit))) {
        BSTR bstr = nullptr;
        if (SUCCEEDED(clone->GetText(1000, &bstr)) && bstr) {
          text.assign(bstr, SysStringLen(bstr));
          SysFreeString(bstr);
        }
      }
      clone->Release();
    }
    return text;
  };
  *context = context_for(TextUnit_Paragraph);
  if (context->empty()) {
    *context = context_for(TextUnit_Line);
  }

  range->Release();
  pattern->Release();
  return true;
}
