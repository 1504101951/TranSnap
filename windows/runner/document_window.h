#ifndef RUNNER_DOCUMENT_WINDOW_H_
#define RUNNER_DOCUMENT_WINDOW_H_

#include <memory>

#include "auxiliary_window.h"

class DocumentWindow {
 public:
  explicit DocumentWindow(PlatformBridge& bridge);
  ~DocumentWindow();

  void Choose();
  void ApplyTheme();

 private:
  struct Pages;
  bool Handle(const PlatformBridge::Call& call, PlatformBridge::Result& result);
  void Close();
  void Report(const std::string& error);

  PlatformBridge& bridge_;
  AuxiliaryWindow window_;
  std::shared_ptr<Pages> pages_;
  std::shared_ptr<char> opening_;
  int64_t next_id_ = 0;
};

#endif
