# Backups und lokale Versionsgeschichte

Deltos behält SQLite als maßgeblichen Datenbestand. Ein vollständiges Backup
enthält die Datenbank und Anhänge mit einem Manifest, Dateigrößen und SHA-256.
Der Transport erfolgt als unverschlüsselte ZIP-Datei. Restore erzeugt einen
separaten lokalen Graphen mit neuer Graph-ID und unveränderten Notiz-UUIDs.
Der bestehende Graph wird dabei nicht verändert.

Der abgeleitete Markdown-Spiegel folgt dem Logseq-Markdown-Mirror einschließlich
Properties, Status, Tags, Formatierung, Embeds, Dateinamen und Randfällen. Referenz
ist Upstream-Commit `7b80180ba1d07281ee27d7b22e689eeb4d8440dc` mit
`src/main/frontend/worker/markdown_mirror.cljs`,
`src/main/logseq/common/export/file.cljs` und den zugehörigen Upstream-Tests.
Die tatsächliche Implementierung hat bei Abweichungen Vorrang vor ADR 0016.

Android führt ein lokales Git-Repository für die abgeleiteten Dateien. Nach einer
Schreibpause von 60 Sekunden und beim Wechsel in den Hintergrund wird committet.
Der Commit-Autor heißt `Deltos <local@deltos.invalid>` für automatisch erzeugte
Notiz-Snapshots. Es werden keine Remotes eingerichtet oder Netzwerktransporte
aufgerufen. Der Spiegel ist einseitig und dient als lesbare Versionsgeschichte.
Vollständige Wiederherstellungen verwenden das ZIP-Backup.

## Android-Kompatibilität von Git

JGit `5.13.5.202508271544-r` ist die verwendete Java-8-Serviceversion mit den
Sicherheitskorrekturen vom August 2025 ([Upstream-Releasebeschreibung](https://projects.eclipse.org/projects/technology.jgit/releases/5.13.5)). Die Version verwendet die auf Android 12 verfügbaren Java-APIs; neuere JGit-Versionen
können unter anderem `InputStream.readNBytes` voraussetzen.
Server, XML-Manifeste, Checkout und Git-Transporte werden nicht aufgerufen.

Android stellt JMX nicht bereit. Deltos deaktiviert JGits JMX-Monitoring vor dem
ersten Repositoryzugriff und entfernt den unbenutzten Hook im Release.
Die R8-Regeln behandeln ausschließlich dessen fehlende Desktop-Typen. Ein
verpflichtender zusätzlicher DEX-Test für APK und AAB verweigert verbliebene
Management-Referenzen, auch Annotationen und reflektive Klassennamen. Er schlägt
auch bei fehlenden DEX-Dateien fehl. `scripts/test_android_git_runtime.py` prüft
diesen Test und läuft in CI. Andere R8-Fehler bleiben unverändert aktiv.

## Dateizugriffe und Latenz

Eingabe-Commits stellen ausschließlich geänderte Datoms für den Spiegel an.
Indexierung, Abhängigkeiten und Serialisierung laufen in fortsetzbaren Jobs mit
8 ms Arbeitsbudget. Das Budget garantiert Fortschritt auch bei langsamer Planung.
Atomare Dateizugriffe können länger dauern. Auf dem BOOX dauerte ein Flush mit
einem 4-MiB-Bild maximal 111 ms. Große Anhänge können entsprechend länger blockieren.
Git-Objekte, Index und Referenzen schreibt Android außerhalb des Core-Threads.
Auf Dateisystemen ohne Verzeichnis-fsync bleiben Stromausfallgarantien durch die
Plattform begrenzt; ein Prozessabbruch wird über SQLite und den erneuten Abgleich
des abgeleiteten Spiegels behandelt.

Nicht enthalten sind Verschlüsselung, ein lückenloses Transaktionsarchiv,
Git-Push oder ein Sync-Server. Server- und verschlüsselte Graphen werden von
diesen neuen Funktionen abgewiesen, solange Deltos ausschließlich lokal arbeitet.
