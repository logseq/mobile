# Lokaler Modus ohne Konto

Deltos startet auf Android ohne Logseq-Konto. Graphen, Blöcke, Seiten und Anhänge
werden lokal gespeichert. SQLite bleibt maßgeblich; lokale Graphen verwenden das
Logseq-Datenmodell und lösen keine Synchronisation mit einem Server aus.

## Graphen und Katalog

`createLocalGraph` verwendet die kanonische Graph-Erzeugung des gemeinsamen
OCaml-Cores. Android legt ein Verzeichnis unter `filesDir/graphs/` mit neuer UUID
an. Der Core schreibt zunächst eine temporäre Datenbank und aktiviert sie nach
erfolgreichem Import atomar als `graph.sqlite`. Ein `sync.checkpoint` ergänzt die
Graph-Metadaten. Die Datenbank kennzeichnet den Graphen über
`logseq.kv/graph-remote? = false` als lokal.

Der lokale Katalog liegt unter `deltos/local-graphs/v1` in `logseq.sqlite`.
Er bleibt vom Server-Katalog `logseq/graph-catalog/v1` getrennt. Beim Start werden
beide Kataloge anhand der Graph-ID zusammengeführt. Ein bereits vorhandener
lokaler Graph mit Datenbank und Checkpoint kann aus seinem Verzeichnis wieder
in den lokalen Katalog aufgenommen werden.

Die Herkunft wird als `Local` beziehungsweise `Remote` im Core und als lokale
Graph-Kennzeichnung im View-Modell weitergegeben. Sie ist bereits verfügbar,
bevor die einzelne Graph-Datenbank geöffnet wird. Beim Entfernen eines lokalen
Graphen wird auch sein Eintrag im lokalen Katalog entfernt.

## Schreiben und Persistenz

Die Bearbeitung verwendet dieselben Intents und Transaktionen wie der
Server-Pfad. `Graph_runtime.stage` bestätigt sie bei `commit_locally = true`
direkt gegen die lokale DataScript-Verbindung und SQLite. Für diese Änderungen
entstehen keine wartenden Server-Operationen oder semantischen Sync-Aufträge.
Suchindex, Read-Caches und Agenda erhalten die bestätigten Änderungen.

Scheitert ein lokaler Schreibvorgang, wird die Verbindung aus `graph.sqlite`
neu geladen. Scheitert auch das Neuladen, muss die Verbindung vor einem weiteren
lokalen Commit wiederhergestellt werden.

Der Hook `on_authoritative_commit` erhält die Graph-ID und die bestätigten
Änderungen. Er gilt auch für Shortcut-Notizen in nicht geöffnete lokale Graphen.
Fehler in nachgelagerten Hooks, Suche oder Agenda werden von Fehlern der bereits
erfolgten Persistenz unterschieden. Der [Markdown-Spiegel und die lokale
Git-Historie](backup-history-design.md) verwenden diesen Hook.

## Speicherbereinigung

Die Bereinigung verwaister KVS-Knoten läuft außerhalb der laufenden Eingabe:
beim Schließen sowie nach einer Hintergrundphase von 30 Sekunden, wenn eine
Kompaktierung verwaiste Knoten hinterlassen hat. Jede Sitzung mit einem lokalen
Graphen prüft außerdem einmal im Hintergrund auf verbliebene Knoten. Dadurch
werden auch Reste nach einem Prozessabbruch oder Graphwechsel erfasst.

Eine laufende Neuindizierung der Suche verschiebt die Bereinigung, solange sie
noch den alten Indexstand benötigt. Vor dem Löschen eines Graphen wird keine
zusätzliche Bereinigung ausgeführt.

## Anmeldung und Sync-Sperre

Der Android-Host verwendet den eigenen Authentifizierungszustand `localOnly`
(Code 5). Die bestehenden Zustände für abgemeldete und angemeldete Server-Nutzer
bleiben erhalten. Die iOS-Anmeldung wird dadurch nicht auf lokalen Betrieb
umgestellt.

Im lokalen Modus sind Anmeldung, Server-Konfiguration, serverbezogene
Benachrichtigungen und Kontoaktionen ausgeblendet. Lokale Erinnerungen bleiben
verfügbar. Katalogabfragen, Cognito-Restore, WebSocket und die Verarbeitung
wartender Server-Operationen werden für lokale Graphen nicht gestartet.

Ein Graph gilt als lokal, wenn Katalog oder geöffnete Laufzeit ihn so
kennzeichnen. Diese Sperre gilt unabhängig vom Anmeldestatus: Lokale Graphen
nehmen keine Sync-Ereignisse an und werden nicht durch Server-Snapshots ersetzt.
Der vorhandene Server-Code bleibt für getrennte Remote-Graphen erhalten.
