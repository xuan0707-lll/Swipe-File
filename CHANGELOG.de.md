# Änderungsprotokoll für Swipe File

[Zurück zur deutschen Projektseite](README.de.md) · [Veröffentlichungen und Downloads](https://github.com/xuan0707-lll/Swipe-File/releases)

Die neueste Version steht oben. Jeder Eintrag fasst alle Änderungen einer Version zusammen und nennt nur die Nummer und das Datum des letzten Builds. Alle Zeitangaben beziehen sich auf die Pekinger Zeit (UTC+8). Für veröffentlichte Builds gilt der Zeitpunkt der Veröffentlichung auf GitHub, für Testversionen das Datum aus dem Entwicklungsprotokoll.

## 0.4.17 (Build 27) · 2027-01-01

- Unter Windows öffnete die Feedback-Schaltfläche manchmal den Dokumentenordner. Falls sich der Browser nicht öffnet, lässt sich der Feedback-Link jetzt auf allen Plattformen kopieren.
- Windows wiederholt unterbrochene Downloads der Sprachkomponenten und setzt sie fort, sofern der Server dies unterstützt. Fehlermeldungen nennen die betroffene Komponente. Auf dem Smartphone erscheint ein Hinweis, wo fehlende Komponenten am Windows-PC installiert werden können.
- Nach einer erneuten Prüfung der lokalen Modelle bleiben die Aktionen zum Fortsetzen oder Wiederholen verfügbar. Unter macOS wurden die Zeichensetzung und die Behandlung fehlerhafter Zeichen in chinesischen Transkripten verbessert.

## 0.4.16 (Build 26) · 2026-12-23

- Unterstützung für WeChat-Official-Account-Artikel (`mp.weixin.qq.com`) hinzugefügt: Titel, Autor, Titelbild, Fettdruck und Text werden direkt von der öffentlichen Artikelseite gelesen, bis zu 40 eingebettete Bilder (auf 1240 px skaliert) bleiben an ihrer ursprünglichen Position erhalten, ohne Audiodownload oder Whisper-Transkription. Bei Verifizierungsseiten oder gelöschten Beiträgen erscheint ein klarer Hinweis.
- Xiaohongshu-Galerien und Douyin-`/note/`-Bildbeiträge speichern und betten nun jedes Bild in der Originalreihenfolge neben dem erkannten OCR-Text ein. Beim Kopieren als Klartext bleiben Bildlinks weiterhin ausgeschlossen.
- Fehler bei der macOS-LAN-Bindung behoben: Nach dem Aufwachen oder bei laufenden virtuellen Adaptern (Parallels, VMware, Docker) konnte der Empfänger dauerhaft an einer virtuellen Bridge hängen bleiben. Desktop-Apps bevorzugen nun physische WLAN-/Ethernet-Adapter und binden sich automatisch neu, sobald eine bessere Verbindung verfügbar ist.

## 0.4.15 (Build 24) · 2026-12-22

- Fehler bei Bilibili-Audiostreams behoben, wenn Streams über Port `8082` oder `edge.mountaintoys.cn` ausgeliefert wurden. Offizielle CDN-Knoten werden weiterhin bevorzugt genutzt.
- Zeitlimit für die Prüfung des iPhone-Signaturdienstes von 4 auf 12 Sekunden erhöht und Hinweise für „Verifizierungsdienst nicht erreichbar“ sowie „iPhone zum Verlängern verbinden“ getrennt.
- Agent-Hinweis in der README und `AGENT_SETUP.md` aktualisiert, damit KI-Agenten Umgebung, Download, SHA-256-Prüfung, Installation und LAN-/Firewall-Prüfung aktiv übernehmen und lokale Sicherheitshinweise verständlich erklären.

## 0.4.14 (Build 23) · 2026-12-21

- Fehler bei der Vorabprüfung behoben, der drahtlose iPhone-Versionssprünge blockierte und die automatische Verlängerung pausierte. Nach der Installation werden neue Versionsnummer und Installationspfad weiterhin streng geprüft.
- Beide Ziehgriffe der Desktop-Spalten wurden von 7 px auf 14 px verbreitert, mit sichtbaren Trennlinien, Hover-Hervorhebung und sanftem Wiederöffnen ohne blinde Zonen. Die eingeklappte Symbolleiste bietet jetzt eine Schaltfläche „Seitenleiste erweitern“ und zeigt bei Bedarf weiterhin die Warnung zur iPhone-Verlängerung.
- Direkte Links von der Startseite zu vollständigen Änderungsprotokollen auf Chinesisch, Englisch und Deutsch für alle 18 vorherigen Versionen ergänzt.

## 0.4.13 (Build 22) · 2026-12-21 11:26

- Ist die automatische Signaturverlängerung aktiviert, überträgt der Computer nach einem Update auch die neue Version für das gekoppelte iPhone per WLAN oder USB. Das funktioniert bereits vor Ablauf der Signatur. Zwei Fehler wurden behoben, die nach einem Update die automatische Verlängerung unterbrechen oder ein vorzeitiges Update über „Manuell verlängern“ verhindern konnten.
- Android lädt Updates mit dem Download-Manager des Systems herunter. Der Download läuft bei gesperrtem Bildschirm und im Hintergrund weiter. Den Fortschritt sehen Sie in der Benachrichtigungsleiste und beim erneuten Öffnen der App. Nach dem Download prüft Swipe File das Installationspaket.

## 0.4.12 (Build 21) · 2026-12-21 02:43

- Auf dem Mac und unter Windows sucht Swipe File beim Start und bei jeder Rückkehr in den Vordergrund nach Updates. Ist eine neue Version verfügbar, erscheint ein Hinweis. Die bisherige Wartezeit von 24 Stunden entfällt.
- Auch nach der Auswahl von „Später erinnern“ bleibt der rote Punkt bis zum Abschluss des Updates sichtbar. Auf dem Computer erscheint er bei „Einstellungen“ und „Über“, auf dem Smartphone bei „Einstellungen“ und „Softwareupdate“ sowie auf der Schaltfläche „Nach Updates suchen“.
- Auf dem iPhone führt „Am Computer aktualisieren (Schritte anzeigen)“ unter „Softwareupdate“ zu einer Anleitung. Sie erklärt in zwei Schritten, wie Sie die Signatur am Computer verlängern und das Update installieren.
- Unter Android startet der Download nach einer vorübergehenden Verbindungsstörung oder Zeitüberschreitung bis zu dreimal neu. Schlagen alle Versuche fehl, können Sie das Paket weiterhin im Browser herunterladen.
- Das GitHub-Repository heißt jetzt `Swipe-File`. Die alte Adresse leitet automatisch zum neuen Repository weiter. Die Projektseiten in allen drei Sprachen behandeln die Chrome-Erweiterung und den Sammelimport vorhandener Favoriten in eigenen Abschnitten. Auf den neuen Screenshots des gesamten Bildschirms markieren rote Kreise die Bedienelemente.

## 0.4.11 (Build 20) · 2026-12-21 01:54

- Auf dem Smartphone und dem Computer öffnet „Einstellungen → Über → Feedback“ ein GitHub-Formular. Nur die App-Version und das Betriebssystem sind vorausgefüllt. Eigene Notizen werden nicht automatisch angehängt.
- Die neue [Anleitung für KI-Agenten](AGENT_SETUP.md) ergänzt die einseitigen Anleitungen auf Chinesisch, Englisch und Deutsch. Damit kann Ihr eigener KI-Assistent Sie durch die Installation, die Gerätekopplung und die Erstellung des ersten Transkripts führen.
- Windows bevorzugt physische Netzwerkadapter, damit virtuelle Adapter von WSL2, Hyper-V, Docker oder VPNs die Kopplung seltener stören. Computer und Smartphones bevorzugen Adressen im Bereich `192.168.x.x`. Die Einstellungen enthalten Hinweise zum privaten Netzwerkprofil und zur Freigabe von TCP-Port 19867 in der Firewall.
- Die Hinweise zum Wiederherstellen der Verbindung zwischen Smartphone und Computer wurden überarbeitet. Bei einer Zeitüberschreitung während der Einrichtung eines Kurzbefehls sucht das iPhone erneut nach dem Computer und gibt ihm mehr Zeit zum Aufwachen. Die Anleitung zum Sichern über das Kontrollzentrum beschreibt jetzt auch die manuelle Einrichtung unter Windows. Eine Fehlermeldung, die immer auf einen Mac verwies, und die Anleitung zur Zuweisung von Eingaben wurden korrigiert.
- Ab Android 14 gibt die App `ServiceInfoCallback` rechtzeitig frei und beendet beim Schließen die Gerätesuche. Die Synchronisierung unterscheidet Zertifikatsfehler von vorübergehenden Verbindungsabbrüchen und beendet Wiederholungsversuche bei dauerhaften Fehlern. Benachrichtigungen zur Transkription fragen den Fortschritt nur über nicht getaktete Verbindungen ab und laufen nach einer einheitlichen Frist ab. Für das Hinzufügen der Kachel zu den Schnelleinstellungen gilt eine Wartezeit von 30 Sekunden.
- Einige Bildbeiträge ohne Titel erhielten irrtümlich den Titel „Bild 1“. Dieser Fehler wurde behoben. Windows kann Modelle aus Pfaden mit chinesischen oder anderen Nicht-ASCII-Zeichen laden. Beim Öffnen externer Links wertet die App den regulären Rückgabecode `1` von `explorer.exe` nicht mehr als Fehler. Unterbrochene Modelldownloads werden zuverlässiger erkannt.
- Vor dem Austausch der Programmdateien und beim Wiederherstellen der vorherigen Version beendet das Windows-Updateprogramm die zugehörigen Prozesse `python.exe` und `SwipeFileSigner.exe`. Es ignoriert `desktop.ini` und `Thumbs.db` und verarbeitet Pfade mit abschließendem Backslash sowie eine leere Umgebungsvariable `LOCALAPPDATA` korrekt.

## 0.4.10 (Build 19) · 2026-12-20 18:33

- Manche Beiträge erschienen nach der Transkription als „Unbenannt“. Der Originaltitel bleibt nun auch dann erhalten, wenn er mit dem Anfang der Beschreibung übereinstimmt. Das Plattformsymbol steht vor dem Namen des Autors, damit mehr Platz für den Titel bleibt.
- Beim Öffnen der Bibliothek und bei der Rückkehr aus dem Hintergrund sucht die mobile App erneut nach Updates. Der Hinweis erscheint, sobald auf der Startseite keine Eingabe mehr läuft. Der Dialog zeigt die alte Versionsnummer durchgestrichen an und führt den Speicherbedarf beider Versionen getrennt von der Downloadgröße auf. Beim ersten Aufruf der Startseite nach dem Update erscheint „Neu in dieser Version“.
- Bei einem Netzwerkfehler unter Android können Sie dasselbe offizielle Installationspaket im Browser herunterladen. Auf dem iPhone geht die Einrichtung nach der Rückkehr aus der Kurzbefehle-App automatisch weiter. Es ist keine zusätzliche Prüfung nötig, und die Zwischenablage bleibt unverändert. „Alle Repositorys“ öffnet auf dem Smartphone die öffentlichen Repositorys des Entwicklers.

## 0.4.9 (Build 18) · 2026-12-20 16:05

- Die Ersteinrichtung auf dem Smartphone beginnt mit der Willkommensseite. Danach folgen die Verbindung mit dem Computer und die Einrichtung des Schnellzugriffs. Bei bereits gekoppelten Geräten entfällt das erneute Scannen des QR-Codes. Android bestätigt das Speichern und kann den Fortschritt der Transkription in der Benachrichtigungsleiste anzeigen. Die Mac-App gibt Hinweise zu fehlenden Sprachkomponenten und wiederholt die Erkennung bei längeren Textwiederholungen.

## 0.4.8 (Build 17) · 2026-12-20 15:13

- Unter Android, macOS und Windows sucht die App nach dem Laden der Startseite automatisch nach Updates. Sie liest `latest.json` direkt von der GitHub-Veröffentlichungsseite, um Fehler durch begrenzte API-Abfragen zu vermeiden. Wenn Sie gerade eine Notiz bearbeiten oder ein Gerät koppeln, erscheint der Hinweis erst nach Abschluss des Vorgangs und der Rückkehr zur Startseite.

## 0.4.7 (Build 16) · 2026-12-20 13:36

- Direkt nach der ersten Kopplung können Sie den Schnellzugriff einrichten. Ab Android 13 genügt ein Tippen, um das Hinzufügen einer Kachel zu den Schnelleinstellungen anzufordern. Auf dem iPhone lässt sich der im Hintergrund ausgeführte Kurzbefehl „In Swipe File sichern“ über einen gekoppelten Mac hinzufügen.
- Die Aktion im Kontrollzentrum des iPhone heißt jetzt einheitlich „In Swipe File sichern“ und behält das Zauberstabsymbol von iOS. Schlägt das Speichern fehl, nennt der Kurzbefehl den Grund, statt nur „Vorgang abgebrochen“ anzuzeigen.
- Beim Wechsel zu einem anderen Beitrag im Browser verschwindet die Bestätigung für den vorherigen Beitrag. Das Symbol für ausstehende Aufgaben bleibt beim Einklappen der Seitenleiste auf dem Computer korrekt ausgerichtet.

## 0.4.6 (Build 14) · 2026-12-20 11:11 · Testversion

- Die [erste öffentliche Version unter dem Namen Swipe File](https://github.com/xuan0707-lll/Swipe-File/releases/tag/v0.4.6) erschien für macOS, Windows, iOS und Android. Bestehende Bibliotheken behielten ihren Speicherort.
- Im Browser können Sie den aktuellen Beitrag per Tastenkürzel speichern und vorhandene Favoriten gesammelt importieren. Ist der Computer offline, speichert das Smartphone die Links lokal und überträgt sie, sobald die Verbindung wieder steht.
- Auf der mobilen Startseite öffnet eine Wischbewegung vom linken Bildschirmrand nach rechts die Ordnerleiste. In einer Notiz oder in den Einstellungen führt dieselbe Geste eine Ebene zurück. Mit der Mehrfachauswahl können Sie mehrere Notizen gleichzeitig verwalten. „Alle auswählen“ gilt nur für die aktuelle Liste oder die Suchergebnisse. Erst nach Bestätigung wandern die ausgewählten Notizen in den lokalen Papierkorb.
- Auf dem iPhone lässt sich direkt in der App ein Kurzbefehl hinzufügen, der kopierte Links im Hintergrund sichert. Der Beitrag bleibt dabei geöffnet. Bei der Installation über den Mac können Sie Ihr Konto im Installationsfenster bestätigen. Der Computer speichert die Anmeldedaten für die persönliche Signatur lokal und verschlüsselt. Die Verlängerung per WLAN und erneute Versuche nach Verbindungsabbrüchen funktionieren zuverlässiger. Nach Ablauf der Anmeldung können Sie dasselbe Konto erneut bestätigen.
- Die Modelle für Spracherkennung, Text- und Bildanalyse nutzen auf dem Mac eine gemeinsame Laufzeitumgebung. Bei identischen Modellen sank der Speicherbedarf im Test um rund 974 MB. Die portable Windows-Version enthält die erforderlichen Laufzeitbibliotheken. Fehler beim Update durch bestimmte Pfade und zurückgebliebene Sicherungskopien wurden behoben.
- In der anschließenden Testversion erscheint bei fehlgeschlagenen Speichervorgängen auf dem iPhone das App-Symbol von Swipe File in der Mitteilung. In den Einstellungen können Sie prüfen, ob Banner erlaubt sind. Android verwendet auf dem Startbildschirm, im Kontextmenü und im Teilen-Menü dasselbe App-Symbol. Die Kachel in den Schnelleinstellungen zeigt eine einfarbige Wellenform.

## 0.4.5 (Build 10) · 2026-12-19

- Alle Vorabversionen tragen den Namen Swipe File. Unter „Über“ finden Sie Links zum Entwickler und zum Projekt-Repository. Bei vorübergehendem Netzausfall versucht die App später erneut, die iPhone-Signatur zu verlängern. Die Installationsanleitung ist nach Geräten gegliedert. Ein bebildertes Handbuch steht auch offline zur Verfügung.

## 0.4.4 (Build 9) · 2026-12-19

- Die Desktop-App enthält die Browsererweiterung und kann sich beim ersten Verbindungsaufbau automatisch mit Chrome koppeln. Auf der Favoritenseite öffnet das Tastenkürzel eine Importvorschau. Sie können nach Titeln filtern, mit gedrückter Umschalttaste einen Bereich auswählen und Duplikate überspringen. Über die Desktop-App lässt sich auch die persönliche Testversion auf dem iPhone installieren und deren Signatur automatisch verlängern.

## 0.4.3 (Build 8) · 2026-12-19

- Mit der neuen Chrome-Erweiterung speichern Sie den aktuellen Beitrag auf Douyin, Xiaohongshu oder Bilibili per `Strg + Umschalt + Y`, ohne den Link zu kopieren. Vor dem Sammelimport können Sie die bisherigen Favoriten in einer Vorschau prüfen. Die Transkription beginnt erst nach Ihrer Bestätigung. Die Favoriten auf der Plattform bleiben unverändert.

## 0.4.2 (Build 7) · 2026-12-19

- Ein Fehler wurde behoben, durch den das iPhone nach einem fehlgeschlagenen Speichervorgang fälschlich einen Erfolg meldete. Ist der Computer offline, speichert das Smartphone jeden Link lokal und zeigt ihn unter „Ausstehend“ an. Sobald die Verbindung wieder steht, überträgt es die Links in der Reihenfolge, in der Sie sie gespeichert haben. Jeder Eintrag bleibt bis zum Eingang des Transkripts sichtbar. Das Leeren der gesamten Warteschlange erfordert eine Bestätigung.

## 0.4.1 (Build 6) · 2026-12-19

- Auf dem Computer löschen Sie Notizen per Rechtsklick, auf dem Smartphone durch langes Drücken oder Wischen nach links. Gelöschte Notizen landen im lokalen Papierkorb. Kopien auf anderen Geräten bleiben erhalten. Beim Lesen auf dem Smartphone gelangen Sie durch Wischen vom linken Rand nach rechts zurück. Doppelte Mitteilungen von Kurzbefehlen und falsche Angaben zum Verbindungsstatus des Computers wurden behoben.

## 0.4.0 (Build 5) · 2026-12-19

- Auf dem Computer können Sie die Breite der drei Spalten durch Ziehen der Trennlinien ändern. Die Seitenleiste trennt „Quellen“ und „Meine Ordner“. Für Ordner lassen sich eigene Farben wählen. In den Einstellungen können Sie Tastenkürzel aufzeichnen und unter „Meine KI verbinden“ eine Anweisung mit dem Pfad zur Bibliothek kopieren. Diese eignet sich für KI-Tools mit Zugriff auf lokale Dateien.

## 0.3.0 (Build 4) · 2026-12-19

- Mit den neuen Versionen für Android und Windows lassen sich auch Android-Smartphones mit einem Mac und iPhones mit einem Windows-PC koppeln. Unter Android speichern Sie Links über die Schnelleinstellungen oder das Teilen-Menü. Auf dem Computer übernimmt ein systemweites Tastenkürzel den kopierten Link. Windows kann Videos lokal transkribieren, Text in Bildern erkennen sowie Zusammenfassungen und Gliederungen erstellen.

## 0.2.2 (Build 3) · 2026-12-18

- Eigene Ordner und die automatische Ablage nach Plattform erleichtern die Organisation. Klicken oder tippen Sie in eine Notiz, um Text zu bearbeiten oder Bilder einzufügen. Änderungen werden automatisch gespeichert. Lokale Modelle erstellen Zusammenfassungen und Gliederungen. Die Analyse von Videobildern erfolgt auf Wunsch. In den Anmerkungen können Sie den gewünschten Ausschnitt angeben. Für den Einstieg gibt es eine Anleitung und Beispielnotizen.

## 0.2.1 (Build 2) · 2026-12-18

- Fehler beim Auflösen von Bilibili-Kurzlinks und Blockaden der Warteschlange durch lange Videos wurden behoben. Eine Anzeige informiert über den Fortschritt der Transkription. Notizen übernehmen den Originaltitel des Beitrags. Fehlt er, erzeugt die App einen Titel aus dem Inhalt. Die Beschreibung des Beitrags, das Titelbild und der darauf erkannte Text bleiben erhalten.

## 0.2.0 (Build 1) · 2026-12-18

- Swipe File entstand aus dem [Inspirationsarchiv](https://github.com/xuan0707-lll/inspiration-inbox/blob/main/README.de.md), einem Werkzeug auf Basis von iOS-Kurzbefehlen. Damit sich Smartphones und Computer mit unterschiedlichen Betriebssystemen kombinieren lassen, wurde daraus eine eigenständige App, die weder iCloud noch Obsidian voraussetzt. Die erste Version synchronisierte iPhone und Mac über das lokale Netzwerk. Der Mac übernahm vorhandene Untertitel oder transkribierte die Tonspur mit Whisper und speicherte das Ergebnis lokal als Markdown-Datei.

## Tests und bekannte Einschränkungen

Die Tests umfassten die Transkription, die Kopplung im lokalen Netzwerk, die Browsererweiterung und Updates innerhalb der App. Zum Einsatz kamen ein Mac mit Apple-Chip, ein iPhone, eine Windows-Build-Umgebung in der Cloud und ein Android-Emulator. Für private Windows-PCs ohne Entwicklungsumgebung, mit OneDrive oder mit unterschiedlicher Sicherheitssoftware sind weitere Erfahrungsberichte erwünscht.

Ausstehend sind Tests zur Installation und Signaturverlängerung auf einem per USB an einen Windows-PC angeschlossenen iPhone sowie ein vollständiger siebentägiger Zyklus der Signaturverlängerung per WLAN. Unter Windows ist für die Spracherkennung standardmäßig Chinesisch eingestellt. Der automatische Austausch abgelaufener, selbst signierter Zertifikate für das lokale Netzwerk ist noch nicht implementiert.
