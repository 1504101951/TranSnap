<p align="center"><img src="docs/media/app-icon.png" width="128" height="128" alt="TranSnap"></p>

# TranSnap

[中文](README.md) | [English](README.en.md)

**TranSnap** is a macOS 26+ desktop productivity suite combining instant global text translation with screen capture, annotation, recording, scrolling screenshots, live on-screen translation, and local MCP integration. Built with Flutter/Dart for UI and orchestration alongside a native Swift layer for non-activating panels, macOS Liquid Glass surfaces, and system capture frameworks.

> Currently targets **macOS 26+ (Darwin 25+)** on Apple silicon (arm64) Macs only.

![TranSnap Demo](docs/media/transnap-intro.gif)

## Contents

- [Getting Started](#getting-started)
  - [Install & Run](#install--run)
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
1. Run the following command in Terminal to install or update to the latest release (Apple silicon, macOS 26 or later). It verifies the download and its signature, closes any running TranSnap (save in-progress recordings or long screenshots first), installs to `/Applications/TranSnap.app`, and opens the app. Permissions you have granted stay in effect after updates.

```bash
curl -fsSL https://raw.githubusercontent.com/1504101951/TranSnap/main/scripts/install.sh | bash
```

2. Alternatively, download `TranSnap.zip` from GitHub Releases, unzip it, and move `TranSnap.app` to `/Applications/TranSnap.app`, or build and install it with `./scripts/package-and-install-macos.sh`. Grant **Accessibility** and **Screen Recording** permissions in **Settings → General → Permissions & Startup**.
3. Release builds downloaded in a browser are signed with a local certificate and are not notarized by Apple, so macOS blocks the first launch. Click **Done**, open **System Settings → Privacy & Security**, click **Open Anyway** next to TranSnap under **Security**, enter your login password, and click **Open Anyway** again. Alternatively, remove the download quarantine flag in Terminal and launch the app directly:

```bash
xattr -dr com.apple.quarantine /Applications/TranSnap.app
```

### Default Shortcuts
| Action | Shortcut |
| --- | --- |
| Translate selection | `⌃ + ⌥ + T` |
| Replace input / Translate selection | `⌃ + ⌥ + R` |
| Region capture & recording | `⌃ + ⌥ + S` |

---

## See It in Action

<table>
<tr>
<td width="50%" valign="top">

**Selection translation**

![Selection translation](docs/media/feature-selection-translation.gif)

Select text and press the global shortcut. The card appears next to the selection without taking focus; `Esc` closes it.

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

Drag a region, pick tools with number keys, and press `Tab` twice for the full toolbar: boxes, arrows, and step badges.

</td>
<td width="50%" valign="top">

**Translate text in a capture**

![Translate text in a capture](docs/media/feature-text-translation.gif)

On-device OCR reads the region and covers each paragraph with its translation.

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

Record a region with click effects, trim it in the result window, then save MP4 or export GIF, APNG, or WebM.

</td>
</tr>
</table>


---

## Key Features

### 1. Global Selection Translation & Writing Tools
- **Zero-Focus Disruption**: Trigger translation from any app via mouse selection or global hotkeys—results appear in a non-activating floating card near your selection.
- **Four Processing Modes**: Switch seamlessly between **Translate**, **Polish**, **Correct**, and **Explain**, or retry with an alternate translation service per card.
- **Adaptive Card Layouts**: Side-by-side comparison with paragraph alignment (`720×420`) for sentences and a dedicated dictionary view for single words, complete with offline TTS and **Vocabulary** bookmarking.
- **Inline Input Translation**: Trigger the shortcut in an editable field and the finished translation replaces the source in place; on failure the text stays unchanged and the reason appears near the selection.
- **Flexible Providers**: Works out of the box with Apple on-device system translation and zero-config web translation, plus configurable OpenAI-compatible endpoints, cloud translation APIs, and custom glossaries.

### 2. Screen Capture, Editing & Live Translation
- **Region Capture & Annotation**: Interactive cropping, shapes (rect, oval, arrow, line), pens/highlighter/mosaic, step badges, rich text, color picker, ruler, custom stickers, and gradient beautification. Pin captures to your desktop or run local **Vision OCR** and barcode/QR decoding.
- **Favorites & Full Toolbar**: Every capture opens a favorites toolbar of up to 6 tools on plain keys `1–6`. Double-click the drag handle or press `Tab` twice to show the full toolbar, where the remaining tools sit in modifier-key groups (`⌘` and `⌥` by default); each tool has exactly one shortcut. Arrange tools, nested trays, and modifier groups in **Settings**.
- **Screen Recording & Export**: Record regions, windows, or entire apps with countdown timers, trim clips in a unified 52pt result window, and export to **MP4**, **GIF**, **APNG**, or **WebM**.
- **Scrolling Capture & Image Tools**: Stitch long pages manually or with accessibility auto-scrolling, and stitch, split, or pixel-diff images in Screenshot History.
- **Live Region Translation**: Continuously OCR and render real-time translated overlays above an active region or window, skipping recognition while the picture stays the same.

### 3. Local MCP Server

TranSnap ships an MCP server so that Claude Code, Claude Desktop, Codex, Grok, and other clients can see the screen, read the UI, and act on it. It runs as a local stdio helper (`TranSnap.app/Contents/MacOS/transnap-mcp`), and only helpers signed with the app's identity can connect.

<table>
<tr>
<td width="50%" valign="top">

**Act on UI elements**

![Act on UI elements](docs/media/feature-mcp-control.gif)

The model finds an element, then types and presses shortcuts. You approve each app the first time it is controlled in a session.

</td>
<td width="50%" valign="top">

**Act on pixel coordinates**

![Act on pixel coordinates](docs/media/feature-mcp-pixel.gif)

Where no UI elements are exposed, such as a canvas, the model clicks and drags by screenshot coordinates. The drawing board is a sample app made for this recording.

</td>
</tr>
</table>

| Category | Tool | Purpose |
| --- | --- | --- |
| See | `list_displays` | List displays and capture sizes |
| See | `list_windows` | List visible app windows |
| See | `capture_screen` | Capture a display as an image or as OCR text with positions |
| See | `capture_rect` | Capture part of a display at native resolution |
| See | `capture_window` | Capture one window, even when covered |
| Read | `snapshot` | List an app's UI elements with refs and positions |
| Read | `find` | Find UI elements by role or text |
| Act | `click` | Click an element or point, including right and double clicks |
| Act | `type_text` | Type into an element, a point, or the current focus |
| Act | `press_key` | Send a key or key combination |
| Act | `scroll` | Scroll at an element or point |
| Act | `drag` | Drag between two points |

Safety:
- **允许操控电脑** (allow computer control) is off by default; while off, every tool returns an error.
- The first time an app is controlled in a session, an approval panel appears; no answer within 30 seconds counts as a refusal.
- Captures, window lists, and UI queries filter excluded apps and sensitive system apps; TranSnap's own windows cannot be controlled.
- Password fields are never typed into; quit, log-out, and force-quit shortcuts are refused.
- Actions run in the background when possible and wait while you are using the computer. `Esc` or **停止操控** (stop control) in the menu bar ends control at once.
- A session lasts at most 30 minutes and ends after 5 idle minutes.

Setup:
1. In **Settings → MCP**, turn on **允许操控电脑** (allow computer control) to enable controlled screen capture, UI inspection, and UI automation (excluded and sensitive apps are filtered automatically).
2. Click **复制客户端配置** (copy client config), or click **安装** (install) for your client on the **接入平台** (platforms) card. CLI clients register the `transnap` server through their official CLI; Claude Desktop backs up and updates `mcpServers.transnap` in `claude_desktop_config.json`.
3. If the page shows **路径已变化** (path changed) after you move the app, click **重新安装** (reinstall) to refresh the config.

---

## Development & Packaging

### Requirements
- macOS 26.0+ (SDK 26+) on an Apple silicon Mac
- Xcode 27+ & Command Line Tools
- Flutter SDK (Dart `^3.13.2`)
- A `TranSnap Local Signing` certificate in your login keychain (see [macOS Guide](docs/macos.md))

```bash
flutter pub get
flutter analyze && flutter test
./scripts/package-and-install-macos.sh
```

---

## Documentation

- [Architecture Overview (Chinese)](docs/architecture.md)
- [macOS Signing & Keychain Guide (Chinese)](docs/macos.md)
- [Domain Glossary (Chinese)](docs/glossary.md)
- [Contributing](CONTRIBUTING.md)
- [Windows Build & Testing Guide (Chinese)](docs/windows.md)

---

## License

TranSnap is licensed under the [Apache License 2.0](LICENSE). Third-party attributions and licenses are listed in [NOTICE](NOTICE).
