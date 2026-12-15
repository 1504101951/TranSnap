#ifndef RUNNER_UNINSTALL_DATA_H_
#define RUNNER_UNINSTALL_DATA_H_

#include <filesystem>

namespace uninstall {

void RemoveData(const std::filesystem::path& directory);

}

#endif
