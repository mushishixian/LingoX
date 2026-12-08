#include "uia_selection.h"

#include <UIAutomation.h>
#include <objbase.h>
#include <oleauto.h>

namespace {

// Per-call timeout for UIA requests to the target application (ms). Keeps a
// hung target from stalling the hotkey path.
constexpr DWORD kUiaTimeoutMs = 150;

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
