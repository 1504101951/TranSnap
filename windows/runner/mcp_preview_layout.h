#ifndef RUNNER_MCP_PREVIEW_LAYOUT_H_
#define RUNNER_MCP_PREVIEW_LAYOUT_H_

#include <optional>

#include "overlay_morph.h"

namespace mcp {

using Frame = overlay_morph::Frame;

Frame PreviewFrame(Frame screen, double scale, double aspect, bool full, std::optional<Frame> compact);
Frame Transition(Frame start, Frame end, double elapsed);
enum class HitPart { kOutside, kMove, kResize, kFull, kStop };
HitPart PreviewHit(double x, double y, double width, double image_height, bool full);

}

#endif
