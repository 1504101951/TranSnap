#ifndef RUNNER_UIA_AUTOMATION_H_
#define RUNNER_UIA_AUTOMATION_H_

#include <windows.h>
#include <uiautomation.h>
#include <wrl/client.h>

namespace uia {

using Microsoft::WRL::ComPtr;

constexpr int kTimeoutMilliseconds = 1000;

inline ComPtr<IUIAutomation> Automation() {
  ComPtr<IUIAutomation> automation;
  ::CoCreateInstance(__uuidof(CUIAutomation8), nullptr, CLSCTX_INPROC_SERVER,
                     IID_PPV_ARGS(&automation));
  ComPtr<IUIAutomation2> timed;
  if (automation && SUCCEEDED(automation.As(&timed))) {
    timed->put_ConnectionTimeout(kTimeoutMilliseconds);
    timed->put_TransactionTimeout(kTimeoutMilliseconds);
  }
  return automation;
}

inline bool IsPassword(IUIAutomationElement* element) {
  BOOL password = FALSE;
  return element && SUCCEEDED(element->get_CurrentIsPassword(&password)) && password;
}

inline ComPtr<IUIAutomationElement> Parent(IUIAutomation* automation, IUIAutomationElement* element) {
  ComPtr<IUIAutomationTreeWalker> walker;
  ComPtr<IUIAutomationElement> parent;
  if (SUCCEEDED(automation->get_RawViewWalker(&walker))) {
    walker->GetParentElement(element, &parent);
  }
  return parent;
}

}

#endif
