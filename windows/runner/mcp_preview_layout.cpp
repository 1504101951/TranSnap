#include "mcp_preview_layout.h"

#include <algorithm>

namespace mcp {

Frame PreviewFrame(Frame screen, double scale, double aspect, bool full, std::optional<Frame> compact) {
  const double gap_and_bar = 44 * scale;
  const double available_width = std::max(1.0, screen.width - (full ? 128 : 0) * scale);
  const double available_height = std::max(1.0, screen.height - gap_and_bar - (full ? 96 : 0) * scale);
  const double preferred = compact ? std::clamp(compact->width, 240 * scale, 640 * scale) : 320 * scale;
  const double width = std::min({full ? available_width : preferred, available_width, available_height * aspect});
  const double height = width / aspect + gap_and_bar;
  if (full) {
    return {screen.left + (screen.width - width) / 2, screen.top + (screen.height - height) / 2, width, height};
  }
  const auto right = screen.left + screen.width - width;
  const auto bottom = screen.top + screen.height - height;
  return {std::clamp(compact ? compact->left : right - 16 * scale, screen.left, std::max(screen.left, right)),
          std::clamp(compact ? compact->top : bottom - 16 * scale, screen.top, std::max(screen.top, bottom)),
          width, height};
}

Frame Transition(Frame start, Frame end, double elapsed) {
  const auto fraction = std::clamp(elapsed / 250.0, 0.0, 1.0);
  const auto weight = fraction * fraction * (3 - 2 * fraction);
  return {start.left + (end.left - start.left) * weight, start.top + (end.top - start.top) * weight,
          start.width + (end.width - start.width) * weight, start.height + (end.height - start.height) * weight};
}

HitPart PreviewHit(double x, double y, double width, double image_height, bool full) {
  if (x < 0 || x >= width || y < 0 || y >= image_height + 44) return HitPart::kOutside;
  if (y < image_height) {
    if (!full && x >= width - 22 && x < width - 8 && y >= image_height - 22 && y < image_height - 8) {
      return HitPart::kResize;
    }
    return HitPart::kMove;
  }
  const auto bar = y - image_height - 8;
  if (bar < 0) return HitPart::kOutside;
  if (bar >= 2 && bar < 34) {
    if (x >= width - 68 && x < width - 4) return HitPart::kStop;
    if (x >= width - 106 && x < width - 74) return HitPart::kFull;
  }
  return HitPart::kMove;
}

}
