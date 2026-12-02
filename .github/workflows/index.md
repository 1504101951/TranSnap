# .github/workflows目录索引

GitHub Actions 工作流。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [macos.yml](macos.yml)：在 GitHub 的 xcode-27 运行器上对 `main` 分支执行依赖安装、静态分析、Dart 测试、原生测试编译（输出含 `warning:` 即失败）与原生单测（跳过虚拟机上无法完成文字识别的三个用例），失败时打印失败摘要。
3. [windows.yml](windows.yml)：在 windows-latest 上对 `main` 分支执行依赖安装、静态分析、Dart 测试、Windows Release 构建与原生 GoogleTest 单测，上传 Release 目录作为实测包，并运行启动冒烟脚本、上传截图。
