# 参与贡献

[English](#contributing-in-english)

感谢你愿意改进 TranSnap。

## 反馈问题与建议

- **缺陷**：在 [Issues](https://github.com/1504101951/TranSnap/issues) 新建，写明 macOS 版本、TranSnap 版本、复现步骤、期望结果与实际结果；界面问题附截图或录屏。
- **功能建议与使用问题**：先在 [Discussions](https://github.com/1504101951/TranSnap/discussions) 讨论，方向明确后再转为 Issue。

## 规格

产品行为以 GitHub Issues 中的六份规格为准，清单见 [AGENTS.md「规格」](AGENTS.md#规格)。

改变行为或界面的 Pull Request 需要对应的规格条目；规格未覆盖的改动，先开 Issue 确认。

## 开发环境

环境要求与常用命令见 [README「从源码构建与打包」](README.md#从源码构建与打包)，签名与权限见 [macOS 构建说明](docs/macos.md)，Windows 构建见 [Windows 构建说明](docs/windows.md)。

## 提交前检查

```bash
dart run scripts/check_conventions.dart
```

```bash
flutter analyze
```

```bash
flutter test
```

```bash
xcodebuild build-for-testing -workspace macos/Runner.xcworkspace -scheme Runner -destination 'platform=macOS,arch=arm64'
```

- 约定检查没有输出，`flutter analyze` 无 issue，`flutter test` 全部通过。
- `xcodebuild build-for-testing` 输出中没有 `warning:`。警告从源头修改，不用 `// ignore`、`@preconcurrency` 等方式压制。
- 推送到 `main` 后，GitHub Actions 在 Ubuntu 上运行约定检查、静态分析与 Dart 测试，在 macOS 与 Windows 上构建并运行原生测试和各自平台的 Dart 测试。

## 代码约定

见 [AGENTS.md「代码」](AGENTS.md#代码)与[「测试」](AGENTS.md#测试)。

## Pull Request

- 基于 `main`，一个 Pull Request 只做一件事。
- 描述改了什么、关联哪条规格或 Issue、如何验证；界面改动附截图或录屏。
- 提交的代码按 [Apache License 2.0](LICENSE) 授权。

---

## Contributing in English

Thanks for helping improve TranSnap.

- **Bugs**: open an [Issue](https://github.com/1504101951/TranSnap/issues) with your macOS version, TranSnap version, steps to reproduce, and expected versus actual behavior. Attach a screenshot or recording for UI problems.
- **Ideas and questions**: start in [Discussions](https://github.com/1504101951/TranSnap/discussions).
- **Specs**: product behavior is defined in Issues [#1](https://github.com/1504101951/TranSnap/issues/1) (features), [#67](https://github.com/1504101951/TranSnap/issues/67), [#172](https://github.com/1504101951/TranSnap/issues/172) and [#154](https://github.com/1504101951/TranSnap/issues/154) (style), [#68](https://github.com/1504101951/TranSnap/issues/68) (architecture), and [#173](https://github.com/1504101951/TranSnap/issues/173) (performance). Pull requests that change behavior or UI need a matching spec entry.
- **Before you push**: `dart run scripts/check_conventions.dart` prints nothing, `flutter analyze` reports no issues, `flutter test` passes, and `xcodebuild build-for-testing` prints no `warning:`. See the Chinese section above for the exact commands.
- **Pull requests**: branch from `main`, keep one change per pull request, and describe what changed and how you verified it. Contributions are licensed under [Apache License 2.0](LICENSE).
