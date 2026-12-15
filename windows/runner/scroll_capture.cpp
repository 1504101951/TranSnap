#include "scroll_capture.h"

#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <utility>

#include "capture_target.h"
#include "channel_values.h"
#include "protocol.h"
#include "uia_automation.h"

namespace {

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using channel_values::Get;
using channel_values::Require;

constexpr char kUnsupported[] = "该区域无法自动滚动，已改为手动滚动";

}

struct ScrollCapture::Target {
  HWND window = nullptr;
  DWORD process = 0;
  uia::ComPtr<IUIAutomationScrollPattern> bar;
  double previous = 0;
  int presses = 0;

  explicit Target(POINT center) {
    for (const auto& candidate : ApplicationWindows()) {
      if (!::PtInRect(&candidate.bounds, center)) continue;
      window = candidate.handle;
      process = candidate.process;
      break;
    }
    if (!window) return;
    auto automation = uia::Automation();
    uia::ComPtr<IUIAutomationElement> element;
    if (!automation || FAILED(automation->ElementFromPoint(center, &element))) return;
    for (int depth = 0; element && depth < 30; ++depth) {
      int pid = 0;
      if (FAILED(element->get_CurrentProcessId(&pid)) || static_cast<DWORD>(pid) != process) break;
      BOOL scrollable = FALSE;
      if (SUCCEEDED(element->GetCurrentPatternAs(UIA_ScrollPatternId, IID_PPV_ARGS(&bar))) && bar &&
          SUCCEEDED(bar->get_CurrentVerticallyScrollable(&scrollable)) && scrollable) return;
      bar.Reset();
      element = uia::Parent(automation.Get(), element.Get());
    }
  }

  bool AtBottom() const {
    double position = 0;
    return bar && SUCCEEDED(bar->get_CurrentVerticalScrollPercent(&position)) && position >= 99.9;
  }

  bool Move(const Map& decision, bool rewind) {
    DWORD current = 0;
    const DWORD thread = ::GetWindowThreadProcessId(window, &current);
    if (!thread || current != process || !::IsWindowVisible(window) || ::IsIconic(window)) return false;
    if (bar) {
      if (!rewind && (FAILED(bar->get_CurrentVerticalScrollPercent(&previous)) || previous < 0)) return false;
      const double next = rewind ? previous : std::min(100.0, previous + 100 * Require<double>(decision, "step"));
      return SUCCEEDED(bar->SetScrollPercent(UIA_ScrollPatternNoScroll, next));
    }
    GUITHREADINFO info{};
    info.cbSize = sizeof(info);
    HWND receiver = window;
    if (::GetGUIThreadInfo(thread, &info) && info.hwndFocus && ::GetAncestor(info.hwndFocus, GA_ROOT) == window) {
      receiver = info.hwndFocus;
    }
    const UINT key = rewind ? VK_UP : VK_DOWN;
    const LPARAM code = static_cast<LPARAM>(::MapVirtualKeyW(key, MAPVK_VK_TO_VSC)) << 16;
    const LPARAM down = code | (1L << 24) | 1;
    if (!rewind) presses = Require<int>(decision, "presses");
    for (int count = 0; count < presses; ++count) {
      if (!::PostMessageW(receiver, WM_KEYDOWN, key, down) ||
          !::PostMessageW(receiver, WM_KEYUP, key, down | static_cast<LPARAM>(0xC0000000u))) return false;
    }
    return presses > 0;
  }
};

ScrollCapture::ScrollCapture(std::string id, RECT bounds, double scale, bool automatic)
    : id_(std::move(id)), bounds_(bounds), scale_(scale), automatic_(automatic), available_(automatic) {}

ScrollCapture::~ScrollCapture() = default;

void ScrollCapture::TakeOver() {
  automatic_ = false;
  driving_ = false;
}

void ScrollCapture::Resume() {
  automatic_ = available_;
  driving_ = false;
}

ScrollUpdate ScrollCapture::Read(const PixelImage& image, const Analyze& analyze,
                                 const std::function<bool()>& can_drive) {
  ScrollUpdate update;
  if (automatic_ && !target_) {
    target_ = std::make_unique<Target>(POINT{(bounds_.left + bounds_.right) / 2, (bounds_.top + bounds_.bottom) / 2});
    if (!target_->window) {
      automatic_ = available_ = false;
      update.hint = kUnsupported;
      update.error = true;
    }
  }
  const auto driver = !automatic_ ? protocol::kScrollManual :
      target_->bar ? protocol::kScrollBar : protocol::kScrollKeys;
  Map request{{Value("id"), Value(id_)}, {Value("width"), Value(image.width)}, {Value("height"), Value(image.height)},
              {Value("top"), Value(0)}, {Value("bottom"), Value(0)}, {Value("automatic"), Value(true)},
              {Value("driver"), Value(driver)}, {Value("restart"), Value(!driving_)},
              {Value("atBottom"), Value(automatic_ && !driving_ && target_->AtBottom())},
              {Value("time"), Value(static_cast<int64_t>(::GetTickCount64()))}};
  request.emplace(Value("samples"), Value(ScrollImage::Samples(image)));
  const auto decision = analyze(std::move(request));
  if (const auto error = Get<std::string>(decision, "error")) throw std::runtime_error(*error);
  warning_ = Get<std::string>(decision, "mismatch").value_or("");
  const int before = image_.Frames();
  const int advance = Require<int>(decision, "advance");
  const int bottom = Require<int>(decision, "bottom");
  image_.Append(image, advance, bottom);
  update.frames = image_.Frames();
  update.height = image_.Height();
  const bool mark = !automatic_ && !warning_.empty();
  if (update.frames != before || mark != marked_) {
    marked_ = mark;
    update.preview = image_.Preview(static_cast<int>(std::lround(152 * scale_)),
                                    static_cast<int>(std::lround(240 * scale_)));
    if (mark) {
      const double ratio = static_cast<double>(update.preview->width) / image.width;
      const auto overlap = Require<int>(decision, "overlap");
      update.marked_top = std::max(0, update.preview->height - static_cast<int>(std::lround((bottom + overlap) * ratio)));
      update.marked_height = std::min(update.preview->height - update.marked_top,
                                     static_cast<int>(std::lround(overlap * ratio)));
    }
  }
  if (!automatic_) {
    if (update.hint.empty() && ::GetTickCount64() >= hint_at_) {
      if (mark) {
        update.hint = "请往回滚，直到右下角红框里的内容回到选区";
        update.error = true;
      } else if (advance && Require<double>(decision, "shiftRatio") > 0.6) {
        update.hint = "滚动较快，请放慢";
      }
      if (!update.hint.empty()) hint_at_ = ::GetTickCount64() + 1000;
    }
    return update;
  }
  if (!can_drive()) return update;
  driving_ = true;
  const auto action = Require<std::string>(decision, "action");
  if (action == protocol::kScrollWait) return update;
  if (action == protocol::kScrollBottom) {
    driving_ = false;
    update.bottom = true;
    update.hint = "已到底部，已暂停";
    return update;
  }
  const bool rewind = action == protocol::kScrollRewind;
  if ((rewind || action == protocol::kScrollAdvance) && target_->Move(decision, rewind)) return update;
  driving_ = false;
  if (target_->bar && !rewind) {
    target_->bar.Reset();
  } else {
    automatic_ = available_ = false;
    update.hint = kUnsupported;
    update.error = true;
  }
  return update;
}
