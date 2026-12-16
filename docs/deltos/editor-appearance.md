# Schriftgröße, Cursor und Einstellungen

Deltos speichert die Darstellung lokal pro Installation. Die Notizdaten und der
Markdown-Spiegel werden durch Darstellungsänderungen nicht verändert.

## Bedienung

Das Zahnrad in der Seitenleiste öffnet die allgemeinen Einstellungen. Unter
»Schrift und Cursor« lassen sich Notiztext, Oberfläche, Cursorform und Blinken
getrennt einstellen. Die gespeicherte Notizgröße bleibt bei einem Update erhalten.
Die Oberfläche startet bei 100 Prozent.

Für die folgenden Befehle funktionieren Strg und die Mac-Befehlstaste ⌘ (Meta)
gleichzeitig ohne Profilwechsel.

| Taste mit Strg oder ⌘ | Wirkung |
| --- | --- |
| `+` oder `=` | Oberfläche um zehn Prozentpunkte vergrößern |
| `−` | Oberfläche um zehn Prozentpunkte verkleinern |
| `0` | Oberfläche auf 100 Prozent zurücksetzen |
| `,` | Allgemeine Einstellungen öffnen |
| `F` | Im aktuellen Dokument suchen |
| `K` | Im Graphen suchen |
| `/` oder `?` | Tastenkürzel nachschlagen |

Der Zoom reicht von 80 bis 160 Prozent und umfasst Notizfläche, Seitenleiste,
Menüs und Dialoge. Die zusätzliche Notizgröße von 70 bis 200 Prozent betrifft
Notiztext, Überschriften, Code und Formeln. Die Android-Systemschriftgröße gilt
weiterhin. Auch die Ziffernblocktasten lassen sich zum Zoomen verwenden.

Die Dokumentensuche öffnet sich oben rechts über der Notiz. Wenn sie einen
Treffer verdecken würde, weicht das Suchfenster nach unten aus. Die Suche
berücksichtigt die aufgeklappten Blöcke der aktuellen
Ansicht, auch außerhalb des Bildschirms. Eingabe und Umschalt+Eingabe springen
zum nächsten oder vorherigen Treffer. Esc schließt die Suche.

Deltos wertet die von Android übermittelten Tasten und Zeichen aus. Bei einer
abweichenden Android-Belegung kann Plektra die Kürzel nach dem gewählten
Tastaturlayout übersetzen. Wer in Plektra zusätzlich Mac-Kurzbefehle aktiviert
hat, kann Deltos als App mit nativer Mac-Unterstützung auswählen. Android kann
Meta-Kürzel schon vor der Weitergabe an die App abfangen. In diesem Fall
kann der optionale Command-Tastenfilter in Plektra die unterstützten Kürzel
an das aktive Textfeld weiterleiten. Dafür ist eine gesonderte Freigabe in den
Android-Bedienungshilfen erforderlich. Strg funktioniert unabhängig davon.

Registrierte Einstellungsziele sind `logseq://settings/general` und
`logseq://settings/editor`. Das Zahnrad und der Host-Einstieg verwenden gemeinsam
`Model.OpenSettings`. Der Editor-Link öffnet den Dialog unmittelbar; Zurück führt
in die allgemeinen Einstellungen. Zusätzliche Queryparameter, Fragmente und
abweichende Authority-Bestandteile werden für diese Einstellungslinks abgewiesen.

## Einstellungen und Seitenleiste

Die allgemeinen Einstellungen verwenden auf Android einen deckenden nativen
Dialog ohne Ziehpille. Auf Tablets nutzt er bis zu 920 dp Breite und ordnet
die Abschnitte bei ausreichender Innenbreite in zwei Spalten an. Auf schmalen
Displays stehen die Abschnitte und die Fußzeilenaktionen untereinander. Die
Dialoge für Schrift und Cursor sowie Sicherungen verwenden denselben ruhigen
Rahmen; die Cursorwahl wechselt zwischen vier Spalten und einem 2×2-Raster.

Ab 600 dp Fensterbreite erhält die geöffnete Seitenleiste links ihren eigenen
Platz. Eine Notizauswahl zeigt den Inhalt rechts und lässt die Navigation offen.
Menüknopf, Zurück und die Schließgeste klappen die Navigation zu. Auf schmaleren
Displays öffnet ein deckendes Overlay, das sich bei Notizauswahl schließt.
Die Entscheidung verwendet die volle Fensterbreite, auch wenn der Notizbereich
durch die Navigation schmaler wird. Die Seitenleiste hat im hellen Modus einen
vollständig weißen Hintergrund ohne Blur oder durchscheinenden Text.

## Cursor auf E-Paper

Beim Schreiben scrollt Deltos die aktuelle Zeile über die Werkzeugleiste.
Auch in Blöcken, die höher als der Bildschirm sind, folgt die Ansicht der
Cursorzeile. Manuelles Scrollen bleibt möglich.

Zur Wahl stehen schmaler Strich, kräftiger Strich, Unterstrich und Block. Alle vier
Formen bleiben Einfügecursoren. Der Block zeichnet eine schwache Füllung mit klarer
Kontur, sodass das Zeichen darunter lesbar bleibt. Standard ist ein kräftiger,
nicht blinkender Strich. Blinken wird unabhängig davon gespeichert.

Compose behält Textzustand, Auswahl, IME, Accessibility und automatisches
Nachscrollen. Der unsichtbare native Cursor bleibt für diese Scrollfunktion
aktiv; seine Blinkfunktion ist deaktiviert. Deltos zeichnet ausschließlich die
gewählte Form anhand des aktuellen Textlayouts und der tatsächlichen Scrollposition.
Ohne Fokus, bei einer Textauswahl und bei deaktiviertem Eingabefeld wird sie nicht
gezeichnet. Bei ausgeschaltetem Blinken läuft kein Blinktimer.

## Outliner mit Tastatur und Touch

Die Pfeiltasten bewegen den Cursor im Text und wechseln an den Rändern zum
benachbarten editierbaren Block. Umschalt+↑ oder Umschalt+↓ wählt am oberen
oder unteren Zeilenrand zuerst den aktuellen Block aus. Weitere Tastendrücke
erweitern die Auswahl oder verkleinern sie in Gegenrichtung. Bilder und
eingebettete Blöcke innerhalb des Bereichs gehören zur Auswahl.

Esc wechselt aus dem Text zur Blockauswahl. Bei ausgewählten Blöcken öffnet
← den Textanfang, → oder Eingabe das Textende. Strg+↑ und Strg+↓ klappen
Unterblöcke ein und aus. Alt+Umschalt+↑/↓ oder ⌘+Umschalt+↑/↓ verschieben
Blöcke. Strg+Pos1/Ende und ⌘+↑/↓ springen zum Dokumentanfang oder -ende.

Tab rückt normale Listenblöcke ein, Shift-Tab rückt sie aus. In Codeblöcken bleibt
Tab eine Texteingabe. Bei geöffneter Vervollständigung bestätigt Tab den Vorschlag
wie Enter; Shift-Tab verändert dort die Blockstruktur nicht. Strg-, Alt- und
Meta-Tab bleiben für native Tastenkombinationen verfügbar.

Ein kurzer Tipp auf die freie Notizfläche oberhalb einer Blockliste öffnet den
ersten Block am Anfang. Unterhalb öffnet er den letzten Block am Textende. Das
gilt für einzeln geöffnete Notizen und die Journalansicht. Ein vorhandener leerer
Block wird verwendet; der Tipp erzeugt keinen zusätzlichen Block. Das bewusste
Hinzufügen über den Aufzählungspunkt bleibt verfügbar.

Scrollbewegungen, lange Berührungen, Links, Auswahl und vorhandene Bedienelemente
behalten ihre eigenen Gesten. Verknüpfte Referenzen und Eigenschaften werden
nicht als freie Schreibfläche behandelt. Die Zuordnung verwendet die Block-IDs
des Inhalts und die tatsächlich angezeigten Blockgrenzen; eine virtualisierte
Zeile am Bildschirmrand wird dadurch nicht zum Ende der Notiz.
