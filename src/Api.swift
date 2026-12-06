// Was der kleine Server beantwortet: das Fenster, die Spruchseite und ein paar Befehle.

import Cocoa

final class Api {
    private let daten: Daten
    private let wache: Wache
    private let web: URL

    init(daten: Daten, wache: Wache, web: URL) {
        self.daten = daten
        self.wache = wache
        self.web = web
    }

    func bearbeiten(_ a: Anfrage, _ fertig: @escaping (Antwort) -> Void) {
        // Befehle nur mit eigenem Kopf: fremde Internetseiten können ihn nicht mitschicken.
        if a.methode == "POST", a.kopf["x-zeitwache"] != "1" {
            return fertig(.fehler("Nicht erlaubt", status: 403))
        }
        switch (a.methode, a.pfad) {
        case ("GET", "/"):
            fertig(datei("verwalten.html"))
        case ("GET", "/stopp"):
            fertig(stoppSeite(a))
        case ("GET", "/stopp.css"), ("GET", "/stopp.js"), ("GET", "/symbol.png"):
            fertig(datei(String(a.pfad.dropFirst())))
        case ("GET", "/api/seiten"):
            fertig(.codable(Stand(seiten: daten.seiten, ohneErlaubnis: wache.ohneErlaubnis)))
        case ("POST", "/api/seiten"):
            guard let neu = try? JSONDecoder().decode(Liste.self, from: a.koerper).seiten,
                  neu.allSatisfy(gueltig) else { return fertig(.fehler("Liste ungültig")) }
            daten.seitenSetzen(neu)
            fertig(.json(["ok": true]))
        case ("GET", "/api/spruch"):
            fertig(.json(["text": daten.naechsterSpruch()]))
        case ("POST", "/api/tabzu"):
            let k = (try? JSONSerialization.jsonObject(with: a.koerper) as? [String: Any])?["k"] as? String ?? ""
            wache.tabSchliessen(k) { ok in fertig(.json(["ok": ok])) }
        case ("POST", "/api/erlaubnis"):
            DispatchQueue.main.async {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            fertig(.json(["ok": true]))
        default:
            fertig(.text("Nicht gefunden", status: 404))
        }
    }

    private struct Liste: Codable { let seiten: [Seite] }
    private struct Stand: Codable { let seiten: [Seite]; let ohneErlaubnis: [String] }

    private func gueltig(_ s: Seite) -> Bool {
        !s.titel.isEmpty && s.titel.count <= 80 && !s.domains.isEmpty && s.domains.allSatisfy { d in
            let host = String(d.split(separator: "/").first ?? "")
            return d.range(of: "^[a-z0-9-]+(\\.[a-z0-9-]+)+(/[a-z0-9._~-]+)*$", options: .regularExpression) != nil
                && host != "127.0.0.1" && !host.hasSuffix("localhost")
        }
    }

    // Spruch, Überschrift und Zähler kommen gleich fertig in die Seite, ganz ohne Warten.
    private func stoppSeite(_ a: Anfrage) -> Antwort {
        guard var html = try? String(contentsOf: web.appendingPathComponent("stopp.html"), encoding: .utf8) else {
            return .text("Spruchseite fehlt", status: 404)
        }
        let vorschau = a.query["vorschau"] != nil
        let seite = a.query["seite"] ?? ""
        let oben = vorschau ? "Vorschau: So sieht eine gesperrte Seite aus"
            : seite.isEmpty ? "Diese Seite ist gesperrt" : seite + " ist gesperrt"
        var zaehler = ""
        if !vorschau {
            let n = daten.gestoppt()
            zaehler = n == 1 ? "Heute zum ersten Mal hier gestoppt." : "Heute zum \(n). Mal hier gestoppt."
        }
        html = html.replacingOccurrences(of: "{{SPRUCH}}", with: maskieren(daten.naechsterSpruch()))
            .replacingOccurrences(of: "{{OBEN}}", with: maskieren(oben))
            .replacingOccurrences(of: "{{TITEL}}", with: maskieren(seite.isEmpty ? "Zeitwache" : "Gesperrt: " + seite))
            .replacingOccurrences(of: "{{ZAEHLER}}", with: zaehler)
        return Antwort(typ: "text/html; charset=utf-8", daten: Data(html.utf8))
    }

    private func datei(_ name: String) -> Antwort {
        guard let d = try? Data(contentsOf: web.appendingPathComponent(name)) else {
            return .text("Nicht gefunden", status: 404)
        }
        let typen = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8",
                     "js": "text/javascript; charset=utf-8", "png": "image/png"]
        return Antwort(typ: typen[(name as NSString).pathExtension] ?? "application/octet-stream", daten: d)
    }

    private func maskieren(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
