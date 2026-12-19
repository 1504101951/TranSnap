# 智能体工作规范

## 规格与 Issue 跟踪

GitHub Issues 是唯一规格源（[功能与交互 #1](https://github.com/1504101951/TranSnap/issues/1)、[视觉基础 #67](https://github.com/1504101951/TranSnap/issues/67)、[组件 #172](https://github.com/1504101951/TranSnap/issues/172)、[功能界面样式 #154](https://github.com/1504101951/TranSnap/issues/154)、[架构约束 #68](https://github.com/1504101951/TranSnap/issues/68)、[性能与资源 #173](https://github.com/1504101951/TranSnap/issues/173)），操作与本地副本处置见 [Issue 跟踪规则](docs/agents/issue-tracker.md)。

- 实施已批准需求前先按 [Issue 跟踪规则](docs/agents/issue-tracker.md)「规格正文」改写受影响的规格条目；设计、实现、重构或审查界面前读取对应规格与当前功能 Issue。
- 界面尺寸、圆角、配色、命中区、调色盘、线宽与图形模式必须明确并以 Issue 为准，不得擅自偏离或将待确认参数视为已批准值。
- 液态玻璃设计规则的来源见 `#67`「来源与改编说明」，许可证原文见 [liquid-glass-source-license.txt](docs/agents/liquid-glass-source-license.txt)。
- 智能体不得关闭 Issue，仅通过评论与中文标签记录进度与验收结果；用户指出未完成时标待实现或待验收并记录未完成项，不将已关闭状态视为验收通过。

## 领域术语

本仓库采用单一领域上下文，术语以 [领域术语表](docs/glossary.md) 为准，代码与文档保持一致；定义冲突时先向用户确认。

## 代码约定

通道名、方法名、UserDefaults 键与共享枚举只在 `common/constants` 定义，共享工具放 `common/utils`；细则见 [代码约定](docs/agents/coding-conventions.md)。

`tool/demo/` 是 README 功能动图（`docs/media/feature-*.gif`）的录制工具，应用代码不引用它，但它需要长期保留：不得当作未使用代码删除或精简掉其中的脚本、场景与示例文档；修改它依赖的界面文案、快捷键、窗口标题或 MCP 工具时同步更新，用法见 [录制工具说明](tool/demo/README.md)。

## 注释

不写、不维护任何代码注释（含 `///`、行内与块注释、测试与脚本说明），意图由命名、测试名称和规格 Issue 表达；新增或修改代码遇到残留注释直接删除。仅保留脚本首行 shebang 与 PowerShell `#Requires`；第三方或工具生成文件（如 `macos/Flutter/GeneratedPluginRegistrant.swift`、`macos/Runner/Configs/*.xcconfig`、`windows/runner/resource.h`）不在此列。

## 并行会话

使用智能体框架完整会话 ID 隔离临时产物，并以 `<框架名>-Thread` 标记 Issue 输出，规则见 [会话隔离规范](docs/agents/session.md)。

## 约定检查

`dart run scripts/check_conventions.dart` 检查注释、警告压制、三端协议常量、颜色字面量与模块依赖方向，两条流水线都会运行；规则与检查范围见 [代码约定](docs/agents/coding-conventions.md)「约定检查」。

## 零警告

交付前不得留下警告：约定检查无输出；`flutter analyze` 无 issue；`xcodebuild build-for-testing` 输出无 `warning:`（含 Swift 并发警告）；`./scripts/package-and-install-macos.sh` 标准错误只允许出现 [macOS 构建说明](docs/macos.md)「允许保留的工具提示」中登记的条目。发现警告须从源头修改代码或配置，禁止用 `// ignore`、`@preconcurrency`、`nonisolated(unsafe)`、`#pragma warning` 压制或整段重定向丢弃输出；确实无法消除的工具提示登记到该表并写明来源与保留原因。

## 验收方式

禁止使用 computer-use。界面视觉验收由用户完成；智能体负责代码检查、自动化测试、构建与签名核验，不把自动化通过等同于用户验收。
