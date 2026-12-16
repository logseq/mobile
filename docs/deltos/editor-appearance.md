# Schriftgröße, Cursor und Einstellungen

Deltos speichert die Darstellung lokal pro Installation. Die Notizdaten und der
Markdown-Spiegel werden durch Darstellungsänderungen nicht verändert.

## Bedienung

Die Seitenleiste enthält das Zahnrad für die allgemeinen Einstellungen.
`Strg` + `,` öffnet dieselben Einstellungen direkt. Unter »Schrift und Cursor«
stehen Textgröße, Cursorform und Blinken zur Verfügung.

| Tastenkürzel | Wirkung |
| --- | --- |
| `Strg` + `+` oder `Strg` + `=` | Notiztext um zehn Prozentpunkte vergrößern |
| `Strg` + `−` | Notiztext um zehn Prozentpunkte verkleinern |
| `Strg` + `0` | Notiztext auf 100 Prozent zurücksetzen |
| `Strg` + `,` | Allgemeine Einstellungen öffnen |

Die Textgröße reicht von 70 bis 200 Prozent, zusätzlich zur Android-Systemschriftgröße.
Sie gilt für Notiztext, Überschriften, Code und Formeln in Leseansicht und Editor.
Die Seitenleiste und die übrigen Bedienelemente behalten ihre Größe. Die Auswahl
bleibt beim Ändern der Schriftgröße erhalten. Die Ziffernblock-Tasten werden
unterstützt. Ein deutsches `Strg` + `ß` wird nicht als Minus interpretiert.

Die Erkennung verwendet das Zeichenlayout des Android-Tastenereignisses. Bei
externen Tastaturen müssen das Android-Layout und eine etwaige Weiterleitung
durch die Eingabemethode dazu passen.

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
