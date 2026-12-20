# Swipe File · 灵感库

[简体中文](README.md)　·　English　·　[Deutsch](README.de.md)

Swipe File is a local-first, cross-platform library for collecting, transcribing, organizing, and searching short-form videos and image posts from Douyin, Xiaohongshu, and Bilibili as editable Markdown files. Links captured from mobile devices, desktop hotkeys, or the Chrome extension are processed on your computer using subtitles when available, local speech recognition when needed, and optional on-device summarization, outlining, and visual frame analysis. All notes, attachments, and pending tasks remain on your own devices and sync over an encrypted local network connection.

Supports **macOS (Apple Silicon)**, **Windows (x64)**, **iOS**, and **Android**.

Created by [我萱布](https://github.com/xuan0707-lll)　·　[All repositories](https://github.com/xuan0707-lll?tab=repositories)　·　[Feedback](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml)　·　[GPL-3.0](LICENSE)

## Downloads & Guides

**[Releases (macOS / Windows / Android)](https://github.com/xuan0707-lll/inspiration-next/releases/latest)**　·　[iPhone Installation Guide](INSTALL.md#首次安装)　·　[User Manual (Chinese)](docs/使用说明.md)　·　[AI Agent Setup Guide](AGENT_SETUP.md)　·　[Changelog](CHANGELOG.md)

> **Guided setup with your AI Agent**: Paste the prompt below into your AI Agent to walk through installation, firewall checks, pairing, and quick capture one step at a time:
>
> ```text
> Please read https://raw.githubusercontent.com/xuan0707-lll/inspiration-next/main/AGENT_SETUP.md, ask which computer and phone OS I use first, and guide me step by step through installing Swipe File, pairing over local Wi-Fi, setting up quick capture, and testing my first video link. Wait for my confirmation after each step.
> ```

## Key Features

- **Quick Capture**: Submit links via global desktop hotkeys, the Android Quick Settings tile, the iPhone Control Center shortcut, or the system share sheet.
- **Browser Extension**: Press **Control + Shift + Y** (macOS) or **Ctrl + Shift + Y** (Windows) on supported post pages in Chrome without copying URLs, or batch-import items from your favorites collections.
- **Local Transcription & OCR**: Prefers platform subtitles, falls back to local Whisper speech transcription, and runs on-device OCR for Xiaohongshu image posts in page order.
- **Summaries, Outlines & Visual Analysis**: Generates structured summaries and outlines from text, with optional frame-level visual descriptions.
- **Markdown Organization & Search**: Full-text search, editing, inline images, notes, stars, nested folders, and a local recycle bin.
- **Encrypted LAN Sync & Offline Queue**: Pairs via QR code with TLS certificate pinning. Mobile captures queue locally whenever your computer is asleep or offline.
- **AI Tool Ready**: Plain Markdown files on disk can be read directly by any local AI tool.

## Feedback

Report bugs, pairing issues, or feature requests directly from **Settings → About → 用户反馈** inside the app, or open an issue via the [feedback form](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml). Never include passwords, pairing codes, or private notes.

## License

Swipe File is licensed under [GPL-3.0-only](LICENSE). Bundled third-party components remain under their respective licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
