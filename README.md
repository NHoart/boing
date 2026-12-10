# boing.

Zwei iPhones, ein großer blauer Punkt. Tippen, der Punkt sinkt ein – und auf
dem anderen iPhone ploppt „Huhu 👋🏼“ auf.

Native SwiftUI-App für iPhone (iOS 17+) mit WidgetKit-Widget.

## Was drin ist

- **Dein Name.** Beim ersten Start fragt die App, wie du heißt; ändern lässt
  er sich jederzeit über das Zahnrad in den Einstellungen. Das andere iPhone
  zeigt ihn in jeder Mitteilung – „boing von Noah“ statt „boing von iPhone“.
- **Der Punkt.** Großer blauer Punkt in der Mitte. Beim Drücken sinkt er ein,
  beim Loslassen federt er zurück, mit Ripple und Haptik.
- **Nachricht über WLAN.** Bonjour (`_boing._tcp`) findet das andere iPhone im
  selben WLAN, die Nachricht geht als JSON über TCP direkt von Gerät zu Gerät.
  Kein Server, kein Account, kein Internet nötig.
- **Ankommen bei geschlossener App.** Nachrichten werden auf der Platte
  zwischengespeichert und erst gelöscht, wenn das andere Gerät sie bestätigt
  hat. Tippst du, während das andere iPhone nicht erreichbar ist, wartet dein
  Huhu und wird beim nächsten Kontakt nachgeliefert. Kommt die Verbindung
  zustande, während die App im Hintergrund ist, zeigt iOS sofort eine
  Mitteilung. Für ganz geschlossene Apps fordert die App über
  `BGAppRefreshTask` kurze Hintergrundfenster an, in denen sie lauscht.
- **Antwort mit Zeit.** Tippst du auf eine boing-Mitteilung, öffnet sich die
  App und fragt „Wann boingst du?“. Zur Auswahl stehen 1, 5, 10, 15, 30 Minuten
  und eine Stunde, dazu eigene Minuten oder eine Uhrzeit. Die Antwort geht als
  boing zurück: „boing in 10 Minuten“ oder „boing bis 17:30“. Dieselbe Frage
  öffnet auch ein Tipp auf die Karte, die ein ankommendes boing zeigt. Ist die
  Zeit erreicht, erinnert eine lokale Mitteilung („boing jetzt!“) an den
  eigenen boing – auch wenn die App geschlossen ist. Die laufende Minute gilt
  als „jetzt“; eine Uhrzeit, die heute schon vorbei ist, gilt für morgen, und
  das Blatt sagt es vor dem Senden. Die Antwort an das andere iPhone lautet
  dann „boing bis morgen 09:00“. Auch beim allerersten Start geht der Tipp
  nicht verloren: erst der Name, dann die Frage.
- **Widget.** Kleines und mittleres Widget mit demselben Punkt. Ein Tipp
  schickt das Huhu direkt aus der Widget-Extension, ohne die App zu öffnen:
  Sie baut für ein paar Sekunden selbst eine Verbindung zum anderen iPhone
  auf. Ist gerade keins erreichbar, bleibt das Huhu in der gemeinsamen Outbox
  und geht raus, sobald App und Gerät wieder Kontakt haben.
- **Hell/Dunkel.** Alle Flächen folgen automatisch den Systemeinstellungen;
  nur der blaue Punkt behält seine Farbe.

## Starten

1. `boing.xcodeproj` in Xcode öffnen.
2. Ziel `boing` wählen und auf einem iPhone-Simulator starten.
3. Für echte Geräte: unter *Signing & Capabilities* das eigene Team wählen.
   Die App Group `group.com.noahsapps.Boing` muss für App **und** Widget-Extension
   freigeschaltet sein (beide Targets nutzen dieselbe Entitlements-Datei).
   Ist die Bundle-ID `com.noahsapps.Boing` bei deinem Team schon vergeben, ändere sie
   in beiden Targets und passe die App Group an.
4. Beim ersten Start nach Mitteilungen und lokalem Netzwerk fragen lassen.

## Zwei Geräte testen

- Beide Geräte im selben WLAN, App auf beiden geöffnet.
- Alternativ zwei Simulatoren gleichzeitig starten – sie teilen sich das Netz
  des Macs.
- Der Punkt oben rechts zeigt „Suche Gerät“ bzw. den Namen des anderen Geräts.

## Wie die Übertragung funktioniert

```
iPhone A                         iPhone B
  NWListener  ── Bonjour ──▶  NWBrowser
  NWBrowser   ◀─ Bonjour ──  NWListener
       └──── TCP, JSON pro Zeile ────┘
             hello → boing → ack
```

Jedes Gerät wirbt mit `boing-<id>` als `_boing._tcp`-Dienst und sucht
gleichzeitig nach dem anderen. Boings liegen in einer Outbox, bis ein `ack`
zurückkommt; beim Verbindungsaufbau wird die Outbox erneut geschickt. Doppelte
Nachrichten werden über die Nachrichten-ID verworfen.

## Tests

`boingUITests` startet die App im Simulator und prüft die Kernversprechen:

```bash
xcodebuild test -project boing.xcodeproj -scheme boing \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

- **Der Punkt.** Der Test tippt den blauen Punkt, sieht den gedrückten Zustand
  (per Screenshot-Vergleich: der Punkt ist sichtbar eingesunken), prüft den
  wartenden Status und stellt sicher, dass ein echter TCP-Peer das
  „Huhu 👋🏼“ aus der Outbox bekommt.
- **Mitteilung.** Der Test schickt die App in den Hintergrund, liefert über
  Bonjour/TCP ein Boing und prüft, dass die Mitteilung als Banner (sonst in der
  Mitteilungszentrale) erscheint – mit dem für diesen Lauf eindeutigen Absender.
- **Antwort.** Ein Tipp auf diese Mitteilung holt die App nach vorn und öffnet
  „Wann boingst du?“. Ein Tipp auf „10 min“ muss beim Test-Gerät als
  „boing in 10 Minuten“ ankommen. Derselbe Ablauf wird mit geschlossener App
  geprüft: iOS startet sie kalt, und die Antwort geht trotzdem raus.
- **Erinnerung.** Nach der Antwort „1 min“ kommt eine Minute später die lokale
  Mitteilung „boing jetzt!“ – ohne dass die App offen ist. Dasselbe prüft ein
  Test für eine gewählte Uhrzeit: Die Mitteilung muss in dieser Minute kommen.
  Ein weiterer Test prüft, dass eine Antwort für morgen als „boing bis morgen
  09:00“ beim anderen Gerät ankommt.

Damit ein UI-Test den Druck sehen kann, hält die App mit dem Startargument
`-boing-capture-press` den gedrückten Zustand kurz sichtbar. Das Argument wirkt
nur in Debug-Builds; eine normale App verhält sich unverändert.

## Grenzen von iOS (wichtig)

iOS erlaubt keiner App, dauerhaft im Hintergrund zu lauschen. Deshalb gilt:

- App auf beiden Geräten offen → sofortige Zustellung.
- App im Hintergrund → Zustellung für kurze Zeit, danach als Mitteilung.
- App vom Nutzer weggewischt (Force-Quit) → **keine** Zustellung, bis die App
  wieder geöffnet wird; dann kommt die zwischengespeicherte Nachricht an.
- Ganz ohne laufende App hilft nur ein Push-Server (APNs). Der ist hier bewusst
  nicht eingebaut, weil die Nachricht über WLAN laufen soll.

Das Widget sendet nur, es lauscht nicht dauerhaft. Es nutzt die
„Lokales Netzwerk“-Freigabe der App: Ist die noch nie erteilt worden, kann das
Widget keinen Dialog zeigen – der Tipp wartet dann, bis die App einmal geöffnet
wurde. Sofort raus geht ein Widget-Huhu außerdem nur, wenn das andere iPhone
gerade erreichbar ist (App offen oder noch im Hintergrundfenster); sonst wird es
beim nächsten Kontakt nachgeliefert.

Für die Hintergrundfenster muss `UIBackgroundModes → fetch` gesetzt sein (ist
es) und iOS entscheidet selbst, wann es sie gibt.
