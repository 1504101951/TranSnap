#include "mcp_accessibility.h"

#include <algorithm>
#include <string_view>
#include <stdexcept>
#include <utility>

#include "selection_context.h"
#include "text_encoding.h"
#include "windows_system.h"

namespace mcp {
namespace {

using uia::ComPtr;
using namespace protocol::mcp;

struct AutomationString {
  BSTR value = nullptr;

  AutomationString() = default;
  AutomationString(const AutomationString&) = delete;
  AutomationString& operator=(const AutomationString&) = delete;
  ~AutomationString() { ::SysFreeString(value); }

  std::wstring Text() const { return value ? std::wstring(value, ::SysStringLen(value)) : L""; }
};

template <typename T>
ComPtr<T> Pattern(IUIAutomationElement* element, PATTERNID pattern) {
  ComPtr<T> result;
  if (element) element->GetCurrentPatternAs(pattern, IID_PPV_ARGS(&result));
  return result;
}

struct Role {
  const char* name;
  bool interactive;
};

Role Describe(CONTROLTYPEID type, bool secure) {
  if (secure) return {"securetextfield", true};
  switch (type) {
    case UIA_ButtonControlTypeId: return {"button", true};
    case UIA_CheckBoxControlTypeId: return {"checkbox", true};
    case UIA_RadioButtonControlTypeId: return {"radiobutton", true};
    case UIA_ComboBoxControlTypeId: return {"combobox", true};
    case UIA_EditControlTypeId: return {"textfield", true};
    case UIA_HyperlinkControlTypeId: return {"link", true};
    case UIA_MenuItemControlTypeId: return {"menuitem", true};
    case UIA_SplitButtonControlTypeId: return {"menubutton", true};
    case UIA_SliderControlTypeId: return {"slider", true};
    case UIA_SpinnerControlTypeId: return {"incrementor", true};
    case UIA_TreeItemControlTypeId: return {"disclosuretriangle", true};
    case UIA_TabItemControlTypeId: return {"tab", true};
    case UIA_DataItemControlTypeId: return {"cell", true};
    case UIA_ListItemControlTypeId: return {"row", true};
    case UIA_ListControlTypeId: return {"list", false};
    case UIA_TreeControlTypeId: return {"tree", false};
    case UIA_MenuControlTypeId: return {"menu", false};
    case UIA_MenuBarControlTypeId: return {"menubar", false};
    case UIA_TabControlTypeId: return {"tabgroup", false};
    case UIA_TableControlTypeId:
    case UIA_DataGridControlTypeId: return {"table", false};
    case UIA_ToolBarControlTypeId: return {"toolbar", false};
    case UIA_DocumentControlTypeId: return {"document", false};
    case UIA_ImageControlTypeId: return {"image", false};
    case UIA_WindowControlTypeId: return {"window", false};
    case UIA_TextControlTypeId: return {"statictext", false};
    case UIA_PaneControlTypeId:
    case UIA_GroupControlTypeId: return {"group", false};
    default: return {"unknown", false};
  }
}

bool Secure(IUIAutomationElement* element) {
  BOOL secure = TRUE;
  return element->get_CurrentIsPassword(&secure) != S_OK || secure;
}

bool Web(IUIAutomationElement* element, CONTROLTYPEID type) {
  if (type != UIA_DocumentControlTypeId) return false;
  AutomationString framework;
  return SUCCEEDED(element->get_CurrentFrameworkId(&framework.value)) &&
         std::string_view(selection_context::Kind(type, framework.Text())) == selection_context::kWeb;
}

bool Allowed(IUIAutomationElement* element, const Window& window, const Policy& policy) {
  int pid = 0;
  if (FAILED(element->get_CurrentProcessId(&pid)) || !pid) return false;
  const auto process = static_cast<DWORD>(pid);
  if (process == window.pid) return true;
  return process != ::GetCurrentProcessId() && !policy.Blocked(windows_system::ProcessImagePath(process));
}

bool Attached(IUIAutomation* automation, const Node& node) {
  auto current = node.element;
  for (int depth = 0; current && depth < selection_context::kMaximumAncestors; ++depth) {
    UIA_HWND handle = nullptr;
    if (SUCCEEDED(current->get_CurrentNativeWindowHandle(&handle)) && handle) {
      return ::GetAncestor(reinterpret_cast<HWND>(handle), GA_ROOT) == node.window.handle;
    }
    current = uia::Parent(automation, current.Get());
  }
  return false;
}

std::wstring Truncate(std::wstring value) {
  if (value.size() > 120) {
    value.resize(120);
    if (IS_HIGH_SURROGATE(value.back())) value.pop_back();
  }
  return value;
}

std::wstring FieldValue(IUIAutomationElement* element) {
  auto value = Pattern<IUIAutomationValuePattern>(element, UIA_ValuePatternId);
  AutomationString content;
  if (!value || FAILED(value->get_CurrentValue(&content.value))) return {};
  return Truncate(content.Text());
}

bool Contains(const std::wstring& text, const std::wstring& needle) {
  return needle.empty() || ::FindNLSStringEx(LOCALE_NAME_INVARIANT, FIND_FROMSTART | NORM_IGNORECASE,
      text.c_str(), -1, needle.c_str(), -1, nullptr, nullptr, nullptr, 0) >= 0;
}

void Check(const Cancelled& cancelled) {
  if (cancelled()) throw std::runtime_error(kExpired);
}

}

void Accessibility::Connect() {
  if (!automation_) automation_ = uia::Automation();
  if (automation_ && !walker_) automation_->get_ControlViewWalker(&walker_);
  if (!walker_) throw std::runtime_error("Windows UI Automation is unavailable.");
}

Node Accessibility::Resolve(const Desktop& desktop, const std::string& ref) {
  const auto id = ParseReference(ref);
  for (const auto& tree : trees_) {
    if (tree.id != id.snapshot || id.ordinal > tree.items.size()) continue;
    auto node = tree.items[id.ordinal - 1];
    if (!node.window.Current()) throw std::runtime_error(kStale);
    const auto window = desktop.ById(node.window.Id());
    if (window.pid != node.window.pid || !Allowed(node.element.Get(), window, desktop.policy) ||
        !Attached(automation_.Get(), node)) throw std::runtime_error(kStale);
    node.window = window;
    return node;
  }
  throw std::runtime_error(kStale);
}

std::string Accessibility::Snapshot(const Desktop& desktop, const Request& request, const Cancelled& cancelled) {
  Connect();
  std::vector<Node> roots;
  if (request.Has("root")) {
    roots.push_back(Resolve(desktop, request.Text("root")));
  } else {
    std::vector<Window> targets;
    if (request.Has("app")) targets = desktop.Find(request.Text("app"));
    else if (request.Window()) targets.push_back(desktop.ById(request.Window()));
    else targets.push_back(desktop.Frontmost());
    for (const auto& window : targets) {
      Check(cancelled);
      Element root;
      if (SUCCEEDED(automation_->ElementFromHandle(window.handle, &root)) && root) {
        roots.push_back({window, root, false});
      }
    }
  }
  if (roots.empty()) throw std::runtime_error("No accessible window for this application. Call app(action: \"windows\").");
  auto role = FoldWindowsName(Utf16FromUtf8(request.Text("role")));
  if (role.starts_with(L"ax")) role.erase(0, 2);
  const auto needle = Utf16FromUtf8(request.Text("text"));
  const bool filter = request.Has("role") || request.Has("text");
  const bool interactive = !filter && request.Flag("interactive_only", true);
  const auto max_depth = filter ? 50 : std::min(50, request.Number("max_depth", 10));
  const size_t limit = filter ? 50 : 400;
  const auto deadline = ::GetTickCount64() + 2000;
  Tree tree{next_++, {}};
  const auto label = "@s" + std::to_string(tree.id);
  std::string rows;
  auto walk = [&](auto&& visit, const Window& window, const Element& element, int depth, bool web) -> bool {
    Check(cancelled);
    if (tree.items.size() >= limit || ::GetTickCount64() >= deadline) return false;
    CONTROLTYPEID type = 0;
    if (FAILED(element->get_CurrentControlType(&type)) || !Allowed(element.Get(), window, desktop.policy)) return true;
    const bool secure = Secure(element.Get());
    const auto kind = Describe(type, secure);
    web = web || Web(element.Get(), type);
    if ((role.empty() || role == Utf16FromUtf8(kind.name)) &&
        (!interactive || kind.interactive || Pattern<IUIAutomationInvokePattern>(element.Get(), UIA_InvokePatternId))) {
      AutomationString caption;
      if (!secure) element->get_CurrentName(&caption.value);
      const auto name = Truncate(caption.Text());
      const auto value = secure ? L"" : FieldValue(element.Get());
      if (Contains(name, needle) || Contains(value, needle)) {
        BOOL enabled = FALSE;
        element->get_CurrentIsEnabled(&enabled);
        RECT bounds{};
        element->get_CurrentBoundingRectangle(&bounds);
        auto location = desktop.Locate(bounds);
        tree.items.push_back({window, element, web});
        rows += "\n" + label + ":e" + std::to_string(tree.items.size()) + "\t" + std::to_string(depth) +
                "\t" + kind.name + "\t" + Cell(Utf8FromUtf16(name.c_str())) + "\t" +
                Cell(Utf8FromUtf16(value.c_str())) + (enabled ? "\ttrue\t" : "\tfalse\t") +
                (location ? location->Fields() : "\t\t\t\t");
      }
    }
    if (secure || depth >= max_depth) return true;
    Element child;
    if (FAILED(walker_->GetFirstChildElement(element.Get(), &child))) return false;
    while (child) {
      if (!visit(visit, window, child, depth + 1, web)) return false;
      Element sibling;
      if (FAILED(walker_->GetNextSiblingElement(child.Get(), &sibling))) return false;
      child = std::move(sibling);
    }
    return true;
  };
  bool complete = true;
  for (const auto& root : roots) {
    if (!walk(walk, root.window, root.element, 0, root.web)) {
      complete = false;
      break;
    }
    if (!root.window.Current()) throw std::runtime_error(kStale);
  }
  trees_.push_back(std::move(tree));
  if (trees_.size() > 8) trees_.pop_front();
  return Result("snapshot " + label + (complete ? " complete" : " incomplete; expand a ref with root or narrow the target") +
                "\nref\tdepth\trole\tname\tvalue\tenabled\tdisplay_index\tx\ty\twidth\theight" + rows);
}

Node Accessibility::Hit(const Desktop& desktop, const Window& window, POINT point, const Cancelled& cancelled) {
  Connect();
  Element current;
  if (FAILED(automation_->ElementFromHandle(window.handle, &current))) return {window, {}, false};
  bool web = false;
  const auto deadline = ::GetTickCount64() + 1500;
  for (int depth = 0; current && depth < selection_context::kMaximumAncestors; ++depth) {
    Check(cancelled);
    if (!Allowed(current.Get(), window, desktop.policy)) throw std::runtime_error(kBlocked);
    CONTROLTYPEID type = 0;
    current->get_CurrentControlType(&type);
    web = web || Web(current.Get(), type);
    if (Secure(current.Get())) break;
    Element child;
    if (FAILED(walker_->GetFirstChildElement(current.Get(), &child))) break;
    while (child) {
      Check(cancelled);
      if (::GetTickCount64() >= deadline) return {window, {}, web};
      RECT bounds{};
      if (SUCCEEDED(child->get_CurrentBoundingRectangle(&bounds)) && ::PtInRect(&bounds, point)) break;
      Element sibling;
      if (FAILED(walker_->GetNextSiblingElement(child.Get(), &sibling))) return {window, {}, web};
      child = std::move(sibling);
    }
    if (!child) break;
    current = std::move(child);
  }
  return {window, current, web};
}

void Accessibility::CheckMenuItem(IUIAutomationElement* element) {
  if (!element) return;
  CONTROLTYPEID type = 0;
  if (FAILED(element->get_CurrentControlType(&type))) throw std::runtime_error(kStale);
  if (type != UIA_MenuItemControlTypeId) return;
  BOOL enabled = FALSE;
  if (FAILED(element->get_CurrentIsEnabled(&enabled)) || !enabled) {
    throw std::runtime_error("The menu item is disabled.");
  }
  AutomationString shortcut;
  if (FAILED(element->get_CurrentAcceleratorKey(&shortcut.value))) throw std::runtime_error(kStale);
  if (::SysStringLen(shortcut.value)) ParseKeys(Utf8FromUtf16(shortcut.value));
}

bool Accessibility::Press(const Node& node, const Cancelled& cancelled) {
  if (!node.element || !Attached(automation_.Get(), node)) return false;
  Element target = node.element;
  for (int depth = 0; target && depth < 8; ++depth) {
    BOOL enabled = FALSE;
    CONTROLTYPEID type = 0;
    if (FAILED(target->get_CurrentIsEnabled(&enabled)) || !enabled ||
        FAILED(target->get_CurrentControlType(&type)) || type == UIA_WindowControlTypeId ||
        type == UIA_DocumentControlTypeId) return false;
    if (target.Get() != node.element.Get()) CheckMenuItem(target.Get());
    if (auto press = Pattern<IUIAutomationInvokePattern>(target.Get(), UIA_InvokePatternId)) {
      Check(cancelled);
      if (FAILED(press->Invoke())) throw std::runtime_error("UI Automation could not confirm the button press.");
      return true;
    }
    if (auto toggle = Pattern<IUIAutomationTogglePattern>(target.Get(), UIA_TogglePatternId)) {
      Check(cancelled);
      if (FAILED(toggle->Toggle())) throw std::runtime_error("UI Automation could not confirm the toggle.");
      return true;
    }
    if (auto selection = Pattern<IUIAutomationSelectionItemPattern>(target.Get(), UIA_SelectionItemPatternId)) {
      Check(cancelled);
      if (FAILED(selection->Select())) throw std::runtime_error("UI Automation could not confirm the selection.");
      return true;
    }
    if (!node.web || Secure(target.Get())) break;
    target = uia::Parent(automation_.Get(), target.Get());
  }
  return false;
}

bool Accessibility::ReplaceSelection(const Node& node, const std::wstring& text, const Cancelled& cancelled) {
  if (!node.element || Secure(node.element.Get()) || !Attached(automation_.Get(), node)) return false;
  const auto value = Pattern<IUIAutomationValuePattern>(node.element.Get(), UIA_ValuePatternId);
  BOOL read_only = TRUE;
  if (!value || FAILED(value->get_CurrentIsReadOnly(&read_only)) || read_only) return false;
  AutomationString before;
  if (FAILED(value->get_CurrentValue(&before.value))) return false;
  std::wstring expected = text;
  if (::SysStringLen(before.value) > 0) {
    const auto content = Pattern<IUIAutomationTextPattern>(node.element.Get(), UIA_TextPatternId);
    ComPtr<IUIAutomationTextRangeArray> ranges;
    ComPtr<IUIAutomationTextRange> selected, prefix, suffix;
    int length = 0;
    if (!content || FAILED(content->GetSelection(&ranges)) || !ranges ||
        FAILED(ranges->get_Length(&length)) || length != 1 ||
        FAILED(ranges->GetElement(0, &selected)) || !selected ||
        FAILED(content->get_DocumentRange(&prefix)) || !prefix ||
        FAILED(prefix->Clone(&suffix)) || !suffix) return false;
    constexpr auto start = TextPatternRangeEndpoint_Start;
    constexpr auto end = TextPatternRangeEndpoint_End;
    AutomationString left, middle, right;
    if (FAILED(prefix->MoveEndpointByRange(end, selected.Get(), start)) ||
        FAILED(suffix->MoveEndpointByRange(start, selected.Get(), end)) ||
        FAILED(prefix->GetText(-1, &left.value)) || FAILED(selected->GetText(-1, &middle.value)) ||
        FAILED(suffix->GetText(-1, &right.value)) || left.Text() + middle.Text() + right.Text() != before.Text()) {
      return false;
    }
    expected = left.Text() + text + right.Text();
  }
  Check(cancelled);
  if (!node.window.Current() || Secure(node.element.Get())) throw std::runtime_error(kStale);
  AutomationString replacement;
  replacement.value = ::SysAllocStringLen(expected.data(), static_cast<UINT>(expected.size()));
  if (!replacement.value) throw std::bad_alloc();
  const auto write = value->SetValue(replacement.value);
  AutomationString after;
  if (Secure(node.element.Get()) || FAILED(value->get_CurrentValue(&after.value))) {
    throw std::runtime_error("Unable to verify the text after editing. Observe before retrying.");
  }
  if (SUCCEEDED(write) && after.Text() == expected) return true;
  if (after.Text() != before.Text()) throw std::runtime_error("The field changed unexpectedly. Observe before retrying.");
  return false;
}

void Accessibility::Focus(const Node& node) {
  if (!node.element) return;
  BOOL focused = FALSE;
  if (SUCCEEDED(node.element->get_CurrentHasKeyboardFocus(&focused)) && focused) return;
  if (!Attached(automation_.Get(), node)) throw std::runtime_error(kStale);
  if (::GetForegroundWindow() == node.window.handle) node.element->SetFocus();
}

HWND Accessibility::FocusedWindow(const Node& node) {
  GUITHREADINFO info{};
  info.cbSize = sizeof(info);
  const DWORD thread = ::GetWindowThreadProcessId(node.window.handle, nullptr);
  if (!thread || !::GetGUIThreadInfo(thread, &info) || !info.hwndFocus ||
      ::GetAncestor(info.hwndFocus, GA_ROOT) != node.window.handle) {
    throw std::runtime_error("No keyboard focus inside the target window. Click a text field first.");
  }
  if (node.element) {
    BOOL focused = FALSE;
    UIA_HWND handle = nullptr;
    node.element->get_CurrentNativeWindowHandle(&handle);
    if (reinterpret_cast<HWND>(handle) != info.hwndFocus &&
        (FAILED(node.element->get_CurrentHasKeyboardFocus(&focused)) || !focused)) {
      throw std::runtime_error("The target does not have keyboard focus. Click it first.");
    }
  }
  return info.hwndFocus;
}

}
