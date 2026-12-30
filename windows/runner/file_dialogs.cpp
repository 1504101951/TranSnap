#include "file_dialogs.h"

#include <shlobj.h>
#include <shobjidl.h>
#include <windows.h>
#include <wrl/client.h>

#include "text_encoding.h"


namespace file_dialogs {
namespace {

using Microsoft::WRL::ComPtr;

std::optional<std::filesystem::path> Show(IFileDialog* dialog, std::string& error) {
  HRESULT shown = dialog->Show(GetActiveWindow());
  if (shown == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return std::nullopt;
  }
  ComPtr<IShellItem> item;
  PWSTR path = nullptr;
  if (FAILED(shown) || FAILED(dialog->GetResult(&item)) ||
      FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    error = "无法打开文件对话框。";
    return std::nullopt;
  }
  std::filesystem::path result(path);
  CoTaskMemFree(path);
  return result;
}

}

std::vector<std::filesystem::path> ChooseDocument(std::string& error) {
  ComPtr<IFileOpenDialog> dialog;
  const COMDLG_FILTERSPEC filters[] = {
      {L"PDF 或多张图片", L"*.pdf;*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.heic;*.webp;*.tif;*.tiff;*.avif"}};
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog))) ||
      FAILED(dialog->SetOptions(FOS_ALLOWMULTISELECT | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST)) ||
      FAILED(dialog->SetFileTypes(1, filters))) {
    error = "无法打开文件对话框。";
    return {};
  }
  dialog->SetTitle(L"翻译文档");
  const auto shown = dialog->Show(GetActiveWindow());
  if (shown == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return {};
  ComPtr<IShellItemArray> selection;
  DWORD count = 0;
  if (FAILED(shown) || FAILED(dialog->GetResults(&selection)) || FAILED(selection->GetCount(&count))) {
    error = "无法读取选择的文件。";
    return {};
  }
  std::vector<std::filesystem::path> files;
  for (DWORD index = 0; index < count; ++index) {
    ComPtr<IShellItem> item;
    PWSTR path = nullptr;
    if (FAILED(selection->GetItemAt(index, &item)) ||
        FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
      error = "无法读取选择的文件路径。";
      return {};
    }
    files.emplace_back(path);
    CoTaskMemFree(path);
  }
  return files;
}

std::optional<std::filesystem::path> ChooseImage(std::string& error) {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog)))) {
    error = "无法打开文件对话框。";
    return std::nullopt;
  }
  const COMDLG_FILTERSPEC filters[] = {
      {L"图片", L"*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.heic;*.webp;*.tif;*.tiff;*.avif"},
      {L"全部文件", L"*.*"}};
  dialog->SetFileTypes(2, filters);
  return Show(dialog.Get(), error);
}

std::optional<std::filesystem::path> ChooseDirectory(std::string& error) {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog))) ||
      FAILED(dialog->SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST))) {
    error = "无法打开目录选择窗口。";
    return std::nullopt;
  }
  dialog->SetOkButtonLabel(L"使用此目录");
  return Show(dialog.Get(), error);
}

std::optional<std::filesystem::path> ChooseGlossaryFile(std::string& error) {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog)))) {
    error = "无法打开文件对话框。";
    return std::nullopt;
  }
  const COMDLG_FILTERSPEC filters[] = {{L"术语表 (CSV、JSON)", L"*.csv;*.json"}};
  dialog->SetFileTypes(1, filters);
  dialog->SetOkButtonLabel(L"导入术语");
  return Show(dialog.Get(), error);
}

std::optional<std::filesystem::path> ChooseApplication(std::string& error) {
  ComPtr<IFileOpenDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog)))) {
    error = "无法打开文件对话框。";
    return std::nullopt;
  }
  const COMDLG_FILTERSPEC filters[] = {{L"应用程序 (*.exe)", L"*.exe"}};
  dialog->SetFileTypes(1, filters);
  dialog->SetOkButtonLabel(L"排除此应用");
  ComPtr<IShellItem> folder;
  if (SUCCEEDED(SHGetKnownFolderItem(FOLDERID_ProgramFiles, KF_FLAG_DEFAULT, nullptr,
                                     IID_PPV_ARGS(&folder)))) {
    dialog->SetFolder(folder.Get());
  }
  return Show(dialog.Get(), error);
}

std::optional<std::filesystem::path> ChooseSaveLocation(
    const std::string& suggested_name,
    std::string& error) {
  ComPtr<IFileSaveDialog> dialog;
  if (FAILED(CoCreateInstance(CLSID_FileSaveDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog)))) {
    error = "无法打开文件对话框。";
    return std::nullopt;
  }
  std::wstring name = Utf16FromUtf8(suggested_name);
  const auto extension = std::filesystem::path(name).extension();
  COMDLG_FILTERSPEC filter{L"CSV", L"*.csv"};
  if (extension == L".json") filter = {L"JSON", L"*.json"};
  if (extension == L".md") filter = {L"Markdown", L"*.md"};
  if (extension == L".txt") filter = {L"纯文本", L"*.txt"};
  if (extension == L".pdf") filter = {L"PDF", L"*.pdf"};
  if (extension == L".m4a") filter = {L"M4A", L"*.m4a"};
  dialog->SetFileTypes(1, &filter);
  dialog->SetDefaultExtension(filter.pszSpec + 2);
  dialog->SetFileName(name.c_str());
  return Show(dialog.Get(), error);
}

}
