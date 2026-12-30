<p align="center"><img src="assets/app-icon.png" width="128" height="128" alt="TranSnap"></p>

# TranSnap

[中文](README.md) | [English](README.en.md)

**TranSnap** combines selection translation, annotated screenshots, recording, scrolling capture, live translation, and local MCP tools. Flutter and Dart provide the shared UI and rules. The native hosts use Swift on macOS and C++/WinRT on Windows.

> macOS requires an Apple silicon Mac running macOS 26 or later. Windows targets x64 systems running Windows 10 version 2004 (build 19041) or later and **awaits device testing**. The demos show macOS. See the [Windows guide](docs/windows.md) for build and test details.

![TranSnap Demo](docs/media/transnap-intro.gif)

## Contents

- [Getting Started](#getting-started)
  - [Install & Run](#install--run)
  - [In-App Updates](#in-app-updates)
  - [Default Shortcuts](#default-shortcuts)
- [See It in Action](#see-it-in-action)
- [Key Features](#key-features)
  - [Global Selection Translation & Writing Tools](#1-global-selection-translation--writing-tools)
  - [Screen Capture, Editing & Live Translation](#2-screen-capture-editing--live-translation)
  - [Local MCP Server](#3-local-mcp-server)
- [Development & Packaging](#development--packaging)
- [Documentation](#documentation)
- [License](#license)

---

## Getting Started

### Install & Run

#### Windows x64 (pending device testing)

1. Choose a version with `TranSnap-Setup.exe` on [GitHub Releases](https://github.com/1504101951/TranSnap/releases). Download the installer and `TranSnap-Setup.exe.sha256`. Run `Get-FileHash .\TranSnap-Setup.exe -Algorithm SHA256` in the download directory and compare the result with the checksum. Stop if the source or checksum does not match.
2. The installer has no Windows Authenticode signature. If SmartScreen appears, select **More info → Run anyway** only after checking the release source and hash and deciding you trust the release. Save any open capture results before upgrading. Setup installs for the current user and launches TranSnap.
3. Open Settings from the tray and record shortcuts. Uninstall keeps your data unless you select **同时删除我的设置与历史** (also remove my settings and history). MCP appears in Settings when TranSnap finds its helper in the same directory and opens its local named pipe.

Windows omits system translation, dictionary definitions, vocabulary, QR and barcode scanning, WebM export, the native macOS click effect, and the macOS permissions wizard. Windows OCR returns paragraphs and lists in Markdown and keeps table rows as plain text.

#### macOS

1. Run the following command in Terminal to install or update to the latest release (Apple silicon, macOS 26 or later). It verifies the download and its signature, closes any running TranSnap (save in-progress recordings or long screenshots first), installs to `/Applications/TranSnap.app`, and opens the app. Permissions you have granted stay in effect after updates.

```bash
curl -fsSL https://raw.githubusercontent.com/1504101951/TranSnap/main/scripts/install.sh | bash
```

2. Alternatively, download `TranSnap.zip` from GitHub Releases, unzip it, and move `TranSnap.app` to `/Applications/TranSnap.app`, or build and install it with `./scripts/package-and-install-macos.sh`. Grant **Accessibility** and **Screen Recording** permissions in **Settings → General → Permissions**.
3. Release builds downloaded in a browser are signed with a local certificate and are not notarized by Apple, so macOS blocks the first launch. Click **Done**, open **System Settings → Privacy & Security**, click **Open Anyway** next to TranSnap under **Security**, enter your login password, and click **Open Anyway** again. Alternatively, remove the download quarantine flag in Terminal and launch the app directly:

```bash
xattr -dr com.apple.quarantine /Applications/TranSnap.app
```

### In-App Updates

Open **Settings → General → About** to see the installed version or select **Check for Updates**. You can also check from the macOS menu bar or Windows tray. TranSnap also checks GitHub automatically at startup and every 24 hours.

Select Update to download, verify, install, and restart. Finish any capture and save or discard recordings and scrolling screenshots first. Windows blocks installation while a capture or result is pending. On macOS, handle pending work yourself before updating.

Each platform independently publishes its package and SHA-256 checksum to the versioned release. The fixed `appcast` release carries the Ed25519 signatures in the [macOS feed](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-macos.xml) and [Windows feed](https://github.com/1504101951/TranSnap/releases/download/appcast/appcast-windows.xml). The Mac app also uses the fixed `TranSnap Local Signing` certificate.

### Default Shortcuts

The defaults below apply to macOS. On Windows, set global shortcuts and toolbar modifiers yourself. Only the common group appears in the capture toolbar until you configure the others.

| Action | Shortcut |
| --- | --- |
| Translate selection | `⌃ + ⌥ + T` |
| Replace input / Translate selection | `⌃ + ⌥ + R` |
| Region capture & recording | `⌃ + ⌥ + S` |

Change every global shortcut in **Settings → General → Shortcuts** (设置 → 通用 → 快捷键).

---

## See It in Action

<table>
<tr>
<td width="50%" valign="top">

**Selection translation**

![Selection translation](docs/media/feature-selection-translation.gif)

Select text and press the global shortcut. The card appears next to the selection without taking focus. Click outside it or press `Esc` to close it. Once pinned, it closes only with `Esc` or the close button.

</td>
<td width="50%" valign="top">

**Input translation**

![Input translation](docs/media/feature-input-translation.gif)

Select text in an input and press the input shortcut. The translation replaces it in place, with no card.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Capture & annotate**

![Capture & annotate](docs/media/feature-screenshot-annotation.gif)

Select a region and press `2` for shapes, arrows, and numbered markers. When a modifier group has visible tools, press `Tab` once to switch toolbars. Click ✕ to cancel or ✓ to confirm.

</td>
<td width="50%" valign="top">

**Translate text in a capture**

![Translate text in a capture](docs/media/feature-text-translation.gif)

Translate Text overlays each paragraph. Hold Space to see the original image. Recognize Text opens the translation card with selectable Markdown.

</td>
</tr>
<tr>
<td width="50%" valign="top">

**Live region translation**

![Live region translation](docs/media/feature-live-translation.gif)

Keeps reading a screen region and refreshes the translation when its content scrolls or changes.

</td>
<td width="50%" valign="top">

**Record, trim & export**

![Record, trim & export](docs/media/feature-recording.gif)

Record a region with click effects, trim it in the result window, then save MP4 or export GIF or APNG. macOS also supports WebM.

</td>
</tr>
</table>


---

## Key Features

### 1. Global Selection Translation & Writing Tools
- **Zero-Focus Disruption**: Trigger translation from any app via mouse selection or global hotkeys—results appear in a non-activating floating card near your selection.
- **Four Processing Modes**: Switch seamlessly between **Translate**, **Polish**, **Correct**, and **Explain**, or retry with an alternate translation service per card. After Polish or Correct, choose **替换原文** (replace source) to write the result back to the input.
- **Clipboard Translation**: For text you cannot select, copy it and choose **翻译剪贴板文字** (translate clipboard text) from the menu bar or tray.
- **Adaptive Card Layouts**: Side-by-side comparison with paragraph alignment (`720×420`) for sentences and a dedicated dictionary view for single words, complete with offline TTS and **Vocabulary** bookmarking.
- **Inline Input Translation**: Trigger the shortcut in an editable field and the finished translation replaces the source in place; on failure the text stays unchanged and the reason appears near the selection.
- **Flexible Providers**: Works out of the box with on-device system translation and zero-config web translation, plus configurable OpenAI-compatible endpoints, cloud translation APIs, and custom glossaries.

### 2. Screen Capture, Editing & Live Translation
- **Region Capture & Annotation**: Interactive cropping, outlined or filled rectangles and circles, arrows, numbered markers, pens/highlighter/mosaic, rich text, color picker, ruler, custom stickers, and gradient beautification. Pin captures to your desktop or run local **Vision OCR** and barcode/QR decoding.
- **Favorites & Full Toolbar** Each capture opens with Favorites. Each group has 12 slots mapped to the physical number-row keys `1–9`, `0`, `-`, and `=`. The first 11 favorites run from Capture to Save, leaving `=` empty. Empty slots and hidden tools take up no space. Other tools keep their assigned keys. Drag tools and edit submenus and modifier groups in **Settings → Screenshot → Actions & Toolbar** (操作与工具栏). The default macOS groups (`⌘` and `⌥`) start empty. When a modifier group has visible tools, press `Tab` once or double-click the drag handle to expand or collapse the full toolbar.
- **Screen Recording & Export**: Record regions, windows, or entire apps with countdown timers, trim clips in a unified 52pt result window, and export to **MP4**, **GIF**, or **APNG**. **WebM** export is available on macOS only.
- **Scrolling Capture & Image Tools**: Stitch long pages manually or with accessibility auto-scrolling, and stitch, split, or pixel-diff images in **History → Screenshots** (历史记录 → 截图).
- **Live Region Translation**: Continuously OCR and render real-time translated overlays above an active region or window, skipping recognition while the picture stays the same.

Open **History** (历史记录) from the menu bar, the macOS app menu, or the Windows tray. Its sections are **Translation**, **Vocabulary**, **Screenshots**, and **Recordings**, depending on platform support. **Settings → Speech → Recording** shows the two most recent recordings. Select a recording to open its details or choose **View All** to view the full list.

On macOS, the first capture of system audio prompts for permission to record it. Allow it, or captions and recordings will have no system audio. Live captions show the previous sentence above the current one. A partial sentence is finalized after five seconds or when it exceeds one line. Windows on-device recognition displays complete phrases after a pause or at the five-second limit.

### 3. Local MCP Server

TranSnap ships an MCP server so that Claude Code, Claude Desktop, Codex, Grok, Pi Agent, DeepSeek Harness, and other clients can see the screen, read the UI, and act on it. Clients use a local stdio helper at `TranSnap.app/Contents/MacOS/transnap-mcp` on macOS or `transnap-mcp.exe` in the Windows installation directory.

<table>
<tr>
<td width="50%" valign="top">

**Act on UI elements**

![Act on UI elements](docs/media/feature-mcp-control.gif)

The model finds an element, then types and presses shortcuts. In Ask mode, you approve each app on first use within a session.

</td>
<td width="50%" valign="top">

**Act on pixel coordinates**

![Act on pixel coordinates](docs/media/feature-mcp-pixel.gif)

Where no UI elements are exposed, such as a canvas, the model clicks and drags by screenshot coordinates. The drawing board is a sample app made for this recording.

</td>
</tr>
</table>

| Tool | Usage |
| --- | --- |
| `app` | Use `list`, `windows`, or `displays` for discovery. Use `open` to launch or activate a regular app, optionally in the background. Use `quit` to request a graceful exit and wait up to five seconds. |
| `capture` | Capture a display, a window, or a native-resolution crop. Return an image, OCR text, or both. |
| `snapshot` | Read accessibility refs and bounds for an app, window, or subtree. Filter by role or text. |
| `act` | Use `click`, `type_text`, `press_key`, or `scroll` to interact with the UI. |
| `drag` | Drag between endpoints or draw curves and multiple strokes along an SVG path. |

**Settings → General → MCP → Allow computer control** has three modes.

- **Off (default)** allows discovery, capture, OCR, and accessibility queries. App launches, quits, and input actions are blocked.
- **Ask** prompts once per app per session before opening, quitting, or controlling it. The prompt expires after 30 seconds.
- **Full** requires confirmation in Settings and then skips per-app prompts. Switching to Ask or Off ends the current session.

Captures and queries filter excluded and sensitive apps. Core system apps are protected from quitting, and quit, log-out, and force-quit shortcuts are blocked. Choose **停止** in the preview or **停止操控** in the menu bar or system tray to stop. Sessions end after 30 minutes or five idle minutes.

Setup:

1. Choose the control mode in **Settings → General → MCP**. On macOS, capture, OCR, and UI inspection require Screen Recording or Accessibility permission.
2. Click **复制客户端配置** (copy client config), or click **安装** (install) for your client on the **接入平台** (platforms) card. Claude Code, Codex, and Grok register through their CLIs. Claude Desktop and Pi Agent use `mcpServers.transnap` in `claude_desktop_config.json` and `~/.pi/agent/mcp.json`, respectively. DeepSeek Harness uses `$DSH_HOME/cordis.patch.yml`, under `~/.dsh/` by default. File-based installs back up existing configs as `.bak`.
3. If the page shows **路径已变化** (path changed) after you move the app, click **重新安装** (reinstall) to refresh the config.
4. For clients that support Agent Skills, copy the repository’s `skills/transnap/` folder into the client’s skills directory. In Pi Agent, you can also run `pi --skill ./skills/transnap` from the repository root. With MCP connected, invoke the `transnap` skill and ask, for example, “Draw a circle on the current canvas and show me the result.” For coordinate mapping and multi-stroke examples, see the [TranSnap skill](skills/transnap/SKILL.md).

---

## Development & Packaging

See the [Windows guide](docs/windows.md) for x64 builds, testing, and Inno Setup packaging. The following steps cover macOS.

### Requirements
- macOS 26.0+ (SDK 26+) on an Apple silicon Mac
- Xcode 27+ & Command Line Tools
- Flutter SDK (macOS 3.50.3 / Windows 3.52.0-0.1.pre beta) (Dart `^3.14.3`)
- A `TranSnap Local Signing` certificate in your login keychain (see [macOS Guide](docs/macos.md))

```bash
flutter pub get
flutter analyze && flutter test
./scripts/package-and-install-macos.sh
```

---

## Documentation

- [macOS Signing & Keychain Guide (Chinese)](docs/macos.md)
- [Domain Glossary (Chinese)](docs/glossary.md)
- [Contributing](CONTRIBUTING.md)
- [Windows Build & Testing Guide (Chinese)](docs/windows.md)

---

## License

TranSnap is licensed under the [Apache License 2.0](LICENSE). Third-party attributions and licenses are listed in [NOTICE](NOTICE).
