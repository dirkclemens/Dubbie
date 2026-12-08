# Dubbie

Doppelte und ähnliche Fotos und Videos finden, prüfen und nachvollziehbar ablegen. Native SwiftUI-App für macOS 15 oder neuer, für Apple Silicon und Intel. Die Oberfläche gibt es auf Deutsch und Englisch.

![Dubbie mit einer Gruppe identischer Dateien](screenshot.png)

## Download

Ein fertiger Build liegt auf der [Releases-Seite](https://github.com/dirkclemens/Dubbie/releases/latest) als `Dubbie.dmg` (ad-hoc signiert, universal). Er ist nicht von Apple notarisiert, deshalb blockiert macOS den ersten Start. Quarantäne vor dem Öffnen entfernen:

```sh
xattr -dr com.apple.quarantine /Applications/Dubbie.app
```

Beim Start und danach täglich fragt die App bei adcore.de nach einer neuen Version und bietet sie gegebenenfalls als Download an (auch über „Nach Updates suchen …“ im App-Menü).

## Benutzung

1. Quellordner hinzufügen. Netzwerkfreigaben vorher im Finder einbinden.
2. Einen separaten Ablageordner außerhalb der Quellen wählen.
3. Sammlung scannen. Exakte Kopien werden mit SHA-256 verglichen; ähnliche Bilder mit Apples lokalem Vision-Framework. Videos werden anhand ihrer Laufzeit und drei Frames bei 10, 50 und 90 Prozent verglichen.
4. Jede Gruppe prüfen. Dateien öffnen, im Finder zeigen, eine Version zum Behalten wählen und die anderen einzeln zur Ablage markieren. Zusätzliche Versionen können ebenfalls bleiben.
5. „Freigeben & weiter“ oder Enter bestätigt die Auswahl und öffnet die nächste offene Gruppe. Nur diese Freigaben werden verarbeitet. Änderungen an der Auswahl oder der Empfehlungsregel heben die Freigabe auf.
6. „Auswahl ablegen“ öffnet eine abschließende Liste aller betroffenen Quelldateien. Erst „Jetzt verschieben“ beginnt den Vorgang.

„Auflösung & Qualität“ priorisiert Pixelanzahl, dann Dateigröße. Das ist eine Heuristik; Schärfe, HDR, RAW-Vorteile, Audioqualität und vollständige Metadaten werden nicht bewertet. Alternativ sind älteste oder größte Datei als Regel wählbar. Das angezeigte Erstellungsdatum ist das Dateisystemdatum, kein EXIF-Aufnahmedatum.

## Schnelles Prüfen

Die Standardansicht „Ungeprüft“ enthält offene Gruppen. Freigegebene und zurückgestellte Gruppen verschwinden aus dieser Warteschlange. Der Zähler zeigt geprüfte und zurückgestellte Gruppen an. Filter ermöglichen den Zugriff auf erledigte Gruppen und eine separate Warteschlange „Zurückgestellt“. Die Suche und der gewählte Filter gelten auch für die Navigation.

| Taste | Aktion |
| --- | --- |
| Enter | Auswahl freigeben und zur nächsten offenen Gruppe springen |
| 1–9 | Nummerierte Version behalten, alle übrigen zur Ablage vorschlagen |
| ← / → | Vorherige / nächste Gruppe in der aktuellen Ansicht |
| ↑ / ↓ | Dateifokus für die Vorschau bewegen |
| Leertaste | Fokussierte Datei in großer Quick-Look-Vorschau öffnen |
| Escape | Vorschau schließen |
| S | Aktuelle Gruppe zurückstellen und weitermachen |
| K | Alle Dateien behalten, Gruppe erledigen und weitermachen |
| ⌘Z | Letzte Entscheidung rückgängig machen, mehrstufig |

Die Buttons bieten dieselben Aktionen. Tastenkürzel greifen nicht beim Schreiben in Textfeldern oder in geöffneten Dialogen. Rückgängig stellt Auswahl, Freigabe, Zurückstellung und vorherige Ansicht wieder her. Navigation allein erzeugt keine Undo-Schritte. Die Entscheidungshistorie gilt für den aktuellen Scan und wird vor tatsächlichen Dateioperationen oder beim Ändern der Quellen verworfen. Sie ersetzt nicht die protokollbasierte Wiederherstellung bereits verschobener Dateien.

## Ablage und Wiederherstellung

Jeder Durchlauf erzeugt einen eigenen Ordner:

```
Ablage/Dubbie-<Zeit>-<Kennung>/
  <Quellordner>-<Quellenkennung>/
    <ursprüngliche Unterordner>/<Dateiname>
  Dubbie-Protokoll.json
```

Die App kopiert eine ausgewählte Datei zunächst vollständig, überprüft die SHA-256-Prüfsumme, schreibt den Kopierzustand ins Protokoll und entfernt erst danach die Quelle. Die behaltene Version muss weiterhin lesbar und gegenüber dem Scan unverändert sein. Bei exakten Duplikaten wird auch ihre Prüfsumme abgeglichen. Fehler werden pro Datei gemeldet; bereits erfolgreich abgelegte Dateien bleiben protokolliert. Bei Platzmangel oder Verbindungsfehlern können zusätzliche bzw. unvollständige Kopien in der Ablage bleiben; Quellen werden erst nach erfolgreicher Verifikation entfernt.

„Wiederherstellen“: Den Sitzungsordner mit `Dubbie-Protokoll.json` auswählen. Die ursprünglichen Quellordner müssen als Quellen hinzugefügt und erreichbar sein. Wiederherstellung überschreibt keine vorhandenen Originalpfade, prüft die Kopie und behält die Ablagekopie. Auch nach einem Abbruch zwischen Quellentfernung und abschließendem Protokolleintrag kann eine verifizierte Ablagekopie wiederhergestellt werden. Das Protokoll und die zugehörigen Ordner zusammen aufbewahren. Endgültiges Löschen der Ablage ist bewusst eine spätere manuelle Aktion im Finder.

## Grenzen

- Ähnlichkeit liefert Kandidaten, keinen Identitätsbeweis. Serienbilder, geänderte Tonspuren und abweichende Videoschnitte können ähnlich aussehen. Jede Gruppe muss geprüft werden.
- Stark beschnittene, gedrehte oder zeitlich versetzte Versionen können unerkannt bleiben. RAW- und Videoformate hängen von den verfügbaren macOS-Decodern und Dateitypen ab.
- Versteckte Dateien, Paketinhalte (beispielsweise Fotos-Mediatheken) und symbolische Links werden übersprungen. Nur frei zugängliche Mediendateien werden verarbeitet.
- Quellen und Ablage dürfen sich nicht überlappen. Überlappende Quellen werden nicht aufgenommen.
- Der erste Scan liest viele Daten, insbesondere über Netzwerkfreigaben. Ein metrischer Suchindex reduziert visuelle Paarvergleiche; exakte Kopien teilen ihre Medienanalyse. Scanresultate und Vorschaubilder liegen im Arbeitsspeicher; es gibt noch keinen persistenten Scanindex oder Fortsetzungsmodus. Sehr große Bestände am besten in Teilmengen prüfen.
- Ordnerfreigaben werden als Security-Scoped Bookmarks gespeichert. Es werden keine Medien hochgeladen.
- Ein Dateisystem bietet keine gemeinsame Transaktion über ein NAS und ein lokales Laufwerk. Während einer Ablage sollten die beteiligten Dateien nicht parallel bearbeitet werden.

## Entwickeln und bauen

`Dubbie.xcodeproj` in Xcode öffnen, Scheme **Dubbie** wählen. Das Projekt verwendet Xcodes JSON-Projektformat (`project.xcproj`, Xcode 27). Die Ziel-App benötigt macOS 15; zum Bauen wird das hier verwendete Xcode 27.2 benötigt. Die Sandbox erlaubt nur vom Benutzer ausgewählte Ordner, deren gespeicherte Freigaben und ausgehende Netzwerkverbindungen für die Update-Prüfung. Eingebunden sind die Packages [AboutKit](https://github.com/dirkclemens/AboutKit) und [UpdateKit](https://github.com/dirkclemens/UpdateKit). `./build-release.zsh` baut die Release-Version und installiert sie nach `/Applications`.

Universal-Build ohne Distributionssignatur:

```sh
xcodebuild -project Dubbie.xcodeproj -scheme Dubbie \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath .DerivedData CODE_SIGNING_ALLOWED=NO \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO build
```

Für die Verteilung auf andere Macs sind eine passende Developer-ID-Signierung und Notarisierung erforderlich. Der lokale bereitgestellte Build ist ad hoc signiert.

## Prüfungen

```sh
./Scripts/check-core.sh
```

Die ausführbaren Integrationstests erzeugen temporäre Bilder und H.264-Videos. Sie prüfen rekursive Suche, Überspringen von Symlinks, exakte und visuelle Duplikate, Auflösungsempfehlung, manuelle Freigabe, verifizierte Ablage, Unterordnerzuordnung, bitgenaue Wiederherstellung und Schutz geänderter Quellen sowie überlappender Ablageziele. Zusätzliche Warteschlangentests prüfen Freigabe und automatisches Weitergehen, Suchfilter, Zurückstellen, Alle-behalten, Dateifokus und mehrstufiges Rückgängig. Temporäre Testdateien werden entfernt. Der Testprozess benötigt Zugriff auf lokale Vision- und Videodienste.

Universal-Build und Kernprüfungen wurden unter der installierten macOS-Version ausgeführt. Die Laufzeit auf macOS 15, ein echter Intel-Mac sowie reale SMB/NFS-Unterbrechungen wurden noch nicht separat getestet.

## Lizenz

[PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0), siehe [LICENSE](LICENSE). Für nichtkommerzielle Nutzung frei; kommerzielle Nutzung erfordert eine separate Lizenz des Autors.
