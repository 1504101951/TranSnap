#ifndef RUNNER_MCP_PREVIEW_PAINT_H_
#define RUNNER_MCP_PREVIEW_PAINT_H_

#include "layer_canvas.h"
#include "mcp_control.h"
#include "mcp_preview_layout.h"

namespace mcp {

struct PreviewContent {
  double scale = 1;
  bool dark = false;
  bool opaque = true;
  uint32_t accent = 0;
  bool full = false;
  bool hover = false;
  bool reduced_motion = false;
  HitPart hit = HitPart::kOutside;
  std::wstring title;
  std::wstring status;
  std::wstring placeholder;
  std::unique_ptr<PixelImage> pixels;
  RECT source{};
  Strokes marks;
  uint64_t marked = 0;
  void Paint(LayerCanvas& canvas, float width, float height, uint64_t now) const;
};

inline constexpr double kPreviewPadding = 25.5;
inline constexpr uint32_t kControlOrange = 0xff9500;

}

#endif
