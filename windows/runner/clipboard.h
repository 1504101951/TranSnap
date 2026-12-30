#ifndef RUNNER_CLIPBOARD_H_
#define RUNNER_CLIPBOARD_H_

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "image_pixels.h"

namespace clipboard {

using Snapshot = std::vector<std::pair<unsigned, std::vector<uint8_t>>>;

std::optional<Snapshot> Capture();

void Restore(std::shared_ptr<const Snapshot> snapshot, unsigned long expected_sequence);

unsigned long Sequence();

PixelImage ReadImage();

bool SetImage(const std::vector<uint8_t>& png, const PixelImage& image);

bool SetFile(const std::wstring& path);

bool SetText(const std::string& text);

std::optional<std::string> ReadText();

void ReadCopiedText(std::function<void()> copy,
                    std::function<void(std::optional<std::string> text)> done);

}

#endif
