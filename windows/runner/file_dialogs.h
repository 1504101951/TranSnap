#ifndef RUNNER_FILE_DIALOGS_H_
#define RUNNER_FILE_DIALOGS_H_

#include <filesystem>
#include <optional>
#include <string>
#include <vector>

namespace file_dialogs {

std::vector<std::filesystem::path> ChooseDocument(std::string& error);

std::optional<std::filesystem::path> ChooseImage(std::string& error);

std::optional<std::filesystem::path> ChooseDirectory(std::string& error);

std::optional<std::filesystem::path> ChooseGlossaryFile(std::string& error);

std::optional<std::filesystem::path> ChooseApplication(std::string& error);

std::optional<std::filesystem::path> ChooseSaveLocation(
    const std::string& suggested_name,
    std::string& error);

}

#endif
