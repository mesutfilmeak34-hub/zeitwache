# Zeitwache auf Windows

Zeitwache sperrt Seiten in **Chrome, Edge und Brave**. Statt der Seite kommt ein großer Spruch. Die Sprüche sind dieselben wie am Mac, Wort für Wort.

## Starten

Notiziyya startet Zeitwache so:

```
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<Programmordner>\windows\start.ps1"
```

Es öffnet sich ein kleines Fenster zum Verwalten (Edge im App-Fenster, sonst Chrome, sonst der normale Browser). Unten rechts bei der Uhr erscheint eine orange **Sanduhr**. Manchmal steckt sie hinter dem kleinen Pfeil.

Beim ersten Start trägt sich Zeitwache in den Autostart ein. Nach dem Anmelden läuft sie dann still mit, nur mit der Sanduhr.

## Was gleich ist wie am Mac

- Die Verwaltungsseite, die Spruchseite und alle Sprüche (Ordner `web` wird mitbenutzt).
- Ganze Seiten sperren oder nur einen Bereich, zum Beispiel nur YouTube Shorts.
- Alle Unterseiten sind mit gesperrt, also auch m.youtube.com.
- Neuer Spruch alle 12 Sekunden, Knopf „Neuer Spruch", Knopf „Tab schließen", Tageszähler.
- Kleiner Server nur für diesen Computer auf Port 6080.
- Fenster zu heißt nicht Zeitwache aus. Ganz aus: Rechtsklick auf die Sanduhr, dann **Zeitwache beenden**.
- Nichts geht ins Internet.

## Was anders ist

- **Safari gibt es auf Windows nicht.** Zeitwache passt auf Chrome, Edge und Brave auf. Firefox geht nicht.
- **Nur der Tab, der gerade vorne ist, wird geprüft.** Windows lässt nur die Adressleiste lesen, nicht die Tabs im Hintergrund. Sobald du einen gesperrten Tab nach vorne holst, kommt der Spruch.
- **Umleiten per Tastatur:** Zeitwache drückt kurz Strg+L, tippt die Adresse der Spruchseite ein und drückt Enter. Das passiert in einem Augenblick. „Tab schließen" drückt Strg+W.
- Tippst du gerade selbst in die Adressleiste, wartet Zeitwache, bis du fertig bist.
- Keine Erlaubnis-Frage wie am Mac. Der gelbe Erlaubnis-Hinweis erscheint auf Windows nie.
- Ein paar Sätze im „i" passen sich an Windows an (Sanduhr unten rechts statt in der Menüleiste).

## Wo was liegt

| Was | Wo |
|---|---|
| Gesperrte Seiten, Zähler | `%APPDATA%\Zeitwache\daten.json` |
| Sprüche (neue Sprüche hier unten anhängen, gelten sofort) | `%APPDATA%\Zeitwache\sprueche.txt` |
| Protokoll bei Problemen | `%LOCALAPPDATA%\Zeitwache\zeitwache.log` |
| Autostart | Registry `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, Eintrag „Zeitwache" |

Die Datei `sprueche.txt` bitte als UTF-8 speichern (der Editor von Windows macht das von selbst). Sonst werden Umlaute falsch angezeigt.

Zum Entfernen: Zeitwache beenden, den Autostart-Eintrag „Zeitwache" löschen (Einstellungen, Apps, Autostart) und die beiden Ordner oben löschen.

## Ungetestet

Diese Fassung wurde ohne Windows-Rechner geschrieben und **noch nie auf Windows gestartet**. Am ehesten hakt es hier:

1. **Übersetzen beim Start.** Der C#-Teil wird bei jedem Start von Windows selbst übersetzt (Add-Type). Klappt das nicht, kommt ein Hinweis und der genaue Fehler steht im Protokoll.
2. **Adressleiste finden.** Zeitwache sucht in Chrome und Edge das Eingabefeld der Adressleiste über die Windows-Bedienungshilfen (UI Automation). Ändern Chrome oder Edge ihren Aufbau, findet sie es vielleicht nicht oder nimmt ein anderes Feld.
3. **Tastendrücke.** Wechselt man genau in dem Moment das Fenster, landen die Tasten woanders. Zeitwache prüft vorher, ob der Browser noch vorne ist, ganz ausschließen lässt es sich nicht.
4. **Virenschutz.** Ein Skript, das Tasten drückt und beim Start Code übersetzt, kann einem Virenschutz verdächtig vorkommen.
5. **Tempo.** Wenn Chrome merkt, dass ein Programm die Bedienungshilfen nutzt, schaltet es diese für sich ein. Auf schwachen Rechnern kann Chrome dadurch etwas langsamer werden.
6. **Fenster zum Verwalten.** Edge im App-Modus kann beim allerersten Start erst seine Begrüßung zeigen.
7. **Kurzes schwarzes Fenster.** Beim Start blitzt eventuell kurz ein PowerShell-Fenster auf.

## Zum Ausprobieren

- `ZEITWACHE_TEST=1`: kein Autostart-Eintrag.
- `ZEITWACHE_OHNE_WACHE=1`: nur Fenster und Server, die Wache greift nicht in Browser ein.
- `ZEITWACHE_DATEN=<Ordner>`: eigener Datenordner zum Testen.
- Zum Testen nie echte Seiten sperren, die gerade jemand braucht.
