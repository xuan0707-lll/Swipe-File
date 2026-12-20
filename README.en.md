# Swipe File (灵感库)

[简体中文](README.md) · **English** · [Deutsch](README.de.md)

[**Download macOS (Apple Silicon) ZIP**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Mac-arm64-0.4.11.zip) · [**Download Windows x64 ZIP**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Windows-x64-0.4.11.zip) · [**Download Android APK**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Android-0.4.11.apk) · [**iPhone Setup**](#iphone-installation-and-usage)

Swipe File (灵感库) is a local-first, cross-platform video transcript extraction and writing library app for Douyin, Xiaohongshu, and Bilibili videos and image posts. After you copy a link and submit it to the queue, the desktop app extracts metadata and available captions first, falls back to local speech transcription when captions are unavailable, and runs local OCR on Xiaohongshu image posts in page order. Transcripts, summaries, outlines, and optional frame descriptions are saved as standard Markdown files on your devices with full-text search, inline editing, and encrypted LAN sync between desktop and phone.

[Transcript Extraction](#feature-1-automatic-transcript-extraction-and-ocr) · [Editing & Frame Analysis](#feature-2-local-editing-folders-and-frame-analysis) · [Desktop Setup](#desktop-installation-and-setup) · [Android Guide](#android-installation-and-usage) · [iPhone Guide](#iphone-installation-and-usage) · [Chrome Extension](#chrome-extension-and-batch-import) · [Storage](#local-storage-and-ai-tool-access) · [Feedback](#feedback-and-updates)

**v0.4.11** adds an in-app **Feedback** button under Settings → About → 用户反馈, along with fixes for Windows LAN adapter ranking, non-ASCII Windows username paths for local models, updater rollback when files are locked, and OCR title detection skipping `第 1 张`. Click the [v0.4.11 release page](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.11) for SHA-256 checksums.

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="900" alt="Swipe File three-pane desktop library window on macOS"></a>
</p>

## Feature 1: Automatic Transcript Extraction and OCR

Copy a share link from Douyin, Xiaohongshu, or Bilibili and submit it using a desktop global hotkey, mobile quick trigger, or manual paste. The desktop app extracts available subtitles first and runs a local speech model when none exist; image posts are processed sequentially with local OCR.

<p align="center">
  <a href="docs/images/mac-reading.png"><img src="docs/images/mac-reading.png" width="880" alt="Item detail view showing cover image, author, platform badge, source link, and transcript"></a>
</p>

Each item retains the cover, original title, author, source platform icon (placed before the author name), and a clickable source link. Summaries and structured outlines are generated below the transcript for fast review.

<p align="center">
  <a href="docs/images/mac-transcript.png"><img src="docs/images/mac-transcript.png" width="760" alt="Transcript text followed by generated summary and structured outline"></a>
</p>

When the computer is asleep, offline, or closed, mobile apps store pending links locally and sync them automatically once the computer returns on the same LAN.

## Feature 2: Local Editing, Folders, and Frame Analysis

Click any title, note, or transcript line to edit in place with automatic saving. Insert local images, search across your full library, copy clean body text without notes or summaries, and organize items with stars, multi-level folders, source filters, and a local trash bin. To analyze camera framing, text cards, or scene changes, move an item into the Frame Analysis folder (画面识别) or select it from the more-actions menu.

<p align="center">
  <a href="docs/images/mac-more.png"><img src="docs/images/mac-more.png" width="700" alt="More actions menu showing frame analysis and summary regeneration"></a>
</p>

## Desktop Installation and Setup

### macOS

Download `SwipeFile-Mac-arm64-0.4.11.zip` (Apple Silicon, macOS 13+), extract it, and move the app into Applications. Builds are ad-hoc signed without Apple notarization; allow launch under System Settings → Privacy & Security if prompted. Default clipboard capture hotkey: **Control + Option + V**.

<p align="center">
  <a href="docs/images/mac-settings.png"><img src="docs/images/mac-settings.png" width="740" alt="macOS general settings showing global hotkey configuration"></a>
</p>

### Windows

Download `SwipeFile-Windows-x64-0.4.11.zip` (Windows 10/11 x64) and extract the **entire archive** into a writable folder outside protected system directories. Keep all sibling files together and launch `inspiration_next.exe`. Default clipboard capture hotkey: **Ctrl + Alt + Space**. For LAN pairing, set your Wi-Fi profile to **Private network** and allow TCP port `19867` through Windows Firewall.

<p align="center">
  <a href="docs/images/windows-start.png"><img src="docs/images/windows-start.png" width="820" alt="Windows desktop initial guide screen"></a>
</p>

<p align="center">
  <a href="docs/images/windows-settings.png"><img src="docs/images/windows-settings.png" width="750" alt="Windows general settings showing Ctrl+Alt+Space hotkey and sound toggle"></a>
</p>

### Local Models and Device Pairing

Download speech transcription and analysis models on demand under Settings → Local Models (本地模型). To connect a phone, open Settings → Devices (设备连接) and click Generate Pairing Code (生成配对码).

<p align="center">
  <a href="docs/images/mac-models.png"><img src="docs/images/mac-models.png" width="800" alt="Local model installation panel"></a>
</p>

<p align="center">
  <a href="docs/images/mac-devices.png"><img src="docs/images/mac-devices.png" width="800" alt="Device connection panel separating pairing code and iPhone installer"></a>
</p>

<details>
<summary><strong>Guided Setup Prompt for Your AI Agent</strong></summary>

Paste this message into your AI Agent to be guided one step at a time through installation, pairing, and your first transcript test (instead of dumping terminal commands):

```text
Please read https://raw.githubusercontent.com/xuan0707-lll/inspiration-next/main/AGENT_SETUP.md first, then ask which desktop OS (Mac or Windows) and phone OS (Android or iPhone) I use. Guide me through installing Swipe File, LAN pairing, shortcut setup, and testing my first video transcript strictly one step at a time, waiting for my confirmation before continuing.
```

</details>

## Android Installation and Usage

Install the signed APK directly from the download link above. Open the app, follow the welcome onboarding to scan the pairing QR code on your computer, add the Swipe File quick settings tile, and optionally enable transcription progress notifications. Copy a share link in Douyin, Xiaohongshu, or Bilibili and tap the tile or use the system Share menu to queue it.

<p align="center">
  <a href="docs/images/mobile-connect.png"><img src="docs/images/mobile-connect.png" width="700" alt="Mobile pairing screen with QR scan and pairing code entry"></a>
</p>

<p align="center">
  <a href="docs/images/android-quick-add.png"><img src="docs/images/android-quick-add.png" width="300" alt="Android quick settings tile confirmation prompt"></a>
</p>

<p align="center">
  <a href="docs/images/android-setup.png"><img src="docs/images/android-setup.png" width="700" alt="Dragging the Swipe File tile into Android Quick Settings"></a>
</p>

<p align="center">
  <a href="docs/images/android-alerts.png"><img src="docs/images/android-alerts.png" width="300" alt="Android notification opt-in screen during onboarding"></a>
</p>

<p align="center">
  <a href="docs/images/android-capture.png"><img src="docs/images/android-capture.png" width="700" alt="Android share sheet and Quick Settings tile entries"></a>
</p>

<p align="center">
  <a href="docs/images/android-offline.png"><img src="docs/images/android-offline.png" width="700" alt="Android offline queue waiting for desktop sync"></a>
</p>

## iPhone Installation and Usage

iPhone builds are installed via personal signing (not distributed on the App Store) through your paired Mac or Windows computer under Settings → Devices → Install iPhone Beta (安装 iPhone 测试版). Free Apple personal signatures typically expire every 7 days and can be renewed through the computer without losing notes or pairing.

<p align="center">
  <a href="docs/images/mac-install.png"><img src="docs/images/mac-install.png" width="540" alt="iPhone personal signing confirmation dialog on desktop"></a>
</p>

<p align="center">
  <a href="docs/images/account.png"><img src="docs/images/account.png" width="700" alt="Apple account verification dialog for personal signing"></a>
</p>

When paired with a Mac, onboarding lets you import the background Shortcut in one tap and automatically advances once you return from Shortcuts. When paired with Windows, create a Shortcut named `存到灵感库` manually with "Get Clipboard" piped into the Swipe File action. Add the Shortcuts Control Center widget bound to `存到灵感库` to submit links without leaving the video app.

<p align="center">
  <a href="docs/images/iphone-verify.png"><img src="docs/images/iphone-verify.png" width="300" alt="iPhone onboarding step to add the background shortcut"></a>
</p>

<p align="center">
  <a href="docs/images/iphone-control.png"><img src="docs/images/iphone-control.png" width="300" alt="iPhone Control Center showing the background shortcut control"></a>
</p>

<p align="center">
  <a href="docs/images/mobile-reader.png"><img src="docs/images/mobile-reader.png" width="710" alt="Mobile transcript reader view on iPhone and Android"></a>
</p>

## Chrome Extension and Batch Import

Install and pair the Chrome extension from Settings → Browser Extension (浏览器扩展). While the desktop app is running, press **Control + Shift + Y** (macOS) or **Ctrl + Shift + Y** (Windows) on a supported video or post page to queue it directly, or on a favorites page to open the preview panel for keyword filtering and batch import without altering the platform account.

<p align="center">
  <a href="docs/images/mac-browser.png"><img src="docs/images/mac-browser.png" width="750" alt="macOS browser extension setup"></a>
</p>

<p align="center">
  <a href="docs/images/windows-browser.png"><img src="docs/images/windows-browser.png" width="750" alt="Windows browser extension setup"></a>
</p>

<p align="center">
  <a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="880" alt="Submitting the active browser page via extension hotkey"></a>
</p>

<p align="center">
  <a href="docs/images/extension-import.png"><img src="docs/images/extension-import.png" width="740" alt="Batch import preview panel in the Chrome extension"></a>
</p>

## Local Storage and AI Tool Access

Notes and image attachments are stored as plain Markdown files inside the local library folder (accessible from desktop Settings). No cloud account, Obsidian vault, or paid API is required. You can point any local-file-capable AI tool directly at your library folder.

## Feedback and Updates

Submit bugs, connection issues, or suggestions through **Settings → About → 用户反馈** in the app or via [GitHub Issues](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml). Never include passwords, pairing codes, or private notes. Full release history is in [CHANGELOG.md](CHANGELOG.md).

## Known Limitations

- macOS builds are not Apple-notarized, Windows builds are not Authenticode-signed, and iPhone relies on 7-day personal signing.
- Windows currently defaults to Chinese transcription without the macOS multilingual chunking strategy.
- The 365-day self-signed LAN certificate does not yet auto-rotate.
- Clean personal Windows PCs, Windows + physical iPhone USB signing, and a full 7-day wireless renewal cycle have not yet been verified on real hardware.

## License

Copyright © 2026 xuan0707-lll

Licensed under [GNU GPL v3.0](LICENSE) (`GPL-3.0-only`). Bundled third-party components retain their own licenses as documented in [THIRD_PARTY.md](THIRD_PARTY.md).
