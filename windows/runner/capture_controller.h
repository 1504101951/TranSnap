#ifndef RUNNER_CAPTURE_CONTROLLER_H_
#define RUNNER_CAPTURE_CONTROLLER_H_

#include <functional>
#include <future>
#include <memory>
#include <string>
#include <vector>

#include "auxiliary_window.h"
#include "capture_run.h"
#include "live_overlay.h"
#include "video_player.h"

class ScreenshotController;

class CaptureController {
 public:
  CaptureController(PlatformBridge& bridge, ScreenshotController& screenshots);
  ~CaptureController();

  void WarmUp();
  void Start(const Display& display, const flutter::EncodableMap& args);
  void BeforeScreenshot(bool screen);
  void ScreenshotLoaded();
  void CompositeScreenshot(PixelImage& image, RECT display) const;
  void EditorClosed();
  void EditorShown();
  void PublishLive(const flutter::EncodableMap& args);
  void Stop();
  void Mouse(UINT message, POINT point);
  void Refresh();
  bool ConfirmQuit();
  bool Active() const;
  bool Pending() const;
  bool Live() const;
  int Countdown() const { return countdown_; }
  void OnStatus(std::function<void()> notify) { on_status_ = std::move(notify); }

 private:
  using Map = flutter::EncodableMap;
  using Value = flutter::EncodableValue;
  void ShowControls();
  void ShowResult();
  void UpdateBounds(const Map& args);
  void Begin();
  void Launch();
  void Started(std::vector<CaptureSurface> surfaces);
  void LiveCommand(const std::string& action, const std::string& failure = {});
  void RecognizeLive(std::vector<CaptureSurface> surfaces);
  void Scrolled(ScrollUpdate update);
  void Finished(CaptureResult result);
  void Fail(std::string message);
  void Reset(bool restore);
  void Discard();
  bool AcceptsDiscard();
  void ScheduleRelease();
  void Tick();
  void Notify();
  void Hint(const std::string& message, bool error);
  void Background(std::function<void()> task);
  void SaveVideo(const std::string& format, bool copy, PlatformBridge::Result result);
  void SaveImage(const Map& args, PlatformBridge::Result result);
  void EndExport(const std::shared_ptr<video_io::Export>& job,
                 const std::filesystem::path& path, const std::string& error);
  void CancelExport();
  bool Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result);
  Map State() const;

  PlatformBridge& bridge_;
  ScreenshotController& screenshots_;
  std::function<void()> on_status_;
  std::shared_ptr<char> lifetime_ = std::make_shared<char>();
  std::unique_ptr<AuxiliaryWindow> window_;
  bool ready_ = false;
  unsigned release_ = 0;
  unsigned hint_ = 0;
  std::string id_;
  std::string phase_ = protocol::kPhaseIdle;
  std::string error_;
  std::string saved_;
  std::string saved_key_;
  bool kept_ = false;
  std::shared_ptr<CaptureRun> run_;
  std::unique_ptr<CaptureDecorations> decorations_;
  std::optional<ScrollExclusion> scroll_exclusion_;
  std::unique_ptr<LiveOverlay> overlay_;
  int generation_ = 0;
  std::string live_status_;
  int countdown_ = 0;
  int height_ = 0;
  int elapsed_ = -1;
  ULONGLONG deadline_ = 0;
  bool launching_ = false;
  bool waiting_for_editor_ = false;
  bool controls_visible_ = false;
  std::vector<std::future<void>> workers_;
  CaptureResult result_;
  std::unique_ptr<VideoPlayer> player_;
  std::shared_ptr<video_io::Export> exporting_;
  std::shared_ptr<flutter::MethodResult<Value>> copy_reply_;
};

#endif
