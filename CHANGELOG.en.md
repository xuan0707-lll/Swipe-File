# Swipe File changelog

[Back to the English README](README.en.md) · [Releases and downloads](https://github.com/xuan0707-lll/Swipe-File/releases)

Versions appear in reverse chronological order. Each entry combines all changes for one version and lists its final build number and date. Dates and times follow Beijing time (UTC+8) and come from GitHub Releases for public builds and development records for test builds.

## 0.4.17 (build 27) · 2027-01-01

- Fixed a Windows issue where Feedback could open Documents. If the browser does not open, you can now copy the feedback link on any platform.
- Windows retries interrupted speech component downloads and resumes them when the server supports it. Errors identify the affected component. Phones show where to install missing Windows speech tools.
- Checking local models again keeps the Resume and Retry actions available for unfinished downloads. Improved Chinese punctuation and handling of garbled characters in macOS transcripts.

## 0.4.16 (build 26) · 2026-12-23

- Added WeChat Official Account (`mp.weixin.qq.com`) article import: reads the title, author, cover, bold text, and body directly from the public article page, downloads up to 40 inline images resized to 1240 px in their original positions, and skips audio download and Whisper transcription. Verification walls and deleted posts display a clear notice instead of failing silently.
- Xiaohongshu galleries and Douyin `/note/` image posts now save and embed each image in order inside the note alongside its OCR text. Plain-text copy continues to exclude image links.
- Fixed a macOS LAN binding bug where waking from sleep or running Parallels, VMware, or Docker could pin the receiver permanently to a virtual bridge adapter. Desktop apps now prefer physical Wi-Fi/Ethernet adapters and automatically rebind whenever a better physical interface becomes available.

## 0.4.15 (build 24) · 2026-12-22

- Fixed Bilibili audio extraction failing with “平台没有返回可读的音轨或视频流” when streams were served over port `8082` or `edge.mountaintoys.cn`. Official CDN mirrors are still preferred whenever available.
- Increased the iPhone signing verification service probe timeout from 4 seconds to 12 seconds and separated “verification service unavailable” from “connect iPhone to renew” notices to reduce false disconnects on slower links.
- Updated the README Agent directive and `AGENT_SETUP.md` so AI Agents proactively inspect the environment, download, verify SHA-256, install, check LAN/firewall settings, and clearly explain local open-source security prompts.

## 0.4.14 (build 23) · 2026-12-21

- Fixed a pre-install version check that blocked cross-version wireless iPhone upgrades and paused automatic renewal. Post-install verification still strictly checks the new app version and install path.
- Widened both desktop column resize handles from 7px to 14px with visible hairlines, hover highlights, and smooth reopening without blind dead zones. The collapsed icon rail now includes an Expand Sidebar button and retains the iPhone renewal warning icon when attention is needed.
- Added direct README links to full Chinese, English, and German changelogs covering all 18 previous versions.

## 0.4.13 (build 22) · 2026-12-21 11:26

- If you enable automatic signature renewal, your paired iPhone receives updates over Wi-Fi or USB when you update the desktop app, even if the current signature is still valid. Fixed two issues that could pause automatic renewal after a desktop update or block an early upgrade through “Renew manually.”
- Android now uses the system Download Manager. Updates keep downloading while the screen is locked or the app is in the background. You can track progress in the notification panel or reopen the app to check it. Swipe File verifies the package when the download finishes.

## 0.4.12 (build 21) · 2026-12-21 02:43

- The Mac and Windows apps check for updates at launch and whenever they return to the foreground. The app prompts you as soon as it finds a new version. The 24-hour waiting period has been removed.
- Choosing “Remind me later” leaves a red dot on Settings and About on desktop, Settings and Software Update on mobile, and the Check for Updates button until the update is installed.
- On iPhone, “Update on your computer (view steps)” under Software Update shows how to renew the signature and install the update in two steps.
- Android retries an interrupted or timed-out download up to three times. If those attempts fail, you can download the package in a browser.
- The GitHub repository moved to `Swipe-File`. The old URL redirects automatically. The README in each of the three languages now covers the Chrome extension and bulk import of past favorites in separate sections, with full-screen screenshots and red circles highlighting the controls.

## 0.4.11 (build 20) · 2026-12-21 01:54

- On mobile and desktop, Settings → About → Feedback opens a GitHub form. Only the app version and operating system are filled in automatically. The form does not attach your notes.
- Added a [setup guide for AI agents](AGENT_SETUP.md). Together with the one-page guides in Chinese, English and German, it lets your own AI assistant walk you through installation, pairing and extracting your first transcript.
- Windows prioritizes physical network adapters to reduce interference from virtual adapters used by WSL2, Hyper-V, Docker and VPNs. Phones and computers prefer `192.168.x.x` addresses. Settings now explains how to use a private network and allow TCP port 19867 through the firewall.
- Improved the instructions for reconnecting a phone and computer. If shortcut setup times out, the iPhone searches for the computer again and allows more time for it to wake up. The Control Center guide now covers manual setup with Windows and corrects instructions for assigning shortcut inputs and an error message that always referred to a Mac.
- Android 14 and later now release `ServiceInfoCallback` promptly and stop searching for devices on exit. Sync distinguishes certificate errors from temporary disconnections and stops retrying permanent failures. Transcription notifications check progress only on unmetered networks and follow a consistent expiration policy. The Quick Settings tile request now times out after 30 seconds.
- Fixed a bug that gave some untitled image posts the title “Image 1.” Windows can load models from paths containing Chinese or other non-ASCII characters. Opening a link no longer reports an error when `explorer.exe` returns its normal exit code of `1`. Improved error handling for interrupted model downloads.
- Before replacing the app or rolling back an update, the Windows updater stops the relevant `python.exe` and `SwipeFileSigner.exe` processes. It ignores `desktop.ini` and `Thumbs.db` and handles paths ending in a backslash and an empty `LOCALAPPDATA` variable.

## 0.4.10 (build 19) · 2026-12-20 18:33

- Fixed a bug that replaced some titles with “Untitled” after transcription. Swipe File keeps the original title even when it matches the start of the post description. The platform icon moved next to the author’s name to leave more room for the title.
- The mobile app checks for updates when you open the library or return from the background. It waits until the home screen is idle before showing the prompt. The dialog strikes through the old version number and shows the installed sizes of both versions separately from the download size. “What’s New” appears the first time you return home after an upgrade.
- If a network error interrupts an Android download, you can get the same official package through your browser. On iPhone, returning from the Shortcuts import screen advances setup without a separate verification step or changes to the clipboard. “All repositories” on mobile opens the developer’s public repositories.

## 0.4.9 (build 18) · 2026-12-20 16:05

- Mobile setup starts with the welcome screen, then guides you through pairing a computer and setting up quick capture. If your phone is already paired, you can skip the QR code scan. Android confirms when a link is saved and can show transcription progress in the notification panel. The Mac app explains how to restore missing speech components and retries transcription when it detects long repeated passages.

## 0.4.8 (build 17) · 2026-12-20 15:13

- Android, Mac and Windows check for updates after the home screen loads. They read `latest.json` directly from GitHub Releases to reduce failures caused by API rate limits. If you are editing a note or pairing a device, the prompt waits until you finish and return to the home screen.

## 0.4.7 (build 16) · 2026-12-20 13:36

- You can set up quick capture as soon as you pair your phone. On Android 13 or later, one tap requests a Quick Settings tile. On iPhone, you can add the “Save to Swipe File” background shortcut through a paired Mac.
- The iPhone Control Center action is now called “Save to Swipe File” and keeps the system wand icon. If saving fails, the shortcut reports the cause instead of showing only “Operation canceled.”
- Fixed a browser issue that left the previous post’s confirmation visible after switching posts. The pending items icon now stays aligned when the desktop sidebar is collapsed.

## 0.4.6 (build 14) · 2026-12-20 11:11 · Test build

- The [first public release under the name Swipe File](https://github.com/xuan0707-lll/Swipe-File/releases/tag/v0.4.6) covered macOS, Windows, iOS and Android. Existing libraries stayed in their original locations.
- A browser shortcut saves the current post, and bulk import brings in past favorites. If the computer is offline, the phone stores links locally and sends them once the connection returns.
- On the mobile home screen, swipe right from the left edge to open the folder sidebar. The same gesture goes back one level in a note or in Settings. You can organize multiple notes at once. Select All applies only to the current list or search results. Confirming deletion moves the selected notes to the local trash.
- On iPhone, you can add a background shortcut in the app and save a copied link without leaving the post. When installing the iPhone app from a Mac, you can verify your account in the installation window. The computer encrypts and stores the credentials used for personal signing locally. Wireless renewal now handles dropped connections more reliably, and you can verify the same account again if the session expires.
- Speech, text and vision models on Mac now share a runtime. Tests with the same models showed a disk space saving of about 974 MB. The portable Windows package includes the required runtime libraries and fixes update failures caused by certain paths and leftover backups.
- In the subsequent test build, failed saves on iPhone use the Swipe File icon in notifications. Settings shows whether notification banners are allowed. Android uses the same app icon on the home screen, in the long-press menu and in the share sheet. The Quick Settings tile uses a monochrome waveform.

## 0.4.5 (build 10) · 2026-12-19

- All preview builds adopted the name Swipe File. The About page gained links to the developer and the project repository. If a network outage interrupts automatic signature renewal for iPhone, the app tries again later. Installation instructions are organized by device, and an illustrated manual is available offline.

## 0.4.4 (build 9) · 2026-12-19

- The desktop app bundles the browser extension and can pair with Chrome automatically on first connection. Pressing the shortcut on a favorites page opens an import preview. You can filter by title, hold Shift to select a range and skip duplicates. The desktop app also gained options to install the personal test build on iPhone and renew its signature automatically.

## 0.4.3 (build 8) · 2026-12-19

- The new Chrome extension lets you press `Ctrl + Shift + Y` on Douyin, Xiaohongshu or Bilibili to save the current post without copying its link. You can preview past favorites before importing them in bulk. Transcription starts only after confirmation, and the original favorites stay intact.

## 0.4.2 (build 7) · 2026-12-19

- Fixed a false success message when an iPhone failed to save a link. While the computer is offline, the phone stores links locally and lists each one under Pending. When the connection returns, the phone sends links in the order you saved them. Each item stays on the list until its transcript arrives. Clearing all unfinished tasks now requires confirmation.

## 0.4.1 (build 6) · 2026-12-19

- Right-click a note on desktop or long-press or swipe left on mobile to delete it. Deleted notes go to the local trash, leaving copies on other devices intact. While reading on a phone, swipe right from the left edge to go back. Fixed duplicate shortcut notifications and inaccurate computer connection status.

## 0.4.0 (build 5) · 2026-12-19

- Drag the dividers to resize the three desktop panes. The sidebar separates Sources from My Folders, and folders support custom colors. Settings lets you record a keyboard shortcut. Under “Connect My AI,” you can copy a prompt that includes your library path for use with AI tools that can read local files.

## 0.3.0 (build 4) · 2026-12-19

- Added Android and Windows support, including Android phones paired with a Mac and iPhones paired with Windows. Android can save links from Quick Settings or the system share sheet. A global keyboard shortcut on desktop saves a copied link. Windows can transcribe videos, read text from images and generate summaries and outlines locally.

## 0.2.2 (build 3) · 2026-12-18

- Added custom folders and automatic filing by platform. Click or tap a note to edit the text or insert images. Changes save automatically. Local models now generate summaries and outlines. Video analysis runs on request, and you can specify a segment in your comments. New users get a guide and sample notes.

## 0.2.1 (build 2) · 2026-12-18

- Fixed two issues that prevented shortened Bilibili links from opening and caused long videos to block the queue. Added a transcription progress indicator. Notes use the original post title when available and generate one from the content otherwise. They also keep the post description, cover image and text recognized on the cover.

## 0.2.0 (build 1) · 2026-12-18

- Swipe File grew out of [Inspiration Inbox](https://github.com/xuan0707-lll/inspiration-inbox/blob/main/README.en.md), a tool built around iOS Shortcuts. To support different combinations of phones and computers, it became a standalone app that no longer required iCloud or Obsidian. The first build synced notes between iPhone and Mac over the local network. The Mac extracted subtitles when available and used Whisper to transcribe speech otherwise, saving the result locally as a Markdown file.

## Testing and known limitations

Testing covered transcription, local network pairing, the browser extension and in-app updates across an Apple silicon Mac, a physical iPhone, a cloud-based Windows build environment and an Android emulator. More feedback is needed from users of Windows PCs without development tools, with OneDrive or with different security software.

Real-device testing is still pending for iPhone installation and signature renewal over USB from Windows and for a full seven-day wireless renewal cycle. Speech recognition on Windows defaults to Chinese. Automatic rotation of expired self-signed certificates for local network connections is still pending.
