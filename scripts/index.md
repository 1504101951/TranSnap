# scripts目录索引

macOS固定签名打包与安装脚本，界面图标字重表与字体名称子集的生成脚本，以及 Windows 启动冒烟脚本。

1. [index.md](index.md)：索引本目录直接子文件和子目录的用途。
2. [package-and-install-macos.sh](package-and-install-macos.sh)：先强制退出正在运行的 TranSnap，清除构建目录中的旧副本后开始 Release 构建，同时清除本机其余旧副本，再完成固定签名、验签、ZIP，并安装到访达「应用程序」。
3. [generate-line-icon-weights.py](generate-line-icon-weights.py)：扫描用到的 Lucide 图标，生成供 LineIcon 按尺寸选字重的常量表；新增或改用图标后运行。
4. [generate_font_subsets.dart](generate_font_subsets.dart)：按字体组合常量把每套字体裁剪为只含菜单项文字的名称子集字体，去掉字体名，并复制内置字体到资源目录；更改组合名称或组成后运行。
5. [windows-smoke.ps1](windows-smoke.ps1)：在 Windows 桌面会话中启动程序，检查偏好写入、手动启动打开设置窗口、登录启动不打开窗口、单实例、托盘菜单打开设置与翻译历史窗口、登录时启动、深色外观、录制与清除快捷键、关闭后留在托盘、记事本全选出现触发按钮、展开、按钮悬停提示与 Esc 关闭翻译卡片、快捷键打开翻译卡片、输入翻译替换与剪贴板还原、清除后组合键失效、Edge 中拖选与文本框输入翻译、密码框不翻译、翻译历史记录、偏好文件只读时的提示窗，并保存每步截图；由 CI 运行。
