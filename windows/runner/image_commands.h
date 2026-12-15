#ifndef RUNNER_IMAGE_COMMANDS_H_
#define RUNNER_IMAGE_COMMANDS_H_

#include <filesystem>
#include "platform_bridge.h"

bool HandleImageCommand(const PlatformBridge::Call& call, PlatformBridge::Result& result,
                        const std::filesystem::path& stickers);

#endif
