#include "overlay_morph.h"

#include <cmath>

namespace overlay_morph {
namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kExpandPeriodMs = 300;
constexpr double kExpandDamping = 0.78;
constexpr double kExpandDurationMs = 450;
constexpr double kCollapseDurationMs = 220;
constexpr double kResizeDurationMs = 160;

bool Expanding(const Morph& morph) {
  return morph.to.width > morph.from.width;
}

double Spring(double elapsed_ms) {
  double natural = 2 * kPi / kExpandPeriodMs;
  double damped = natural * std::sqrt(1 - kExpandDamping * kExpandDamping);
  double decay = std::exp(-kExpandDamping * natural * elapsed_ms);
  return 1 - decay * (std::cos(damped * elapsed_ms) +
                      kExpandDamping * natural / damped * std::sin(damped * elapsed_ms));
}

double EaseInOut(double value) {
  return value < 0.5 ? 4 * std::pow(value, 3) : 1 - std::pow(2 - 2 * value, 3) / 2;
}

double Lerp(double from, double to, double progress) {
  return from + (to - from) * progress;
}

}

double Duration(const Morph& morph) {
  if (morph.from.width == morph.to.width) return kResizeDurationMs;
  return Expanding(morph) ? kExpandDurationMs : kCollapseDurationMs;
}

Frame At(const Morph& morph, double elapsed_ms) {
  double duration = Duration(morph);
  if (elapsed_ms >= duration) {
    return morph.to;
  }
  double progress = morph.from.width == morph.to.width
                        ? 1 - std::pow(1 - elapsed_ms / duration, 3)
                        : Expanding(morph) ? Spring(elapsed_ms) : EaseInOut(elapsed_ms / duration);
  return {Lerp(morph.from.left, morph.to.left, progress), Lerp(morph.from.top, morph.to.top, progress),
          Lerp(morph.from.width, morph.to.width, progress),
          Lerp(morph.from.height, morph.to.height, progress)};
}

}
