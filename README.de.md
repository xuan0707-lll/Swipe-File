# Swipe File

[简体中文](README.md) · [English](README.en.md) · **Deutsch**

[**macOS (Apple Silicon) ZIP laden**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.13/SwipeFile-Mac-arm64-0.4.13.zip) · [**Windows x64 ZIP laden**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.13/SwipeFile-Windows-x64-0.4.13.zip) · [**Android APK laden**](https://github.com/xuan0707-lll/Swipe-File/releases/download/v0.4.13/SwipeFile-Android-0.4.13.apk) · [**iPhone-Einrichtung**](#iphone-installation-und-nutzung)

Swipe File extrahiert automatisch Videotranskripte und Texterkennung (OCR) aus Douyin, Xiaohongshu und Bilibili und speichert alles als lokale Markdown-Dateien mit verschlüsselter LAN-Synchronisierung zwischen Computer und Smartphone.

> **Warum lokale und offene Verteilung**: Da Swipe File öffentliche Beiträge von Drittplattformen ausliest und transkribiert, lassen sich die vollständigen Funktionen über reguläre App-Stores dauerhaft nicht abbilden. Deshalb ist die Software Open Source und läuft vollständig lokal ohne Cloud-Konto.

[Funktion 1: Transkripte](#funktion-1-automatische-videotranskription) · [Funktion 2: Zusammenfassung & Bildanalyse](#funktion-2-zusammenfassung-gliederung-und-bildanalyse) · [Funktion 3: Chrome-Erweiterung](#funktion-3-chrome-erweiterung) · [Funktion 4: Stapelimport](#funktion-4-stapelimport-aus-verlaufslisten) · [Änderungsprotokoll](#änderungsprotokoll)

## Funktion 1: Automatische Videotranskription

<p align="center"><a href="docs/images/step-phone-copy.png"><img src="docs/images/step-phone-copy.png" width="460" alt="Link auf dem Smartphone kopieren"></a></p>
<p align="center"><a href="docs/images/mac-startpaste.png"><img src="docs/images/mac-startpaste.png" width="840" alt="Link auf dem Computer einfügen"></a></p>
<p align="center"><a href="docs/images/mac-queue.png"><img src="docs/images/mac-queue.png" width="840" alt="Warteschlange auf dem Computer"></a></p>
<p align="center"><a href="docs/images/step-result-annotated.png"><img src="docs/images/step-result-annotated.png" width="880" alt="Markierte Gesamtansicht mit Cover, Autor, Titel und Originallink"></a></p>
<p align="center"><a href="docs/images/step-transcript-annotated.png"><img src="docs/images/step-transcript-annotated.png" width="860" alt="Gesprochenes Transkript im Vollbild"></a></p>

## Funktion 2: Zusammenfassung, Gliederung und Bildanalyse

<p align="center"><a href="docs/images/step-outline-annotated.png"><img src="docs/images/step-outline-annotated.png" width="860" alt="Zusammenfassung und Gliederung markiert"></a></p>
<p align="center"><a href="docs/images/mac-more.png"><img src="docs/images/mac-more.png" width="760" alt="Weitere Aktionen"></a></p>
<p align="center"><a href="docs/images/mac-visual.png"><img src="docs/images/mac-visual.png" width="840" alt="Optionale Bildanalyse"></a></p>

## Funktion 3: Chrome-Erweiterung

<p align="center"><a href="docs/images/mac-chrome.png"><img src="docs/images/mac-chrome.png" width="780" alt="Chrome-Erweiterung unter macOS"></a></p>
<p align="center"><a href="docs/images/win-chrome.png"><img src="docs/images/win-chrome.png" width="780" alt="Chrome-Erweiterung unter Windows"></a></p>
<p align="center"><a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="860" alt="Direktes Einreichen per Tastenkürzel"></a></p>

## Funktion 4: Stapelimport aus Verlaufslisten

<p align="center"><a href="docs/images/extension-import.png"><img src="docs/images/extension-import.png" width="780" alt="Vorschau für den Stapelimport"></a></p>

## Desktop-Einrichtung, Android & iPhone

<details>
<summary><strong>Schritt-für-Schritt-Prompt für Ihren KI-Agenten</strong></summary>

```text
Bitte lies zuerst https://raw.githubusercontent.com/xuan0707-lll/Swipe-File/main/AGENT_SETUP.md und frage mich dann nach meinem Computer- und Smartphone-System. Führe mich anschließend einzeln Schritt für Schritt durch Installation, LAN-Kopplung, Schnellzugriff und den Test meines ersten Videotranskripts.
```

</details>

<p align="center">
  <a href="docs/images/android-zhconfirm.png"><img src="docs/images/android-zhconfirm.png" width="240" alt="Android Schnelleinstellung"></a>
  <a href="docs/images/android-0410-offer.png"><img src="docs/images/android-0410-offer.png" width="240" alt="Android Update-Hinweis"></a>
</p>
<p align="center"><a href="docs/images/step-control-center.png"><img src="docs/images/step-control-center.png" width="520" alt="iPhone Kontrollzentrum mit Hintergrund-Kurzbefehl"></a></p>

## Feedback & Lizenz

Nutzen Sie **Einstellungen → Über → 用户反馈** oder [GitHub Issues](https://github.com/xuan0707-lll/Swipe-File/issues/new?template=feedback.yml). Lizenz: [GNU GPL v3.0](LICENSE) (`GPL-3.0-only`), Drittkomponenten: [THIRD_PARTY.md](THIRD_PARTY.md).

## Änderungsprotokoll

Vollständige Liste (Peking-Zeit): [CHANGELOG.md](CHANGELOG.md).

- **0.4.12 (Build 21) · 2026-12-21**: Desktop-Update-Prüfung ohne 24h-Sperre; dauerhafte rote Punkte an Einstellungen, Über, Software-Update und Nach Updates suchen; klare 2-Schritt-Anleitung für iPhone; 3 Download-Wiederholungsversuche; Repository in `Swipe-File` umbenannt; einseitiges README mit getrennten Funktionen 3 & 4.
- **0.4.11 (Build 20) · 2026-12-21 01:54**: In-App-Feedback, Agent-Anleitung, Windows-Adapter/ASCII-Pfade/Updater-Rollback, Mobil-Korrekturen und OCR-Titel-Fix.
- **0.4.10 (Build 19) · 2026-12-20 18:33**: Videotitel erhalten, Plattform-Icons vor Autorennamen, automatische Update-Hinweise und Größenvergleich.
- **0.4.9–0.4.6 · 2026-12-20**: Onboarding-Reihenfolge, direkte `latest.json`-Prüfung, Android-Kachel, iPhone-Kurzbefehl und Windows-Laufzeitpaket.
