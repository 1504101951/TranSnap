# .github/workflows目录索引

GitHub Actions 工作流。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [windows.yml](windows.yml)：在 windows-latest 上对 `main` 与 `claude/windows-**` 分支执行依赖安装、静态分析、Dart 测试、Windows Release 构建与原生 GoogleTest 单测，上传 Release 目录作为实测包，并运行启动冒烟脚本、上传截图。
