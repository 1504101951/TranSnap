#ifndef RUNNER_ANIMATION_EXPORT_H_
#define RUNNER_ANIMATION_EXPORT_H_

#include <filesystem>

namespace video_io {

struct Export;
void ExportAnimation(Export& job, const std::filesystem::path& path, bool gif);

}

#endif
