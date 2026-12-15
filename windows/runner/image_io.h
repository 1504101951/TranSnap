#ifndef RUNNER_IMAGE_IO_H_
#define RUNNER_IMAGE_IO_H_

#include <filesystem>
#include <string>

#include "image_pixels.h"

namespace image_io {

using Bytes = std::vector<uint8_t>;

Bytes Load(const std::filesystem::path& path);
PixelImage Decode(const Bytes& bytes, int longest_edge = 0);
Bytes Encode(const PixelImage& image);
std::filesystem::path Directory(const std::string& root, const std::wstring& category);
std::filesystem::path Publish(const std::filesystem::path& staging,
                              const std::filesystem::path& target);
std::filesystem::path Save(const std::string& root, const std::string& name, const Bytes& png);
void Reveal(const std::filesystem::path& path);

}

#endif
