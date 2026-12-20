# Swipe File

[简体中文](README.md) · **English** · [Deutsch](README.de.md)

[**Download macOS (Apple Silicon) ZIP**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.12/SwipeFile-Mac-arm64-0.4.12.zip) · [**Download Windows x64 ZIP**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.12/SwipeFile-Windows-x64-0.4.12.zip) · [**Download Android APK**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.12/SwipeFile-Android-0.4.12.apk) · [**iPhone Setup**](#iphone-installation-and-usage)

Swipe File automatically extracts video transcripts and image-post OCR text from Douyin, Xiaohongshu, and Bilibili and saves them as local Markdown notes. Copy a share link or use the browser hotkey to queue an item; the desktop app reads available subtitles first, transcribes speech locally when no subtitles exist, and runs sequential OCR on image posts. Transcripts, summaries, outlines, and optional frame notes live locally on your devices with full-text search, inline editing, and encrypted LAN sync.

> **Why local & open-source distribution**: Because Swipe File extracts and transcribes public posts from third-party platforms, full functionality cannot remain available through standard app store review channels. To let every creator use the complete tool without platform restrictions, Swipe File is open-source and runs locally with no cloud account or uploaded notes.

[Feature 1: Auto Transcript Extraction](#feature-1-automatic-transcript-extraction) · [Feature 2: Summary, Outline & Frame Analysis](#feature-2-summary-outline-and-frame-analysis) · [Feature 3: Chrome Extension](#feature-3-chrome-extension) · [Feature 4: Batch History Import](#feature-4-batch-history-import)

[Desktop Setup](#desktop-installation-and-setup) · [Android Guide](#android-installation-and-usage) · [iPhone Guide](#iphone-installation-and-usage) · [Local Storage & AI Access](#local-storage-and-ai-tool-access) · [Changelog](#changelog)

## Feature 1: Automatic Transcript Extraction

### 1. Copy a share link from Douyin, Xiaohongshu, or Bilibili

<p align="center"><a href="docs/images/step-phone-copy.png"><img src="docs/images/step-phone-copy.png" width="460" alt="Tap Share and Copy Link on the mobile video screen"></a></p>

### 2. Paste and submit on desktop

<p align="center"><a href="docs/images/mac-startpaste.png"><img src="docs/images/mac-startpaste.png" width="840" alt="Paste share link dialog on desktop"></a></p>

### 3. Monitor queue status

<p align="center"><a href="docs/images/mac-queue.png"><img src="docs/images/mac-queue.png" width="840" alt="Pending queue view showing link status"></a></p>

### 4. Review cover, platform badge, author, title, and source link

<p align="center"><a href="docs/images/step-result-annotated.png"><img src="docs/images/step-result-annotated.png" width="880" alt="Annotated full desktop view highlighting cover, author, title, source link, and copy body button"></a></p>

### 5. Read and edit the spoken transcript

<p align="center"><a href="docs/images/step-transcript-annotated.png"><img src="docs/images/step-transcript-annotated.png" width="860" alt="Full window highlighting spoken transcript text"></a></p>

### 6. Xiaohongshu OCR & Bilibili extraction

<p align="center"><a href="docs/images/mac-xhs.png"><img src="docs/images/mac-xhs.png" width="840" alt="Xiaohongshu OCR text extracted sequentially"></a></p>
<p align="center"><a href="docs/images/mac-bili.png"><img src="docs/images/mac-bili.png" width="840" alt="Bilibili video transcript and summary"></a></p>

## Feature 2: Summary, Outline, and Frame Analysis

### 1. View generated summary and outline

<p align="center"><a href="docs/images/step-outline-annotated.png"><img src="docs/images/step-outline-annotated.png" width="860" alt="Full window highlighting Summary and Outline"></a></p>

### 2. Regenerate summary & outline after editing

<p align="center"><a href="docs/images/mac-more.png"><img src="docs/images/mac-more.png" width="760" alt="More actions menu for regenerating summary/outline and adding frame analysis"></a></p>

### 3. Optional frame analysis

<p align="center"><a href="docs/images/mac-visual.png"><img src="docs/images/mac-visual.png" width="840" alt="Frame analysis section view"></a></p>

## Feature 3: Chrome Extension

### 1. Load and connect the bundled Chrome extension

<p align="center"><a href="docs/images/mac-chrome.png"><img src="docs/images/mac-chrome.png" width="780" alt="macOS Chrome extension connection panel"></a></p>
<p align="center"><a href="docs/images/win-chrome.png"><img src="docs/images/win-chrome.png" width="780" alt="Windows Chrome extension connection panel"></a></p>

### 2. Press Control+Shift+Y (macOS) or Ctrl+Shift+Y (Windows) on a video page

<p align="center"><a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="860" alt="Submitting the current video directly from Chrome"></a></p>

### 3. Open the completed transcript in your library

<p align="center"><a href="docs/images/mac-article.png"><img src="docs/images/mac-article.png" width="840" alt="Completed item opened in the desktop library"></a></p>

## Feature 4: Batch History Import

Open your favorites list in Chrome and trigger the extension or hotkey to open the preview panel. Load more items, filter by keyword, select specific entries, or queue the entire list with automatic deduplication.

<p align="center"><a href="docs/images/extension-import.png"><img src="docs/images/extension-import.png" width="780" alt="Batch import preview panel"></a></p>

## Desktop Installation and Setup

Install macOS (Apple Silicon, macOS 13+) or extract the entire Windows x64 zip into a writable folder and launch `inspiration_next.exe`. Download local models under Settings → Local Models, pair phones via Settings → Devices (Windows: set Wi-Fi to Private and allow TCP `19867`), and configure global clipboard hotkeys (**Control + Option + V** on macOS, **Ctrl + Alt + Space** on Windows).

<p align="center"><a href="docs/images/windows-start.png"><img src="docs/images/windows-start.png" width="840" alt="Windows desktop initial window"></a></p>
<p align="center"><a href="docs/images/mac-models.png"><img src="docs/images/mac-models.png" width="820" alt="Local model downloads"></a></p>
<p align="center"><a href="docs/images/mac-devices.png"><img src="docs/images/mac-devices.png" width="820" alt="Device pairing panel"></a></p>

<details>
<summary><strong>Guided Setup Prompt for Your AI Agent</strong></summary>

```text
Please read https://raw.githubusercontent.com/xuan0707-lll/Swipe-File/main/AGENT_SETUP.md first, then ask which desktop OS (Mac or Windows) and phone OS (Android or iPhone) I use. Guide me through installing Swipe File, LAN pairing, shortcut setup, and testing my first video transcript strictly one step at a time, waiting for my confirmation before continuing.
```

</details>

## Android Installation and Usage

Install the signed APK directly, complete onboarding pairing, add the Quick Settings tile, enable optional transcription progress notifications, and submit copied links from any app. Red dots stay visible on Settings, 软件更新, and 检查更新 until updated, and the app re-prompts on every open while outdated.

<p align="center">
  <a href="docs/images/android-zhwelcome.png"><img src="docs/images/android-zhwelcome.png" width="230" alt="Android welcome screen"></a>
  <a href="docs/images/android-zhpair.png"><img src="docs/images/android-zhpair.png" width="230" alt="Android pairing screen"></a>
  <a href="docs/images/android-zhconfirm.png"><img src="docs/images/android-zhconfirm.png" width="230" alt="Android Quick Settings tile confirmation"></a>
</p>
<p align="center"><a href="docs/images/android-capture.png"><img src="docs/images/android-capture.png" width="680" alt="Android share sheet and Quick Settings tile"></a></p>
<p align="center">
  <a href="docs/images/android-0410-offer.png"><img src="docs/images/android-0410-offer.png" width="240" alt="Android update prompt"></a>
  <a href="docs/images/android-0410-whats-new.png"><img src="docs/images/android-0410-whats-new.png" width="240" alt="Android What's New dialog"></a>
</p>

## iPhone Installation and Usage

To keep full background submission and LAN sync capabilities outside App Store restrictions, install the iPhone app via personal signing through your paired computer (Settings → Devices → Install iPhone Beta). Free Apple personal signatures last 7 days and renew through your computer without losing notes or pairing.

<p align="center"><a href="docs/images/mac-install.png"><img src="docs/images/mac-install.png" width="520" alt="iPhone installer confirmation on desktop"></a></p>
<p align="center">
  <a href="docs/images/ios-setup.png"><img src="docs/images/ios-setup.png" width="240" alt="iPhone Mac shortcut setup"></a>
  <a href="docs/images/ios-manual.png"><img src="docs/images/ios-manual.png" width="240" alt="iPhone Windows manual shortcut setup"></a>
</p>
<p align="center"><a href="docs/images/step-control-center.png"><img src="docs/images/step-control-center.png" width="520" alt="iPhone Control Center highlighting the background shortcut button"></a></p>

## Local Storage and AI Tool Access

Notes and attachments live as plain UTF-8 Markdown files locally. Open the library folder from desktop Settings, or copy the local-AI connection prompt under Settings → Connect My AI.

## Feedback & License

Submit bugs or suggestions via **Settings → About → 用户反馈** or [GitHub Issues](https://github.com/xuan0707-lll/Swipe-File/issues/new?template=feedback.yml). Licensed under [GNU GPL v3.0](LICENSE) (`GPL-3.0-only`); see [THIRD_PARTY.md](THIRD_PARTY.md) for bundled components.

## Changelog

Full chronological changelog (Beijing time): [CHANGELOG.md](CHANGELOG.md).

- **0.4.12 (build 21) · 2026-12-21**: Desktop auto-checks and prompts on launch/foreground (24h cache removed); persistent red dots on Settings, About, Software Update, and Check for Updates; clear two-step computer renewal guide on iPhone; retry download up to 3 times; repo renamed to `Swipe-File`; single-page annotated README with separated Feature 3 and Feature 4.
- **0.4.11 (build 20) · 2026-12-21 01:54**: In-app feedback button and Issue template, AI Agent guided setup, Windows NIC ranking / non-ASCII model paths / updater rollback, mobile discovery and retry fixes, OCR title fix skipping `第 1 张`.
- **0.4.10 (build 19) · 2026-12-20 18:33**: Preserved video titles when overlapping description, platform icons moved before author names, mobile auto-prompt, strikethrough version/size comparison, What's New dialog, iPhone shortcut return flow.
- **0.4.9 (build 18) · 2026-12-20 16:05**: Reordered mobile onboarding and added Android save/progress notifications.
- **0.4.8 (build 17) · 2026-12-20 15:13**: Switched update checks to direct `latest.json` manifest fetching.
- **0.4.7 (build 16) · 2026-12-20 13:36**: Added Android 13+ tile prompt and Mac-signed iPhone shortcut import.
- **0.4.6 (build 13) · 2026-12-20 01:11**: Renamed to Swipe File, added Chrome extension hotkeys, batch import, mobile multi-select, offline queue, and Windows runtime bundling.
