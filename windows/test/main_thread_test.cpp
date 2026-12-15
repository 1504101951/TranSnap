#include <windows.h>

#include <gtest/gtest.h>

#include <memory>
#include <thread>

#include "image_pixels.h"
#include "main_thread.h"

namespace {

class CaptureDelivery : public testing::Test {
 protected:
  void SetUp() override {
    main_thread::Start();
    ASSERT_NE(main_thread::Window(), nullptr);
  }

  void TearDown() override { main_thread::Stop(); }
};

TEST_F(CaptureDelivery, ShutdownReleasesFramesStillWaitingForDisplay) {
  auto frame = std::make_shared<PixelImage>(1600, 900);
  std::weak_ptr<PixelImage> pending = frame;
  main_thread::Post([frame]() { frame->bgra.front() = 255; });
  frame.reset();
  EXPECT_FALSE(pending.expired());
  main_thread::Stop();
  EXPECT_TRUE(pending.expired());
}

TEST_F(CaptureDelivery, FramesArriveInOrderAndCanScheduleTheirOwnCompletion) {
  int state = 0;
  std::thread worker([&state]() {
    main_thread::Post([&state]() {
      state = 1;
      main_thread::Post([&state]() { state *= 10; });
    });
    main_thread::Post([&state]() { state += 2; });
  });
  worker.join();
  MSG message{};
  while (::PeekMessageW(&message, main_thread::Window(), WM_APP, 0xBFFF, PM_REMOVE)) {
    ::DispatchMessageW(&message);
  }
  EXPECT_EQ(state, 30);
}

}
