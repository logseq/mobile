# Entwurf: Lokaler Modus ohne Konto in Deltos

Status: Freigegeben (in Umsetzung auf Branch `local-mode`)  
Datum: 2026-12-15  
Basis: `deltos` (`main`, geforkt von `logseq/mobile` bei `6bc8506f`)

## Ziel und Leitplanken

Deltos soll ohne Logseq-Konto vollständig lokal starten und arbeiten – Graphen lokal anlegen, Blöcke und Seiten bearbeiten, Anhänge lokal ablegen, App-Neustarts überdauern und dabei keinerlei Netzwerkaufrufe auslösen.

Festgelegte Rahmenbedingungen:

1. **Direkter lokaler Start, Server-Code bleibt erhalten:** Die Logseq-Anmeldung (Cognito, `api.logseq.io`) wird ausgeblendet, aber nicht gelöscht. Ein späterer selbst gehosteter Sync-Server (`logseq/logseq` `deps/db-sync`) mit eigener Anmeldung (Passkeys) soll sauber andocken können.
2. **Vollständig offline für lokale Graphen:** Anlegen, Bearbeiten, Suchen, Anhänge und Neustarts ohne Netzwerkkontakt.
3. **Vorbereitung für den Git-Spiegel:** Ein nachfolgender Markdown-Spiegel nach `Android/data/rocks.pkb.deltos/files/…` braucht einen stabilen, eindeutigen Zeitpunkt »Änderung endgültig« im OCaml-Kern.
4. **Minimaler Upstream-Drift und Einfachheit:** Keine parallelen Speicher-, Schema- oder Sync-Schichten; unabhängige Belange (Graph-Herkunft, lokale Persistenz, Auth-UI) getrennt halten (`AGENTS.md`).

---

## Überblick über das Gesamtkonzept

```
Start (Android)
  └─ initialAuthenticationCode() = 5 ("localOnly")
       ├─ kein Cognito-Restore, kein Catalog-Polling, kein WebSocket, keine Pending-Sync-Pump
       ├─ CoreBootstrap öffnet logseq.sqlite (lädt "logseq/graph-catalog/v1" + "deltos/local-graphs/v1")
       └─ selectedGraphId vorhanden → openGraph → Graph_runtime (commit_locally = true)
          selectedGraphId leer      → Graph-Picker direkt (ohne Anmeldebildschirm)

Neuer Graph (lokal)
  └─ SubmitCreateGraph → AndroidGraphLifecycle ("create-graph")
       ├─ AndroidGraphLocalStorage.prepare(graphsDir, graphId, name)
       ├─ RPC createLocalGraph → Graph_bootstrap.database ~remote:false
       │    → Graph_store (begin_import / append_rows / activate) → graph.sqlite
       │    → Sync_checkpoint (applied-server-t = 0) → sync.checkpoint
       │    → Eintrag in "deltos/local-graphs/v1" (origin = Local)
       └─ openGraph(graphId) → bootstrapGraph (kind = "ready", syncAllowed = false)

Schreibvorgang (Outliner, Composer, Properties, Flashcards, Assets, Today-Journal)
  └─ Graph_runtime.stage (commit_locally = true)
       ├─ Kompiliert Intent + Templates im Speicher (identisch zu Remote)
       ├─ Ds.apply_report runtime.conn → schreibt KVS-Knoten direkt in graph.sqlite
       ├─ Keine Einträge in logseq_pending_ops / logseq_pending_txs / semantic_queue
       ├─ Suchindex + Read-Caches + Task-Agenda aktualisiert
       └─ on_authoritative_commit Hook (Andockpunkt für künftigen Git-Spiegel)
```

---

## (a) Lokales Anlegen eines Graphen

### Gewählter Ansatz

Ein neuer RPC-Befehl `createLocalGraph` im OCaml-Kern nutzt die bereits vorhandene kanonische Graph-Erzeugung aus `Graph_bootstrap.database` und persistiert den Graphen atomar über `Graph_store` und `Sync_checkpoint`, ohne Netzwerkaufruf.

Ablauf im Detail:

1. **Verzeichnis & UUID (Android-Host):** In `AndroidGraphLifecycle.execute` (`"create-graph"`) wird im lokalen Modus (kein angemeldeter Sync-Server bzw. lokale Graph-Erstellung gewählt) statt `createSyncGraph` ein neuer Pfad ausgeführt:
   - Erzeugt eine kanonische UUID (`UUID.randomUUID().toString()`, gültig als `Datascript.Uuid`).
   - Bereitet das Graph-Verzeichnis über `AndroidGraphLocalStorage.prepare(File(state.graphsDirectory), graphId, name)` vor (`filesDir/graphs/<sanitized-name>-<uuid>/`).
   - Ruft `dispatch("createLocalGraph", { graphId, name, activePath, checkpointPath })` auf. Bei Fehler vor Aktivierung wird ein neu angelegtes leeres Verzeichnis aufgeräumt.
   - Öffnet den neuen Graphen wie beim Sync-Pfad über `openGraph(graphId)` (ruft `selectGraph`, `bootstrapGraph`, `persistSelectedGraphId`). `bootstrapGraph` erkennt vorhandene `graph.sqlite` + `sync.checkpoint` und liefert direkt `kind = "ready"` mit `syncAllowed = false`.
2. **Graph-Bootstrap & atomare Persistenz (OCaml-Kern):**
   - `Graph_bootstrap.graph_metadata` und `Graph_bootstrap.database` erhalten einen optionalen Parameter `?(remote = true)`: für lokale Graphen wird `kv "logseq.kv/graph-remote?" (Ds.Bool false)` gesetzt (`e2ee = false`). Das nutzt direkt den bereits im Logseq-Schema definierten Schlüssel (`dev_sync.ml:1355`). `logseq.kv/local-graph-uuid` wird durch `Graph_bootstrap.database` weiterhin über `fresh_local_graph_uuid ()` erzeugt; `logseq.kv/graph-uuid` trägt `graph_id`.
   - `Mobile_graph.create_local_graph` validiert `graph_id` (`Ref_text.is_uuid`), `name` (nicht leer), prüft, dass `active_path` noch nicht existiert, baut `db` über `Graph_bootstrap.database ~remote:false graph_id false (fun s -> Ok s)` und schreibt atomar:
     1. `Graph_store.begin_import active_path` (`graph.sqlite.import`)
     2. `Graph_bootstrap.snapshot_rows db` → `Graph_store.append_rows active_path rows` (erzeugt inkl. Root-Index-Metadaten ein vollständig `db-sync`- und Logseq-Desktop-kompatibles KVS-Layout)
     3. `Graph_store.activate active_path` (`Unix.rename`)
     4. `Sync_checkpoint.save_checkpoint_atomic checkpoint_path (Sync_checkpoint.create graph_id Graph_bootstrap.schema_version 0)`
     Bei Fehler räumt `cleanup_staging` die `.import`-Datei auf.
   - `Rpc_session` (`"createLocalGraph"`) trägt den Graphen als `origin = Api.Local`, `ready = true`, `e2ee = false`, `schema_version = Some Graph_bootstrap.schema_version` in den lokalen Katalog ein, setzt `config.graph_id` / `config.graph_name` und liefert `snapshot_visible session` zurück.
3. **E2EE-Schalter im Erstell-Dialog:** Im lokalen Modus blendet `View_graphs.graph_create_sheet` den E2EE-Toggle und die E2EE-Passwortfelder aus; `SubmitCreateGraph` übergibt im Modus `localOnly` `is_encrypted = false`. (Logseq-E2EE dient der serverseitigen Verschlüsselung über Benutzer-Schlüsselpaare; lokal greift die Geräteverschlüsselung von Android.)
4. **Mitgefundener Upstream-Bug in `LogseqRuntime.kt`:** In `LogseqRuntime.kt:764-771` fehlen `"open-graph"`, `"unlock-graph"` und `"create-graph"` in `mainThreadEffectKinds`, weshalb `hasOpenGraph = true` (`LogseqRuntime.kt:929-941`) beim ersten Anlegen oder Öffnen eines Graphen nach frischem Start nie erreicht wird (Folge: `SharedAsset`, `resumeAudioRecording`, `requestTaskReminderRefresh` und `journalDayJob` glauben bis zum Neustart, kein Graph sei offen). Der Post-Success-Block für Graph-Öffnungen muss in `executeEffect` greifen.

### Betroffene Dateien und Funktionen

- `shared/src/logseq/core/graph_bootstrap.ml` / `.mli`: `graph_metadata`, `database` (optionales `?(remote = true)`).
- `shared/src/logseq/core/mobile_payload.ml` / `.mli`: `create_local_graph_request`, `decode_create_local`.
- `shared/src/logseq/core/mobile_graph.ml` / `.mli`: `create_local_graph`.
- `shared/src/logseq/core/session_types.ml` / `.mli`, `mobile_session.ml`: Host-Callback `create_local_graph`.
- `shared/src/logseq/core/rpc_session.ml`: neuer `dispatch`-Zweig `"createLocalGraph"`.
- `shared/src/logseq/view_graphs.ml`, `model.ml`: `graph_create_sheet`, `SubmitCreateGraph` (E2EE im lokalen Modus ausblenden/deaktivieren, Texte ohne Cloud-Bezug).
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/AndroidGraphLifecycle.kt`: `"create-graph"`-Zweig für lokale Erstellung.
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/LogseqRuntime.kt`: `hasOpenGraph = true` nach erfolgreichem `"create-graph"` / `"open-graph"` / `"unlock-graph"` in `executeEffect` sicherstellen.

### Verworfene Alternativen

- **Über `Graph_bootstrap.prepare` eine temporäre Snapshot-Datei schreiben und über `importSnapshot` einlesen:** Unnötige doppelte Serialisierung/Deserialisierung inklusive temporärer Datei, obwohl `Graph_bootstrap.snapshot_rows` + `Graph_store` denselben atomaren Staging-Pfad direkt im Speicher bedienen.
- **Verzeichnispfade im OCaml-Kern berechnen statt per `AndroidGraphLocalStorage.prepare`:** Würde die Ordner-Sanitierung (`<Name>-<id>`) zwischen Plattform und Kern duplizieren und vom bestehenden Muster von `openGraph`/`importSnapshot` abweichen.
- **`createSyncGraph` im lokalen Modus umbiegen:** Vermischt Server- und Lokal-Semantik und erhöht Konfliktrisiko bei Upstream-Änderungen an `Rpc_ops.create_sync_graph`.

---

## (b) Lokales Bestätigen offener Änderungen

### Gewählter Ansatz

Alle Schreibpfade im OCaml-Kern – Outliner-Edits, Composer (`send`, `sendTask`, `sendTagged`), Kindblöcke, Properties, Flashcards, Favoriten, Seitenlöschung, PDF-Annotationen, Task-Reminder, `ensure_today_journal` und `addAsset` – laufen bereits durch genau eine Stelle: `Graph_runtime.stage` (`graph_runtime.ml:703-799`).

Für lokal-only Graphen committet `Graph_runtime.stage` die fertig kompilierte DataScript-Transaktion direkt in die autoritative Verbindung `runtime.conn` (`graph.sqlite`), statt sie in `logseq_pending_ops` / `logseq_pending_txs` einzureihen:

1. **Erkennung beim Öffnen:** `Mobile_graph.open_paths` (`mobile_graph.ml:246-303`) liest nach `Store.restore_conn active_path` das bestehende KV-Attribut `logseq.kv/graph-remote?` aus `Ds.conn_db conn` (Standard `true`, falls abwesend – vollständig rückwärtskompatibel mit Upstream-Graphen und Test-Fixtures). Ist es `false`, übergibt `open_paths` `commit_locally = true` in `Graph_runtime.runtime_options`.
2. **Direkter Commit in `Graph_runtime.stage`:**
   - Die Validierung (`Ops.normalize_operation`), Kompilierung (`Projection.compile ~updated_at:now`), der Multi-Pass-Template-Ablauf (`apply_templates`) und das optionale `Created_by` bleiben unverändert und laufen im Speicher auf `display_db_from_server before` – schlägt ein Schritt fehl, bleibt `graph.sqlite` unberührt.
   - Wenn `runtime.commit_locally = true`:
     - Keine Transit-Serialisierung (`Journal_sync.capture_report` entfällt), kein Schreiben in `logseq_pending_ops`, `logseq_pending_txs` oder `logseq_local_properties` (lokale UI-Properties wie Tabellensortierung landen direkt in `runtime.conn`).
     - Wenn `report.tx_data <> []`: atomarer Commit via `Ds.apply_report runtime.conn { report with Ds.db_before = Ds.conn_db runtime.conn }` (persistiert die geänderten KVS-Knoten und Root `addr = 0` in einer SQLite-Transaktion in `graph.sqlite`, abgefangen in `try … with`, sodass bei I/O-Fehlern kein inkonsistenter In-Memory-Zustand entsteht).
     - `runtime.state.snapshot` wird auf `{ db = display_db_from_server (Ds.conn_db runtime.conn); server_t; statuses = [] }` gesetzt.
     - **Wichtiges Detail (`graph_runtime.ml:782`):** Der bestehende Check `if projected == report.db_after` prüft physische Gleichheit und wäre nach `display_db_from_server` `false`. Im lokalen Commit-Zweig wird `Journal_task_dates.refresh_local_edit` daher explizit aufgerufen.
     - `preserve_journal_selection`, `refresh_search_affected` (berechnet `Graph_sqlite.search_source_version` nach dem KVS-Commit aus `kvs` `addr IN (0, 1)` – der Suchindex bleibt dadurch über Neustarts frisch!) und `refresh_split_page_cache` laufen unverändert weiter.
3. **Cursor (`applied_server_t`) bleibt bei `0`:**
   - `sync.checkpoint` behält `applied-server-t = 0` und wird beim Tippen nicht jedes Mal neu ge-`fsync`t (schont Latenz bei schnellen Enter-/Autosave-Folgen gemäß `PERFORMANCE.md`).
   - Multi-Operations-Schleifen innerhalb eines RPC-Aufrufs (`dispatch_outliner_event` `rpc_session.ml:979-1007`, `enqueue_capture` `pending_pump.ml:315-327`, `addAsset` mit Tags `rpc_session.ml:3341-3342`) erzeugen mehrere Operationen mit demselben `base_t = 0`; sie laufen ohne `stale server cursor`-Fehler durch.
   - Die lokale Revisionsnummer existiert bereits nativ im DataScript-Root als monoton steigendes `db.max_tx` (persistiert in `kvs` `addr = 0`).
4. **Sauberer Abgleich von `semantic_queue` und `addAsset`:**
   - In `Pending_pump.enqueue_semantic` (`pending_pump.ml:278-294`): bei `Session_outliner.selected_graph_is_local_only session` wird die Operation nach `stage` **nicht** an `session.state.semantic_queue` angehängt → `hasPendingSemanticOperations` bleibt `false`.
   - In `Rpc_session` (`"addAsset"`, `rpc_session.ml:3297-3362`): die Datei wurde bereits lokal nach `graphs/<Name>-<id>/Assets/` kopiert (`import_asset_file`), die Asset-Datoms wurden durch `stage` direkt in `graph.sqlite` committet. Bei `selected_graph_is_local_only` ruft `"addAsset"` anschließend `reconcile_authoritative_blocks session` auf, damit der Eintrag in `projection.sqlite` von `"pending"` auf `"synced"` wechselt (bei Erhalt von `local_path`).
   - In `Rpc_session.graph_asset` (`rpc_session.ml:1433-1467`): fehlt bei einem lokalen Graphen eine Asset-Datei auf der Platte, wird ein Fehler statt eines HTTP-Download-Requests gegen `api.logseq.io` zurückgegeben.
5. **Andockpunkt für den künftigen Git-Spiegel (»Änderung endgültig«):**
   - `Graph_runtime.runtime_options` erhält einen optionalen Callback:
     ```ocaml
     on_authoritative_commit : (before:Datascript.db -> after:Datascript.db -> Datascript.datom list -> unit) option
     ```
     (bzw. in `Mobile_graph` gebunden mit `graph_id` und Graph-Pfad).
   - Bei lokalen Graphen feuert er unmittelbar nach erfolgreichem `Ds.apply_report` in `Graph_runtime.stage`.
   - Bei künftigen Sync-Graphen kann derselbe Hook an einer einzigen zweiten Stelle – nach `Journal_sync.apply` + `Checkpoint.save_checkpoint_atomic` in `Mobile_graph.apply_sync_event` (`mobile_graph.ml:338-349`) – feuern.
   - Der Git-Spiegel bekommt damit eine einheitliche, persistierte Quelle (`after`, `after.max_tx`, betroffene Datoms/Seiten-UUIDs), ohne je auf `logseq_pending_ops` angewiesen zu sein.

### Betroffene Dateien und Funktionen

- `shared/src/logseq/core/graph_runtime.ml` / `.mli`: `runtime_options` (`commit_locally`, `on_authoritative_commit`), `graph_runtime`, `stage`.
- `shared/src/logseq/core/mobile_graph.ml` / `.mli`: `open_paths` (liest `logseq.kv/graph-remote?` → `commit_locally`), optionales Weiterreichen von `on_authoritative_commit` auch aus `apply_sync_event`.
- `shared/src/logseq/core/session_outliner.ml` / `.mli`: `selected_graph_is_local_only`.
- `shared/src/logseq/core/pending_pump.ml`: `enqueue_semantic` (keine `semantic_queue` für lokale Graphen), `begin_pending_sync` (Guard auf `not (selected_graph_is_local_only session)`).
- `shared/src/logseq/core/rpc_session.ml`: `"addAsset"` (`reconcile_authoritative_blocks`), `graph_asset` (kein HTTP-Fallback für lokale Graphen), `begin_sync_transport` (Guard für lokale Graphen).

### Verworfene Alternativen

- **Synthetisches `pull/ok`-Journal erzeugen und durch `Mobile_graph.apply_sync_event` schleusen:** Erzeugt unnötige Transit-Hin-und-Her-Serialisierung, falsche `applied_server_t`-Werte und ein `fsync` auf `sync.checkpoint` pro Edit, ohne fachlichen Gewinn.
- **Änderungen dauerhaft in `logseq_pending_ops` liegen lassen:** Lässt die Pending-Queue unbegrenzt wachsen, verlangsamt jeden Neustart durch komplettes Replay, blockiert einen sauberen »Änderung endgültig«-Zeitpunkt für den Git-Spiegel und markiert alle Blöcke dauerhaft als unbestätigt.
- **Separate `local_graph_runtime.ml` neben `graph_runtime.ml`:** Dupliziert Template-Ausführung, Read-Caches, Suchindex-Pflege und Task-Agenda-Updates und vervielfacht Merge-Konflikte mit Upstream.

---

## (c) Kennzeichnung lokaler Graphen im Katalog

### Gewählter Ansatz

Die Herkunft eines Graphen (`Local` vs. `Remote`) wird im Katalog explizit modelliert, und lokale Graphen werden in `filesDir/logseq.sqlite` unter einem **eigenen Schlüssel** gespeichert, getrennt vom rohen Server-Katalog:

1. **Explizite Herkunft im Typmodell:**
   - `Api.graph_origin = Local | Remote` als Feld `origin : graph_origin` in `Api.api_graph` (`api.ml` / `.mli`). `Api.graph_of_json` liest optional `"graph-origin": "local"` → `Local` und fällt bei Fehlen (alle `db-sync`-Antworten) auf `Remote` zurück.
   - `Rpc_encode.graph_json` (`rpc_encode.ml:172-184`) ergänzt `("origin", `String (match graph.origin with Api.Local -> "local" | Api.Remote -> "remote"))`.
   - `Model.graph` (`model.ml:101-107`) und `Response_snapshot.graph` (`response_snapshot.ml:84-93`) übernehmen `is_local_only : bool` (aus `origin = "local"`, Standard `false`).
2. **Getrennte Speicherung in `filesDir/logseq.sqlite`:**
   - `"logseq/graph-catalog/v1"` (`mobile_session.ml:18`) bleibt **unverändert** der rohe `GET /graphs`-Server-Katalog.
   - Neuer Schlüssel `"deltos/local-graphs/v1"` in derselben `logseq.sqlite` (über `Sqlite.store_string` / `Sqlite.restore_string`) speichert ein JSON-Objekt `{"graphs": [...]}` im kompatiblen `Api.graph_of_json`-Format mit `"graph-origin": "local"`.
   - Beim Start (`Session_types.create_session`), nach `discover_graphs` / `completeGraphCatalog` und in `Mobile_session.shortcut_graphs` werden beide Listen zusammengeführt (`merge_graph_catalogs ~local ~remote`, nach `id` dedupliziert; falls ein lokal angelegter Graph später auf einen Sync-Server migriert wird und dort unter derselben UUID erscheint, gewinnt der Server-Eintrag).
3. **Sync-Sperre unabhängig vom Login-Status (Server-Andockpunkt):**
   - `Rpc_session` (`"bootstrapGraph"`, `rpc_session.ml:2638`): `sync_allowed` prüft zusätzlich `not (selected_graph_is_local_only session)` und liefert `graphOrigin` im Snapshot.
   - `CoreGraphSyncEligibility` (`AndroidGraphEventsSync.kt:28-60`): wertet `isLocalOnly` / `graphOrigin` aus, sodass reguläre Snapshots mit `"isGraphUnlocked": true` `syncAllowed` für lokale Graphen **niemals** auf `true` setzen (entscheidend, sobald später ein selbst gehosteter Sync-Server angemeldet ist und lokale neben synchronisierten Graphen koexistieren).
   - `AndroidBackgroundSync.syncStoredGraph` prüft ebenfalls, dass der ausgewählte Graph nicht rein lokal ist.
4. **Löschen eines lokalen Graphen:**
   - Bei `DeleteLocalGraphEffect`: Nach `closeGraph` und `platform.deleteLocalGraph(graphId)` (löscht `filesDir/graphs/<Name>-<id>/`) entfernt ein kleiner Core-RPC `"removeLocalGraph"` den Eintrag aus `"deltos/local-graphs/v1"` und `available_graphs` (für Server-Graphen ist er ein No-Op, ihr Server-Eintrag bleibt wie im Upstream erhalten).
   - `View_graphs.graph_delete_dialog` (`view_graphs.ml:295-305`) unterscheidet den Warnhinweis anhand `graph.is_local_only` (kein falscher Text »Cloud copies are not deleted« bei rein lokalen Graphen).

### Betroffene Dateien und Funktionen

- `shared/src/logseq/core/api.ml` / `.mli`: `type graph_origin`, `api_graph.origin`, `graph_of_json`, Hilfsfunktion `graph_to_catalog_json`.
- `shared/src/logseq/core/mobile_session.ml`: `local_graphs_catalog_address = "deltos/local-graphs/v1"`, `load_local_graphs` / `save_local_graphs`, Erweiterung von `shortcut_graphs`.
- `shared/src/logseq/core/session_types.ml` / `.mli`: Host-Callbacks `load_local_graphs`, `save_local_graphs`, `local_graphs` in `session_state` oder Merge beim Laden/Speichern.
- `shared/src/logseq/core/rpc_encode.ml`, `rpc_session.ml`: `graph_json`, Merge in `discover_graphs` / `completeGraphCatalog`, `"removeLocalGraph"`, `syncAllowed` in `"bootstrapGraph"`, `selectedGraphOrigin` im Snapshot.
- `shared/src/logseq/model.ml`, `response_snapshot.ml`, `view_graphs.ml`: `Model.graph.is_local_only`, Lösch-Warntext.
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/AndroidGraphEventsSync.kt`: `CoreGraphSyncEligibility`.
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/LogseqRuntime.kt`: Aufruf von `"removeLocalGraph"` nach `delete-local-graph`.

### Verworfene Alternativen

- **Lokale Graphen direkt in den Blob `"logseq/graph-catalog/v1"` mischen:** Jeder spätere `GET /graphs`-Refresh gegen den selbst gehosteten Sync-Server würde lokale Einträge überschreiben oder komplexe Read-Modify-Write-Merges auf fremdem Server-JSON erzwingen.
- **Lokale Graphen nur über Dateisystem-Scan (`filesDir/graphs/`) statt im Katalog führen:** Bricht `selectGraph`, `shortcutGraphs`, Deep Links (`graph_deep_link`) und verliert den echten Anzeigenamen (Ordnernamen sind sanitisiert).
- **Herkunft ausschließlich in `sync.checkpoint` ablegen:** Katalogansicht, Graph-Picker, Löschdialog und `CoreGraphSyncEligibility` brauchen die Herkunft, bevor `graph.sqlite` geöffnet wird.

---

## (d) Ausblenden der Anmeldung

### Gewählter Ansatz

Statt die Cognito-Logik zu entfernen oder `authentication_state = "signedOut"` umzudeuten (was zahlreiche Upstream-OCaml-Tests brechen würde), wird ein expliziter Authentifizierungszustand `"localOnly"` (Code `5`) eingeführt, den der Android-Host beim Start setzt.

1. **Neuer Auth-Zustand `"localOnly"` (Code `5`):**
   - `Model.valid_authentication_state_` (`model.ml:1651-1653`) akzeptiert `"localOnly"`.
   - `Native_bridge.initial_authentication_state` (`native_bridge.ml:646-652`) bildet `5 -> "localOnly"` ab.
   - `AndroidPlatformEffects.initialAuthenticationCode()` (`AndroidPlatformEffects.kt:179-183`) liefert `5` zurück, solange ein zentrales Flag (z. B. `ENABLE_CLOUD_AUTH = false`) aus ist. Sobald später der selbst gehostete Sync-Server mit Passkeys angebunden wird, schaltet genau diese Stelle (oder die Server-Konfiguration) zurück auf die normalen Auth-Zustände.
   - Alle bestehenden Upstream-OCaml-Tests nutzen weiterhin Code `1` (`"signedOut"`) / `3` (`"signedIn"`) und testen den erhaltenen Server-Code unverändert mit.
2. **UI-Ausblendungen in `shared/src/logseq/view_*.ml` (gesteuert über `View_base.local_only_mode_ current`):**
   - **Anmeldebildschirm (`view_base.ml:736-741`):** `authentication_required_` prüft nur `"signedOut"` und `"signingIn"` → für `"localOnly"` automatisch `false`, daher startet die App auch bei `local_graph_ids = []` direkt im Graph-Picker statt im Login-Screen.
   - **Graph-Picker & Graphs-Screen (`view_graphs.ml`, `view_base.ml:1191-1246`):**
     - `local_graphs`, `remote_graphs`, `shared_graphs`, `picker_graphs` behandeln `"localOnly"` wie `"signedOut"` (zeigen nur lokale Graphen).
     - `graph_picker_overflow_menu` (`view_graphs.ml:368-374`) blendet »Sign in« automatisch aus (prüft `= "signedOut"`).
     - »Refresh«-Buttons (`button.graphs.refresh`) und Cloud-Texte (»Select a Logseq graph to download and sync…«, »No sync graphs yet«) werden bei `local_only_mode_` ausgeblendet bzw. lokal formuliert.
   - **Settings (`view_settings.ml:561-692`):**
     - Bei `local_only_mode_` werden ausgeblendet: Abschnitt »Account«, Abschnitt »Sync server« (URL-Feld mit `https://api.logseq.io`), Server-Push-Schalter (Comments/Reactions – lokale »Automatic task reminders« bleiben sichtbar!), »Community« (Logseq-Links), »Request account deletion«, »Privacy Policy« (Logseqs Datenschutzerklärung gilt nicht für Deltos) und »Sign Out«.
     - **Wichtige Korrektur (`view_settings.ml:690`):** »Sign Out« prüfte bisher `not (authentication_required_ current)`, was bei `"localOnly"` fälschlich `true` wäre – umstellen auf `current.authentication_state = "signedIn"`.
   - **Header-Sync-Indikator & Overflow-Menü (`view_screens.ml:704-751`):**
     - Bei `local_only_mode_` oder `selected_graph_local_only_` werden der Status-Punkt (`header_sync_visible`) und der Sync-Menüeintrag im Journal-Overflow-Menü ausgeblendet (kein grauer »Not connected«-Indikator, kein versehentliches `Model.SignIn`).
3. **Sicherstellung »null Netzwerkaufrufe« und Offline-Funktion auf Android:**
   - `LogseqRuntime.kt`: `hasStoredSession` ist `false` (`5 != 3`) → `restoreAndroidAuthentication` kontaktiert Cognito nicht; `shouldPollGraphCatalog` ist `false`; `graphSyncEligibility.canSync` ist `false`.
   - `Rpc_session` (`"prepareGraphCatalog"` `rpc_session.ml:2762-2767`, `"refresh"` `rpc_session.ml:2746-2761`): bei leerem `token` keinen HTTP-Request gegen `base_url` erzeugen, sondern direkt `graph_catalog_snapshot` / `snapshot_visible` zurückgeben.
   - `LogseqRuntime.kt:252`: `isRestoringInitialGraph` von `hasStoredSession && storage.selectedGraphId in storage.localGraphIds` auf `storage.selectedGraphId.isNotEmpty() && storage.selectedGraphId in storage.localGraphIds` ändern, damit lokale Graphen beim Kaltstart ohne Graph-Picker-Flackern wiederhergestellt werden.
   - `AndroidBackgroundSync.kt:139-140` (`restoreStoredWidgetGraph`) und `LogseqRuntime.kt:1099` (`TaskReminder`): Guard auf `hasStoredSession()` / `hasAuthenticatedSession` für lokale Graphen entfernen, damit Widgets und Task-Reminder auch ohne Konto funktionieren.
   - `LogseqApplication.kt:13`: `AndroidBackgroundSync.schedule(this)` optional im `localOnly`-Modus überspringen (zusätzlich zum bestehenden `Skipped`-Fast-Path in `syncStoredGraph`, der bereits ohne Netzwerkkontakt endet).

### Betroffene Dateien und Funktionen

- `shared/src/logseq/model.ml`: `valid_authentication_state_`, `SubmitCreateGraph`.
- `shared/src/logseq/native_bridge.ml`: `initial_authentication_state` (Code `5 -> "localOnly"`).
- `shared/src/logseq/view_base.ml`: `local_only_mode_`, `selected_graph_local_only_`, `local_graphs` / `remote_graphs` / `shared_graphs` / `picker_graphs`.
- `shared/src/logseq/view_graphs.ml`: `graph_create_sheet`, `graphs_screen`, `graph_picker_screen`, `kotlin_graph_picker_empty_state`, `graph_delete_dialog`.
- `shared/src/logseq/view_settings.ml`: `settings_kotlin_screen` (Ausblenden von Account/Sync-Server/Push/Sign-Out), Fix Zeile `690`.
- `shared/src/logseq/view_screens.ml`: `header_sync_visible`, `journal_overflow_menu`.
- `shared/src/logseq/core/rpc_session.ml`: `"prepareGraphCatalog"`, `"refresh"` (kein HTTP-Request ohne Token).
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/AndroidPlatformEffects.kt`: `initialAuthenticationCode`.
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/LogseqRuntime.kt`: `isRestoringInitialGraph`, `TaskReminder`.
- `android/app/src/main/kotlin/com/logseq/logseq/runtime/AndroidBackgroundSync.kt`: `restoreStoredWidgetGraph`, `syncStoredGraph`.
- `android/app/src/main/kotlin/com/logseq/logseq/LogseqApplication.kt`: optionales Überspringen von `AndroidBackgroundSync.schedule`.

### Verworfene Alternativen

- **`authentication_screen_visible_` einfach auf `false` hartkodieren:** Bricht über 20 bestehende Upstream-OCaml-Auth-Tests (`app_test.ml`, `drive/auth/*.drive`) und verliert die klare Trennung zwischen »abgemeldet bei aktivem Sync-Server« und »reiner Lokalmodus«.
- **Cognito-Klassen und `Auth_flow` aus dem Repo löschen:** Widerspricht Produktentscheidung 1 und erzeugt massive Merge-Konflikte bei jedem Upstream-Merge.
- **Lokal einen Fake-`"signedIn"`-Zustand simulieren:** Löst überall Sync-Pumps, Catalog-Polling, WebSocket-Reconnects und Profil-/Account-UI aus, die dann alle einzeln abgefangen werden müssten.

---

## Schema- und Formatänderungen sowie Migrationsfolgen

| Artefakt | Änderung | Migrationsfolgen |
| --- | --- | --- |
| `filesDir/graphs/<Name>-<id>/graph.sqlite` | **Keine Schemaänderung.** Gleiche `kvs(addr, content, addresses)`-Tabelle, gleiches Logseq-Schema `65.33`. Einziger Wertunterschied für lokal angelegte Graphen: das bereits im Upstream-Schema vorhandene KV-Paar `logseq.kv/graph-remote?` wird auf `false` (statt `true`) gesetzt. `logseq_pending_ops` und `logseq_pending_txs` bleiben leer. | Keine Migration bestehender Datenbanken nötig. Fehlt `logseq.kv/graph-remote?` (z. B. ältere Test-Fixtures), gilt Default `true` (Remote). |
| `filesDir/graphs/<Name>-<id>/sync.checkpoint` | **Keine Formatänderung.** Bleibt Transit `format-version = 1` mit `graph-id`, `schema-version = "65.33"`, `applied-server-t = 0`. | Keine Migration. `AndroidGraphLocalStorage.localGraphIds` erkennt lokale Graphen unverändert. |
| `filesDir/logseq.sqlite` (Katalog) | **Additiver Schlüssel** `"deltos/local-graphs/v1"` neben dem unveränderten Upstream-Schlüssel `"logseq/graph-catalog/v1"`. Enthält JSON `{"graphs": [{"graph-id", "graph-name", "schema-version", "graph-e2ee?": false, "graph-ready-for-use?": true, "graph-origin": "local"}]}`. | Keine Migration bestehender Kataloge nötig; bei fehlendem Schlüssel liefert `restore_string` `None` (`[]`). Bestehende Server-Kataloge bleiben kompatibel. |
| Internes RPC-/Snapshot-JSON | Additive Felder `origin` (`"local" \| "remote"`) pro Eintrag in `graphs` sowie optional `selectedGraphOrigin` im Snapshot. | Rückwärtskompatibel: fehlendes `origin` wird als `"remote"` dekodiert. |
| Spätere Migration lokal → selbst gehosteter Sync-Server | Beim späteren »Mit Sync-Server verbinden« eines lokalen Graphen: Initial-Upload des bestehenden Graphen (oder Snapshot-Upload mit `logseq.kv/graph-remote?` → `true`), Entfernen aus `"deltos/local-graphs/v1"`, Server liefert ihn fortan über `"logseq/graph-catalog/v1"` mit echtem `applied_server_t`. | Kein Datenformat-Bruch; alle Entity-UUIDs und Datoms bleiben unverändert gültig. |

---

## Risiken für Upstream-Merges

| Bereich / Datei | Risiko | Begründung & Gegenmaßnahme |
| --- | --- | --- |
| `shared/src/logseq/core/graph_runtime.ml` (`stage`) | **Mittel** | `stage` ist ein zentraler Upstream-Hotspot (Outliner-Performance, Templates, Search-Index). **Gegenmaßnahme:** Den lokalen Commit-Zweig als kleine Hilfsfunktion `commit_local_report` herausziehen und in `stage` nur einen kurzen `if runtime.commit_locally then … else …`-Branch an der Persistenzstelle (Zeile 770) setzen. |
| `shared/src/logseq/view_graphs.ml`, `view_settings.ml`, `view_screens.ml` | **Mittel** | UI-Dateien ändern sich im Upstream häufig. **Gegenmaßnahme:** Alle Sichtbarkeitsentscheidungen hinter wenige Prädikate in `View_base` (`local_only_mode_`, `selected_graph_local_only_`) bündeln; keine bestehenden Blöcke umschreiben, sondern nur gezielt mit `if_ ~test:(Signal.map (fun m -> not (View_base.local_only_mode_ m)) …)` kapseln. |
| `shared/src/logseq/core/api.ml` / `model.ml` (`api_graph`, `Model.graph`) | **Niedrig–Mittel** | Zusätzliches Record-Feld in `api_graph` und `Model.graph` kann bei Upstream-Neubau von Literalen in Tests zu Kompilierfehlern führen (sofort vom OCaml-Typchecker gefunden, trivial auflösbar). |
| `shared/src/logseq/core/rpc_session.ml` | **Niedrig** | Große Datei mit vielen `dispatch`-Zweigen, aber neue Zweige (`"createLocalGraph"`, `"removeLocalGraph"`) und einzeilige Guards (`"prepareGraphCatalog"`, `"refresh"`, `"bootstrapGraph"`, `"addAsset"`) sind lokal begrenzt. |
| `android/…/runtime/LogseqRuntime.kt`, `AndroidGraphLifecycle.kt` | **Niedrig–Mittel** | Überschaubare, klar abgegrenzte Stellen; der Fix für `hasOpenGraph = true` sollte klein und direkt an `executeEffect` bleiben. |
| `shared/native/dune_modules/*.sexp` | **Kein Risiko** | Es werden keine neuen OCaml-Module hinzugefügt; keine Änderungen an den Modullisten nötig. |

---

## Testplan

### 1. OCaml-Core- & LUI-Tests (`dune build @shared/native/runtest`)

Ausführung: `. ~/.local/share/agent-tools/sqlite-4ebc7fdcf459/env.sh && opam exec --switch=5.5.0 -- dune build @shared/native/runtest`

- **Bestehende 1503 Tests:** Müssen vollständig grün bleiben (insbesondere `authentication_test.ml`, `drive_auth_test.ml`, `app_test.ml`, `graph_runtime_test.ml`, `mobile_graph_test.ml`, `rpc_test.ml`).
- **Neue Unit-/Integrationstests:**
  - `graph_bootstrap_test.ml`: `database ~remote:false` setzt `logseq.kv/graph-remote? = false`, Schema `65.33` und Built-in-Klassen sind vollständig.
  - `mobile_graph_test.ml`:
    - `create_local_graph` erzeugt `graph.sqlite` + `sync.checkpoint` (`applied_server_t = 0`), lässt sich über `open_graph` öffnen, setzt `commit_locally = true`.
    - Lokales `stage` (Outliner-Block schreiben, Split, Property, Favorite, Delete, `ensure_today_journal`) schreibt direkt in `graph.sqlite`, lässt `Pending_ops.list` leer, feuert `on_authoritative_commit` mit `before`/`after`/`tx_data`, und überdauert Schließen + `open_graph` (Neustart-Simulation) inkl. frischer `search_source_version`.
    - Multi-Op-Sequenz (z. B. `enqueue_capture` mit neuem Journal + Block + Status oder `Save_title` mit neuem Tag) funktioniert ohne `stale server cursor`.
    - `create_local_graph` schlägt bei bestehendem `active_path` oder ungültiger UUID fehl und hinterlässt kein `.import`.
  - `mobile_session_test.ml` / `rpc_test.ml`:
    - `createLocalGraph` persistiert in `"deltos/local-graphs/v1"`, überlebt `open`-Neustart des Katalogs, bleibt nach simuliertem `completeGraphCatalog` (Server-Refresh) erhalten.
    - `removeLocalGraph` löscht nur lokale Katalogeinträge.
    - `bootstrapGraph` liefert für lokale Graphen `kind = "ready"` und `syncAllowed = false`, auch bei gesetztem `hasAccessToken = true`.
    - `prepareGraphCatalog` ohne Token und `graph_asset` bei fehlender lokaler Datei liefern keinen HTTP-Request.
    - `addAsset` auf lokalem Graphen markiert Block in `projection.sqlite` als `"synced"` und hält `hasPendingSemanticOperations = false`.
    - `shortcutGraphs` liefert lokale Graphen.
  - `app_test.ml` / neuer Drive-Test:
    - Start mit `authentication_code = 5` (`"localOnly"`) und `local_graph_ids = []`: `screen.authentication` ist abwesend, `screen.graph-picker` ist sichtbar, kein `button.sign-in`, kein `button.graphs.refresh`, kein `label.settings.account`, kein `label.settings.sync-server`, kein `button.sign-out`, kein `toggle.graph-encryption` im Erstell-Dialog.

### 2. Kotlin-JVM-Tests (Android)

Ausführung aus `android/`: `JAVA_HOME=$HOME/.local/share/agent-tools/jdks/temurin-21 ~/gits/GitHub/agent-config/tools/android-gradle --slot 2 :app:testDebugUnitTest`

- `AndroidGraphLifecycleTest.kt`:
  - `"create-graph"` im lokalen Modus ruft `createLocalGraph` (nicht `createSyncGraph`) auf, bereitet `AndroidGraphLocalStorage`-Verzeichnis vor, ruft anschließend `openGraph` ohne Snapshot-Download und persistiert `selectedGraphId`.
  - Fehler bei `createLocalGraph` räumt das neu angelegte Verzeichnis auf.
- `CoreBootstrapTest.kt`:
  - Kaltstart mit `accessToken = ""` und lokalem Graphen in `localGraphIds` öffnet den Graphen ohne Fehler und ohne Token.
- `AndroidGraphEventsSyncTest.kt`:
  - `CoreGraphSyncEligibility`: bei lokalem Graphen bleibt `canSync(true, true) == false`, auch nach einem Snapshot mit `"isGraphUnlocked": true`.
- `AndroidAuthenticationRestoreTest.kt` / neuer Test für `AndroidPlatformEffects`:
  - `initialAuthenticationCode()` liefert `5` im lokalen Modus; `restoreAndroidAuthentication(false, ...)` ruft den Auth-Provider nicht auf.

### 3. Gerätenachweis auf dem BOOX (nach Umsetzung)

1. App frisch installieren (bzw. App-Daten leeren: `adb shell pm clear rocks.pkb.deltos`) und **Flugmodus aktivieren** (oder WLAN/Mobilfunk aus, zusätzlich `logcat` auf Netzwerk-/OkHttp-/HTTP-Meldungen prüfen).
2. **Start prüfen:** Deltos startet ohne Anmeldebildschirm direkt im Graph-Picker; Settings zeigen keinen Account-/Sync-Server-/Sign-Out-Bereich.
3. **Graph anlegen:** Neuen Graphen (z. B. »Test lokal«) anlegen → öffnet unmittelbar das heutige Journal, kein E2EE-Dialog, kein Sync-Status-Indikator.
4. **Block schreiben:** Textblock erfassen (sowohl im Outliner als auch über den Composer) und kurz warten (Autosave). Optional auf Dateiebene per `adb` prüfen (bei Debug-Build via `run-as rocks.pkb.deltos`): `files/graphs/Test_lokal-<uuid>/graph.sqlite` + `sync.checkpoint` existieren, `logseq_pending_ops` hat 0 Zeilen.
5. **Hart beenden & neu starten:** `adb shell am force-stop rocks.pkb.deltos`, App erneut starten.
6. **Persistenz & kein Netzwerk prüfen:**
   - Der Graph »Test lokal« öffnet sich direkt ohne Graph-Picker-Flackern; beide geschriebenen Blöcke sind da und über die Suche findbar.
   - `adb logcat` (App-PID) und Deltos-Runtime-Log zeigen keinerlei Verbindungsversuche zu `api.logseq.io`, Cognito oder WebSockets (auch bei wieder eingeschaltetem WLAN!).
7. **Aufräumen/Löschen prüfen:** Zweiten lokalen Graphen anlegen und über »Delete local graph« entfernen → verschwindet aus der Liste und vom Dateisystem.

---

## Grober Aufwand pro Teil

| Teil | Umfang | Grober Aufwand |
| --- | --- | --- |
| **(c) Katalog-Herkunft & getrennter Speicher** | `Api.graph_origin`, `"deltos/local-graphs/v1"`, Merge, `removeLocalGraph`, `CoreGraphSyncEligibility` + Tests | 0,5–1 Tag |
| **(a) Lokales Anlegen** | `Graph_bootstrap ~remote:false`, `Mobile_graph.create_local_graph`, RPC `createLocalGraph`, `AndroidGraphLifecycle`, `LogseqRuntime`-Fix (`hasOpenGraph`) + Tests | 0,5–1 Tag |
| **(b) Lokales Bestätigen & Commit-Hook** | `Graph_runtime.stage` (`commit_locally` + `on_authoritative_commit`), `Pending_pump`/`addAsset`/`graph_asset`-Guards + Tests | 0,5–1 Tag |
| **(d) Ausblenden der Anmeldung & Offline-Politur** | Auth-Code `5` (`"localOnly"`), UI-Guards in `view_*.ml`, `prepareGraphCatalog`/`refresh`-Guards, Widget-/Reminder-Guards + Tests | 0,5–1 Tag |
| **Gesamtintegration, Debug-APK & BOOX-Nachweis** | Cross-Build `liblogseq_core.so`, APK bauen, End-to-End-Prüfung auf BOOX inkl. Log-Audit | 0,5 Tag |
| **Gesamt** | | **ca. 2,5–4,5 Tage** |

---

## Verbindliche Festlegungen aus der Freigabe

1. **Settings im lokalen Modus:** Neben »Account«, »Sync server«, Server-Push, »Request account deletion« und »Sign Out« werden auch »Community« (Logseq-Links) und »Privacy Policy« ausgeblendet.
2. **Katalog-Wiederherstellung beim Start:** Fehlt ein lokaler Graph in `"deltos/local-graphs/v1"`, liegt aber als Ordner mit `graph.sqlite` + `sync.checkpoint` und `logseq.kv/graph-remote? = false` unter `filesDir/graphs/`, nimmt der Startpfad ihn wieder in den lokalen Katalog auf (Name aus Graph-Metadaten oder Ordnername), abgesichert durch einen Test.
3. **KVS-Speicherbereinigung:** Ein OCaml-Test mit 100 lokalen Commits misst die `kvs`-Zeilenzahl vorher/nachher; wachsen verwaiste Knoten, wird eine periodische bzw. öffnungsbezogene Bereinigung analog `sync_session.ml:127` eingebaut (nicht bei jedem Edit, `PERFORMANCE.md` beachten).
4. **Upstream-Fehler getrennt beheben:** Der Bug in `LogseqRuntime.kt` (`mainThreadEffectKinds` / fehlender Post-Success-Pfad für `create-graph`, `open-graph`, `unlock-graph`) wird als eigener, sauber abgegrenzter Commit behoben.

### Offene Punkte nach der ersten Stufe

- **Lokale Graph-Erstellung bei später verbundenem Sync-Server:** Im ersten Schritt folgt der Erstellpfad dem `localOnly`-Modus; sobald der selbst gehostete Sync-Server dazukommt, erhält `graph_create_sheet` eine explizite Wahl »Lokal« vs. »Sync-Graph«.
- **iOS-Target:** `apple/` bleibt für Codes `1`/`3` rückwärtskompatibel; eine Umstellung des iOS-Hosts auf Code `5` ist nicht Teil dieser Android-Umsetzung.

## Nachträge nach den Reviews

- **Schreibfehler:** Scheitert der lokale Commit, wird die Verbindung aus `graph.sqlite` neu geladen; gelingt auch das nicht, lädt der nächste Commit sie vorher neu.
- **Speicherbereinigung:** Nicht im Eingabepfad. Sie läuft beim Beenden der App und 30 Sekunden nachdem die App in den Hintergrund gegangen ist (`maintainStorage`), nur wenn eine Kompaktierung verwaiste Knoten hinterlassen hat. Messung mit 3000 Blöcken: ein Lauf 83 ms auf der Desktop-CPU, 191 von 197 verwaisten Knoten nach 100 Änderungen entfernt.
- **Sync-Sperre:** Ein Graph gilt als lokal, wenn Katalog oder geöffnete Laufzeit es sagen. Lokale Graphen nehmen keine Sync-Ereignisse an und lassen sich nicht durch einen Server-Snapshot ersetzen.
- **Commit-Haken:** `on_authoritative_commit` bekommt die Graph-ID und feuert auch für Shortcut-Notizen in nicht geöffnete lokale Graphen. Fehler im Haken oder in der Folgearbeit (Suchindex, Agenda) gelten nicht als Commit-Fehler.
- **Speicherbereinigung, Randfälle:** Läuft gerade eine Neuindizierung der Suche, wartet die Bereinigung, weil die Neuindizierung noch einen älteren Indexstand liest. Jede Sitzung mit einem lokalen Graphen prüft einmal im Hintergrund auf verwaiste Knoten, damit Reste nach einem App-Abbruch oder Graphwechsel nicht liegen bleiben. Vor dem Löschen eines Graphen wird nicht mehr bereinigt.
