// Die Wache schaut alle 0,4 Sekunden in die offenen Browser.
// Ist dort eine gesperrte Seite offen, kommt in diesem Tab stattdessen die Spruchseite.
// Gesteuert wird über AppleScript; beim ersten Mal fragt der Mac deshalb um Erlaubnis.

import Cocoa

final class Wache {
    struct Browser { let name: String; let appID: String }
    struct Tab { let fenster: Int; let nummer: Int; let url: String }

    var browser = [
        Browser(name: "Safari", appID: "com.apple.Safari"),
        Browser(name: "Chrome", appID: "com.google.Chrome"),
        Browser(name: "Brave", appID: "com.brave.Browser"),
        Browser(name: "Edge", appID: "com.microsoft.edgemac"),
    ]
    private let daten: Daten
    private let stoppAdresse: String
    private let queue = DispatchQueue(label: "zeitwache.wache")
    private var timer: DispatchSourceTimer?
    private var leser: [String: NSAppleScript] = [:]
    private var letzterFehler: [String: Int] = [:]
    private var umgeleitet: [String: Date] = [:]   // Tab + Adresse, damit ein Tab nicht doppelt umgeleitet wird
    private var ohneErlaubnisIDs: Set<String> = []
    private let schloss = NSLock()

    init(daten: Daten, stoppAdresse: String) {
        self.daten = daten
        self.stoppAdresse = stoppAdresse
    }

    func starten() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.3, repeating: .milliseconds(400), leeway: .milliseconds(60))
        t.setEventHandler { [weak self] in self?.runde() }
        t.resume()
        timer = t
    }

    /// Browser, die Zeitwache nicht steuern darf (der Mac hat Nein gesagt).
    var ohneErlaubnis: [String] {
        schloss.lock(); defer { schloss.unlock() }
        return browser.filter { ohneErlaubnisIDs.contains($0.appID) }.map(\.name)
    }

    // "youtube.com" sperrt die ganze Seite, "youtube.com/shorts" nur diesen Bereich.
    static func gesperrt(_ adresse: URL, _ seiten: [Seite]) -> Seite? {
        guard let host = adresse.host?.lowercased() else { return nil }
        let pfad = adresse.path.lowercased()
        return seiten.first { s in
            s.domains.contains { eintrag in
                let teile = eintrag.split(separator: "/", maxSplits: 1).map(String.init)
                guard host == teile[0] || host.hasSuffix("." + teile[0]) else { return false }
                guard teile.count > 1 else { return true }
                let bereich = "/" + teile[1]
                return pfad == bereich || pfad.hasPrefix(bereich + "/")
            }
        }
    }

    private func runde() {
        let seiten = daten.seiten
        guard !seiten.isEmpty else { return }
        let jetzt = Date()
        umgeleitet = umgeleitet.filter { jetzt.timeIntervalSince($0.value) < 3 }
        for b in browser where laeuft(b) {
            for tab in tabs(b) {
                guard let adresse = URL(string: tab.url), let s = Self.gesperrt(adresse, seiten) else { continue }
                // Bis die Spruchseite geladen ist, zeigt der Browser noch die alte Adresse.
                let merker = "\(b.appID) \(tab.fenster) \(tab.nummer) \(tab.url)"
                if umgeleitet[merker] != nil { continue }
                umgeleitet[merker] = jetzt
                let ziel = stoppAdresse + "?seite=" + urlTeil(s.titel) + "&k=" + String(UUID().uuidString.prefix(8))
                ausfuehren(b, "set URL of tab \(tab.nummer) of window id \(tab.fenster) to \"\(ziel)\"")
            }
        }
    }

    /// Schließt den Tab, in dem die Spruchseite mit diesem Schlüssel steht.
    func tabSchliessen(_ k: String, fertig: @escaping (Bool) -> Void) {
        queue.async {
            for b in self.browser where self.laeuft(b) {
                let alle = self.tabs(b)
                let treffer = alle.first { t in
                    URLComponents(string: t.url)?.queryItems?.first { $0.name == "k" }?.value == k
                }
                if let t = treffer {
                    // Letzter Tab: ganzes Fenster zu, sonst bleibt in Safari ein unsichtbares leeres Fenster.
                    let einziger = alle.filter { $0.fenster == t.fenster }.count == 1
                    fertig(self.ausfuehren(b, einziger ? "close window id \(t.fenster)"
                                                       : "close tab \(t.nummer) of window id \(t.fenster)"))
                    return
                }
            }
            fertig(false)
        }
    }

    private func laeuft(_ b: Browser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: b.appID).isEmpty
    }

    // Eine Zeile pro Tab: "Fenster-ID Tab-Nummer Adresse".
    private static func leseSkript(_ appID: String) -> String {
        """
        if application id "\(appID)" is running then
            with timeout of 3 seconds
                tell application id "\(appID)"
                    set ausgabe to ""
                    set ids to (get id of every window)
                    repeat with wRef in ids
                        set wid to contents of wRef
                        try
                            set urls to URL of every tab of window id wid
                            repeat with i from 1 to count of urls
                                set u to item i of urls
                                if u is not missing value then set ausgabe to ausgabe & wid & " " & i & " " & u & linefeed
                            end repeat
                        end try
                    end repeat
                    return ausgabe
                end tell
            end timeout
        end if
        return ""
        """
    }

    private func tabs(_ b: Browser) -> [Tab] {
        let skript: NSAppleScript
        if let s = leser[b.appID] {
            skript = s
        } else {
            guard let s = NSAppleScript(source: Self.leseSkript(b.appID)) else { return [] }
            leser[b.appID] = s
            skript = s
        }
        var fehler: NSDictionary?
        let ergebnis = skript.executeAndReturnError(&fehler)
        fehlerMerken(b, fehler)
        guard fehler == nil, let text = ergebnis.stringValue else { return [] }
        return text.split(separator: "\n").compactMap { zeile in
            let teile = zeile.split(separator: " ", maxSplits: 2)
            guard teile.count == 3, let f = Int(teile[0]), let n = Int(teile[1]) else { return nil }
            return Tab(fenster: f, nummer: n, url: String(teile[2]))
        }
    }

    @discardableResult
    private func ausfuehren(_ b: Browser, _ befehl: String) -> Bool {
        let quelle = """
        if application id "\(b.appID)" is running then
            with timeout of 3 seconds
                tell application id "\(b.appID)" to \(befehl)
            end timeout
        end if
        """
        var fehler: NSDictionary?
        NSAppleScript(source: quelle)?.executeAndReturnError(&fehler)
        fehlerMerken(b, fehler)
        return fehler == nil
    }

    // -1743: der Mac erlaubt die Steuerung nicht. Andere Fehler nur einmal ins Protokoll.
    private func fehlerMerken(_ b: Browser, _ fehler: NSDictionary?) {
        let nummer = fehler?[NSAppleScript.errorNumber] as? Int ?? 0
        schloss.lock()
        if nummer == -1743 || nummer == -1744 { ohneErlaubnisIDs.insert(b.appID) }
        else if nummer == 0 { ohneErlaubnisIDs.remove(b.appID) }
        schloss.unlock()
        if nummer != 0, letzterFehler[b.appID] != nummer {
            NSLog("Zeitwache \(b.name): \(fehler?[NSAppleScript.errorMessage] ?? "") (\(nummer))")
        }
        letzterFehler[b.appID] = nummer
    }

    private func urlTeil(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }
}
