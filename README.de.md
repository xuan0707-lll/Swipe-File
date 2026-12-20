# Swipe File (灵感库)

[简体中文](README.md) · [English](README.en.md) · **Deutsch**

[**macOS (Apple Silicon) ZIP laden**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Mac-arm64-0.4.11.zip) · [**Windows x64 ZIP laden**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Windows-x64-0.4.11.zip) · [**Android APK laden**](https://github.com/xuan0707-lll/inspiration-next/releases/download/v0.4.11/SwipeFile-Android-0.4.11.apk) · [**iPhone-Einrichtung**](#iphone-installation-und-nutzung)

Swipe File (灵感库) ist eine lokal laufende, plattformübergreifende Anwendung zur automatischen Extraktion und Verwaltung von Videotranskripten für Douyin, Xiaohongshu und Bilibili. Nach dem Kopieren und Einreichen eines Links liest der Desktop zunächst vorhandene Untertitel aus, transkribiert Sprache lokal ohne verfügbare Untertitel und führt bei Bilderbeiträgen eine lokale Texterkennung in Seitenreihenfolge durch. Transkripte, Zusammenfassungen, Gliederungen und optionale Bildbeschreibungen werden als Standard-Markdown-Dateien lokal gespeichert und verschlüsselt im LAN zwischen Computer und Smartphone synchronisiert.

[Transkript-Extraktion](#funktion-1-automatische-videotranskription-und-ocr) · [Bearbeitung & Bildanalyse](#funktion-2-lokale-bearbeitung-ordner-und-bildanalyse) · [Desktop-Setup](#desktop-installation-und-einrichtung) · [Android](#android-installation-und-nutzung) · [iPhone](#iphone-installation-und-nutzung) · [Chrome-Erweiterung](#chrome-erweiterung-und-stapelimport) · [Speicherort](#lokale-speicherung-und-ki-zugriff) · [Feedback](#feedback-und-updates)

**v0.4.11** ergänzt den Button **用户反馈** (Feedback) unter Einstellungen → Über, verbessert die Windows-Netzwerkadapter-Auswahl, ergänzt ASCII-Pfade für lokale Modelle bei Umlauten/Unicode-Benutzernamen auf Windows, korrigiert den Updater-Rollback bei gesperrten Dateien und verhindert den fehlerhaften OCR-Titel `第 1 张`. Prüfsummen finden Sie unter [Release v0.4.11](https://github.com/xuan0707-lll/inspiration-next/releases/tag/v0.4.11).

<p align="center">
  <a href="docs/images/mac-library.png"><img src="docs/images/mac-library.png" width="900" alt="Dreispalten-Ansicht von Swipe File unter macOS"></a>
</p>

## Funktion 1: Automatische Videotranskription und OCR

Kopieren Sie einen Link aus Douyin, Xiaohongshu oder Bilibili und übergeben Sie ihn per Tastenkürzel, Schnellschalter oder Einfügen. Der Computer bevorzugt vorhandene Untertitel, nutzt andernfalls ein lokales Sprachmodell und erkennt Text in Bilderbeiträgen sequenziell.

<p align="center">
  <a href="docs/images/mac-reading.png"><img src="docs/images/mac-reading.png" width="880" alt="Detailansicht mit Titelbild, Autor, Plattform-Icon, Link und Transkript"></a>
</p>

<p align="center">
  <a href="docs/images/mac-transcript.png"><img src="docs/images/mac-transcript.png" width="760" alt="Transkript mit automatisch erstellter Zusammenfassung und Gliederung"></a>
</p>

Ist der Computer offline oder im Ruhezustand, hält das Smartphone offene Links in der Warteschlange bereit und überträgt sie automatisch nach der Wiederverbindung im LAN.

## Funktion 2: Lokale Bearbeitung, Ordner und Bildanalyse

Titel, Notizen und Transkripte lassen sich direkt anklicken, bearbeiten und automatisch speichern. Lokale Bilder, Volltextsuche, Ordnerhierarchien, Favoritensterne und ein lokaler Papierkorb stehen bereit. Für Szenen- und Bildanalysen fügen Sie Einträge manuell dem Ordner 画面识别 hinzu.

<p align="center">
  <a href="docs/images/mac-more.png"><img src="docs/images/mac-more.png" width="700" alt="Weitere Aktionen für Bildanalyse und Zusammenfassung"></a>
</p>

## Desktop-Installation und Einrichtung

### macOS

Entpacken Sie `SwipeFile-Mac-arm64-0.4.11.zip` (Apple Silicon, macOS 13+) und verschieben Sie die App nach Programme. Standard-Tastenkürzel: **Control + Option + V**. Das Paket ist lokal ad-hoc signiert und nicht von Apple notarisiert.

<p align="center">
  <a href="docs/images/mac-settings.png"><img src="docs/images/mac-settings.png" width="740" alt="Allgemeine Einstellungen unter macOS"></a>
</p>

### Windows

Entpacken Sie `SwipeFile-Windows-x64-0.4.11.zip` vollständig in einen beschreibbaren Ordner und starten Sie `inspiration_next.exe`. Standard-Tastenkürzel: **Ctrl + Alt + Space**. Für die LAN-Kopplung das Netzwerk auf **Privates Netzwerk** stellen und TCP-Port `19867` in der Windows-Firewall freigeben.

<p align="center">
  <a href="docs/images/windows-start.png"><img src="docs/images/windows-start.png" width="820" alt="Startansicht von Swipe File unter Windows"></a>
</p>

<p align="center">
  <a href="docs/images/windows-settings.png"><img src="docs/images/windows-settings.png" width="750" alt="Tastenkürzel und Hinweiston unter Windows"></a>
</p>

<p align="center">
  <a href="docs/images/mac-models.png"><img src="docs/images/mac-models.png" width="800" alt="Lokale Modelle verwalten"></a>
</p>

<p align="center">
  <a href="docs/images/mac-devices.png"><img src="docs/images/mac-devices.png" width="800" alt="Geräteverbindung und iPhone-Installation"></a>
</p>

<details>
<summary><strong>Schritt-für-Schritt-Prompt für Ihren KI-Agenten</strong></summary>

```text
Bitte lies zuerst https://raw.githubusercontent.com/xuan0707-lll/inspiration-next/main/AGENT_SETUP.md und frage mich dann nach meinem Computer- und Smartphone-System. Führe mich anschließend einzeln Schritt für Schritt durch Installation, LAN-Kopplung, Schnellzugriff und den Test meines ersten Videotranskripts. Warte nach jedem Schritt auf meine Bestätigung.
```

</details>

## Android-Installation und Nutzung

Installieren Sie die APK direkt, koppeln Sie das Smartphone per QR-Code mit dem Computer, fügen Sie die Schnelleinstellungskachel hinzu und aktivieren Sie bei Bedarf Benachrichtigungen für den Transkriptionsstatus.

<p align="center">
  <a href="docs/images/mobile-connect.png"><img src="docs/images/mobile-connect.png" width="700" alt="Verbindung zum Computer auf dem Smartphone"></a>
</p>

<p align="center">
  <a href="docs/images/android-quick-add.png"><img src="docs/images/android-quick-add.png" width="300" alt="Bestätigung für Android-Schnelleinstellung"></a>
</p>

<p align="center">
  <a href="docs/images/android-setup.png"><img src="docs/images/android-setup.png" width="700" alt="Kachel in den Android-Schnelleinstellungen hinzufügen"></a>
</p>

<p align="center">
  <a href="docs/images/android-alerts.png"><img src="docs/images/android-alerts.png" width="300" alt="Benachrichtigungen für Transkriptionen aktivieren"></a>
</p>

<p align="center">
  <a href="docs/images/android-capture.png"><img src="docs/images/android-capture.png" width="700" alt="Teilen-Menü und Schnelleinstellung unter Android"></a>
</p>

<p align="center">
  <a href="docs/images/android-offline.png"><img src="docs/images/android-offline.png" width="700" alt="Offline-Warteschlange unter Android"></a>
</p>

## iPhone-Installation und Nutzung

Die iPhone-Version wird per persönlicher Signierung über Ihren Computer installiert (kostenlose Apple-Signaturen sind meist 7 Tage gültig und lassen sich ohne Datenverlust erneuern).

<p align="center">
  <a href="docs/images/mac-install.png"><img src="docs/images/mac-install.png" width="540" alt="Bestätigungsfenster für iPhone-Signierung"></a>
</p>

<p align="center">
  <a href="docs/images/account.png"><img src="docs/images/account.png" width="700" alt="Apple-Konto-Verifizierung"></a>
</p>

<p align="center">
  <a href="docs/images/iphone-verify.png"><img src="docs/images/iphone-verify.png" width="300" alt="Hintergrund-Kurzbefehl auf dem iPhone hinzufügen"></a>
</p>

<p align="center">
  <a href="docs/images/iphone-control.png"><img src="docs/images/iphone-control.png" width="300" alt="Kontrollzentrum auf dem iPhone"></a>
</p>

<p align="center">
  <a href="docs/images/mobile-reader.png"><img src="docs/images/mobile-reader.png" width="710" alt="Leseansicht auf iPhone und Android"></a>
</p>

## Chrome-Erweiterung und Stapelimport

Installieren Sie die Erweiterung über Einstellungen → Browser-Erweiterung. Mit **Control + Shift + Y** (macOS) oder **Ctrl + Shift + Y** (Windows) senden Sie die aktuelle Seite direkt an die Warteschlange oder öffnen auf Übersichtsseiten das Importfenster.

<p align="center">
  <a href="docs/images/mac-browser.png"><img src="docs/images/mac-browser.png" width="750" alt="Browser-Erweiterung unter macOS"></a>
</p>

<p align="center">
  <a href="docs/images/windows-browser.png"><img src="docs/images/windows-browser.png" width="750" alt="Browser-Erweiterung unter Windows"></a>
</p>

<p align="center">
  <a href="docs/images/extension-hotkey.png"><img src="docs/images/extension-hotkey.png" width="880" alt="Übermittlung per Tastenkürzel im Browser"></a>
</p>

<p align="center">
  <a href="docs/images/extension-import.png"><img src="docs/images/extension-import.png" width="740" alt="Vorschau für den Stapelimport"></a>
</p>

## Lokale Speicherung und KI-Zugriff

Alle Texte und Anhänge liegen als einfache Markdown-Dateien lokal auf Ihrem Gerät. Es wird weder ein Cloud-Konto noch Obsidian vorausgesetzt.

## Feedback und Updates

Nutzen Sie **Einstellungen → Über → 用户反馈** in der App oder [GitHub Issues](https://github.com/xuan0707-lll/inspiration-next/issues/new?template=feedback.yml). Teilen Sie niemals Passwörter, Kopplungscodes oder private Texte. Änderungen stehen in [CHANGELOG.md](CHANGELOG.md).

## Bekannte Einschränkungen

- macOS-Pakete sind nicht Apple-notarisiert, Windows-Pakete nicht kommerziell signiert, iPhone nutzt 7-Tage-Signierung.
- Windows nutzt derzeit standardmäßig chinesische Spracherkennung ohne die macOS-Mehrstufen-Segmentierung.
- Das selbstsignierte 365-Tage-LAN-Zertifikat rotiert noch nicht automatisch.
- Reale Windows-PCs ohne Entwicklungsumgebung, Windows mit physischem iPhone und ein kompletter 7-Tage-Erneuerungszyklus sind noch ungetestet.

## Lizenz

Copyright © 2026 xuan0707-lll

Veröffentlicht unter [GNU GPL v3.0](LICENSE) (`GPL-3.0-only`). Drittanbieter-Komponenten siehe [THIRD_PARTY.md](THIRD_PARTY.md).
