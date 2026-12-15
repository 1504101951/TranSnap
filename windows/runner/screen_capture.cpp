#include "screen_capture.h"

#include <commctrl.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>

#include <atomic>
#include <cstring>
#include <stdexcept>

namespace {

using namespace winrt::Windows::Graphics;
using namespace winrt::Windows::Graphics::Capture;
using winrt::Windows::Graphics::DirectX::DirectXPixelFormat;
using winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
using Access = ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess;

constexpr wchar_t kExcluded[] = L"TranSnap.ExcludedFromCapture";
thread_local HHOOK scroll_hook = nullptr;

LRESULT CALLBACK ExclusionProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  if (message == WM_NCDESTROY) {
    ::RemovePropW(window, kExcluded);
    ::RemoveWindowSubclass(window, ExclusionProc, id);
  }
  return ::DefSubclassProc(window, message, wparam, lparam);
}

BOOL CALLBACK ScrollAffinity(HWND window, LPARAM enable) {
  if (!ScreenCapture::Excluded(window) && !::SetWindowDisplayAffinity(
          window, enable ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE) && ::IsWindowVisible(window)) {
    ::OutputDebugStringW(L"Could not set scroll capture affinity for a TranSnap window.");
  }
  return TRUE;
}

LRESULT CALLBACK OnShow(int code, WPARAM wparam, LPARAM lparam) {
  if (code >= 0) {
    const auto& event = *reinterpret_cast<const CWPSTRUCT*>(lparam);
    if (event.message == WM_WINDOWPOSCHANGING &&
        (reinterpret_cast<const WINDOWPOS*>(event.lParam)->flags & SWP_SHOWWINDOW) &&
        ::GetAncestor(event.hwnd, GA_ROOT) == event.hwnd) ScrollAffinity(event.hwnd, TRUE);
  }
  return ::CallNextHookEx(nullptr, code, wparam, lparam);
}

BOOL CALLBACK AddDisplay(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  if (::GetMonitorInfoW(monitor, &info)) {
    auto& displays = *reinterpret_cast<std::vector<Display>*>(data);
    displays.push_back({monitor, info.rcMonitor, info.rcWork,
                        FlutterDesktopGetDpiForMonitor(monitor) / 96.0, info.szDevice});
  }
  return TRUE;
}

GraphicsCaptureItem Item(HMONITOR monitor, HWND window) {
  RequireScreenCaptureSupport();
  auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
  GraphicsCaptureItem item{nullptr};
  const auto iid = winrt::guid_of<winrt::Windows::Graphics::Capture::IGraphicsCaptureItem>();
  winrt::check_hresult(monitor
      ? interop->CreateForMonitor(monitor, iid, winrt::put_abi(item))
      : interop->CreateForWindow(window, iid, winrt::put_abi(item)));
  return item;
}

struct FrameSignal {
  winrt::handle ready{winrt::check_pointer(::CreateEventW(nullptr, FALSE, FALSE, nullptr))};
  std::atomic_bool closed = false;
};

}

std::vector<Display> Displays() {
  std::vector<Display> result;
  ::EnumDisplayMonitors(nullptr, nullptr, AddDisplay, reinterpret_cast<LPARAM>(&result));
  return result;
}

void RequireScreenCaptureSupport() {
  if (!GraphicsCaptureSession::IsSupported()) {
    throw std::runtime_error("当前系统不支持屏幕采集（Windows.Graphics.Capture）。");
  }
}

void ScreenCapture::Exclude(HWND window, bool excluded) {
  winrt::check_bool(::SetWindowDisplayAffinity(window, excluded || scroll_hook ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE));
  if (excluded) {
    winrt::check_bool(::SetWindowSubclass(window, ExclusionProc, 1, 0));
    winrt::check_bool(::SetPropW(window, kExcluded, window));
  } else {
    ::RemovePropW(window, kExcluded);
    ::RemoveWindowSubclass(window, ExclusionProc, 1);
  }
}

bool ScreenCapture::Excluded(HWND window) {
  return ::GetPropW(window, kExcluded) != nullptr;
}

ScrollExclusion::ScrollExclusion() {
  scroll_hook = winrt::check_pointer(::SetWindowsHookExW(WH_CALLWNDPROC, OnShow, nullptr, ::GetCurrentThreadId()));
  ::EnumThreadWindows(::GetCurrentThreadId(), ScrollAffinity, TRUE);
  ::DwmFlush();
}

ScrollExclusion::~ScrollExclusion() {
  ::UnhookWindowsHookEx(scroll_hook);
  scroll_hook = nullptr;
  ::EnumThreadWindows(::GetCurrentThreadId(), ScrollAffinity, FALSE);
  ::DwmFlush();
}

struct ScreenCapture::Stream {
  winrt::com_ptr<ID3D11Device> device;
  winrt::com_ptr<ID3D11DeviceContext> context;
  winrt::com_ptr<ID3D11Texture2D> staging;
  IDirect3DDevice surface_device{nullptr};
  GraphicsCaptureItem item;
  SizeInt32 size;
  std::shared_ptr<FrameSignal> signal = std::make_shared<FrameSignal>();
  Direct3D11CaptureFramePool pool{nullptr};
  GraphicsCaptureSession session{nullptr};
  GraphicsCaptureItem::Closed_revoker closed;
  Direct3D11CaptureFramePool::FrameArrived_revoker arrived;

  Stream(HMONITOR monitor, HWND window, bool cursor)
      : item(Item(monitor, window)), size(item.Size()) {
    if (size.Width <= 0 || size.Height <= 0) throw std::runtime_error("采集目标不可见。");
    auto create = [&](D3D_DRIVER_TYPE driver) {
      return ::D3D11CreateDevice(nullptr, driver, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                  nullptr, 0, D3D11_SDK_VERSION, device.put(), nullptr, context.put());
    };
    if (FAILED(create(D3D_DRIVER_TYPE_HARDWARE))) {
      winrt::check_hresult(create(D3D_DRIVER_TYPE_WARP));
    }
    winrt::com_ptr<::IInspectable> surface;
    winrt::check_hresult(::CreateDirect3D11DeviceFromDXGIDevice(device.as<IDXGIDevice>().get(),
                                                                surface.put()));
    surface_device = surface.as<IDirect3DDevice>();
    pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
        surface_device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size);
    closed = item.Closed(winrt::auto_revoke, [state = signal](auto const&, auto const&) {
      state->closed = true;
      ::SetEvent(state->ready.get());
    });
    arrived = pool.FrameArrived(winrt::auto_revoke, [state = signal](auto const&, auto const&) {
      ::SetEvent(state->ready.get());
    });
    session = pool.CreateCaptureSession(item);
    session.IsCursorCaptureEnabled(cursor);
    session.StartCapture();
  }

  ~Stream() {
    arrived.revoke();
    closed.revoke();
    session.Close();
    pool.Close();
  }

  Direct3D11CaptureFrame NextFrame(DWORD timeout) {
    const auto deadline = ::GetTickCount64() + timeout;
    auto now = ::GetTickCount64();
    do {
      const auto remaining = static_cast<DWORD>(now < deadline ? deadline - now : 0);
      const auto wait = ::WaitForSingleObject(signal->ready.get(), remaining);
      if (wait == WAIT_FAILED) winrt::throw_last_error();
      if (wait != WAIT_OBJECT_0 || signal->closed) return nullptr;
      auto frame = pool.TryGetNextFrame();
      if (frame) {
        auto latest = pool.TryGetNextFrame();
        if (latest) frame = std::move(latest);
        const auto next_size = frame.ContentSize();
        if (next_size == size) return frame;
        frame.Close();
        if (next_size.Width > 0 && next_size.Height > 0) {
          size = next_size;
          pool.Recreate(surface_device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size);
        }
      }
      now = ::GetTickCount64();
    } while (now < deadline);
    return nullptr;
  }

  std::optional<PixelImage> Read(DWORD timeout, std::optional<RECT> region) {
    auto frame = NextFrame(timeout);
    if (!frame) return std::nullopt;
    const auto rect = region.value_or(RECT{0, 0, size.Width, size.Height});
    if (rect.left < 0 || rect.top < 0 || rect.right > size.Width || rect.bottom > size.Height ||
        rect.right <= rect.left || rect.bottom <= rect.top) {
      throw std::runtime_error("画面尺寸已变化，请在同一显示器中重新框选。");
    }
    winrt::com_ptr<ID3D11Texture2D> texture;
    winrt::check_hresult(frame.Surface().as<Access>()->GetInterface(IID_PPV_ARGS(texture.put())));
    const auto width = static_cast<UINT>(rect.right - rect.left);
    const auto height = static_cast<UINT>(rect.bottom - rect.top);
    D3D11_TEXTURE2D_DESC desc{};
    if (staging) staging->GetDesc(&desc);
    if (desc.Width != width || desc.Height != height) {
      desc.Width = width;
      desc.Height = height;
      desc.MipLevels = 1;
      desc.ArraySize = 1;
      desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
      desc.SampleDesc.Count = 1;
      desc.Usage = D3D11_USAGE_STAGING;
      desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
      staging = nullptr;
      winrt::check_hresult(device->CreateTexture2D(&desc, nullptr, staging.put()));
    }
    const D3D11_BOX box{static_cast<UINT>(rect.left), static_cast<UINT>(rect.top), 0,
                        static_cast<UINT>(rect.right), static_cast<UINT>(rect.bottom), 1};
    context->CopySubresourceRegion(staging.get(), 0, 0, 0, 0, texture.get(), 0, &box);
    PixelImage result(static_cast<int>(width), static_cast<int>(height));
    D3D11_MAPPED_SUBRESOURCE resource{};
    winrt::check_hresult(context->Map(staging.get(), 0, D3D11_MAP_READ, 0, &resource));
    const auto* data = static_cast<const uint8_t*>(resource.pData);
    for (size_t y = 0; y < height; ++y) {
      std::memcpy(result.bgra.data() + y * width * 4, data + y * resource.RowPitch,
                  static_cast<size_t>(width) * 4);
    }
    context->Unmap(staging.get(), 0);
    return result;
  }
};

ScreenCapture::ScreenCapture(HMONITOR monitor, bool cursor)
    : stream_(std::make_unique<Stream>(monitor, nullptr, cursor)) {}

ScreenCapture::ScreenCapture(HWND window, bool cursor)
    : stream_(std::make_unique<Stream>(nullptr, window, cursor)) {}

ScreenCapture::~ScreenCapture() = default;

std::optional<PixelImage> ScreenCapture::Read(DWORD timeout, std::optional<RECT> region) {
  return stream_->Read(timeout, region);
}

bool ScreenCapture::Closed() const {
  return stream_->signal->closed;
}
