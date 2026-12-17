#include "uninstall_data.h"

#include <windows.h>
#include <winrt/base.h>

#include <stdexcept>
#include <system_error>

#include "protocol.h"

namespace {

enum class Entry { root, folder, file, child };

void Remove(const std::filesystem::path& path, Entry entry) {
  const auto raw = ::CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES | DELETE, FILE_SHARE_READ, nullptr,
                                 OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    const auto error = ::GetLastError();
    if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND) return;
    throw std::system_error(static_cast<int>(error), std::system_category());
  }
  winrt::handle handle(raw);
  FILE_ATTRIBUTE_TAG_INFO info{};
  if (!::GetFileInformationByHandleEx(handle.get(), FileAttributeTagInfo, &info, sizeof(info))) {
    throw std::system_error(static_cast<int>(::GetLastError()), std::system_category());
  }
  const bool directory = (info.FileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
  if (!(info.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
    if (entry == Entry::root) {
      if (!directory) throw std::invalid_argument("TranSnap 数据目录不是普通目录，已停止清理。");
      for (const auto* file : {protocol::kPreferencesFile, L"preferences.json.tmp", protocol::kControlLogFile,
                               L"translation_history.sqlite", L"translation_history.sqlite-wal",
                               L"translation_history.sqlite-shm", L"translation_history.sqlite-journal"}) {
        Remove(path / file, Entry::file);
      }
      for (const auto* folder : {protocol::kFontsDirectoryName, L"ScreenshotHistory",
                                 protocol::kRecordingsDirectory, protocol::kSpeechDirectory}) Remove(path / folder, Entry::folder);
      if (!std::filesystem::is_empty(path)) return;
    } else if (directory && entry != Entry::file) {
      for (const auto& child : std::filesystem::directory_iterator(path)) Remove(child.path(), Entry::child);
    } else if (entry == Entry::folder) {
      return;
    }
  }
  FILE_DISPOSITION_INFO disposition{TRUE};
  if (!::SetFileInformationByHandle(handle.get(), FileDispositionInfo, &disposition, sizeof(disposition))) {
    throw std::system_error(static_cast<int>(::GetLastError()), std::system_category());
  }
}

}

void uninstall::RemoveData(const std::filesystem::path& directory) {
  if (!directory.is_absolute() || directory.filename() != protocol::kDataDirectoryName) {
    throw std::invalid_argument("无法确定当前用户的 TranSnap 数据目录。");
  }
  Remove(directory, Entry::root);
}
