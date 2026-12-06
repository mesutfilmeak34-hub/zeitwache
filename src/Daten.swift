// Liste der gesperrten Seiten, welche Sprüche schon dran waren und der Tageszähler.
// Gespeichert in ~/Library/Application Support/Zeitwache/daten.json.

import Foundation

struct Seite: Codable {
    var id: String
    var titel: String
    var domains: [String]
}

private struct Gespeichert: Codable {
    var seiten: [Seite] = []
    var gesehen: [Int] = []
    var stoppTag = ""
    var stoppAnzahl = 0
}

final class Daten {
    private var stand = Gespeichert()
    private let datei: URL
    private let spruchDatei: URL
    private var sprueche: [String] = []
    private var spruchStand: Date?
    private let schloss = NSLock()

    // Die Sprüche liegen neben daten.json, damit neue ohne Neubau der App dazukommen können.
    // Beim allerersten Start kommt die Liste aus der App.
    init(ordner: URL, standardSprueche: URL) {
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        datei = ordner.appendingPathComponent("daten.json")
        spruchDatei = ordner.appendingPathComponent("sprueche.txt")
        if let d = try? Data(contentsOf: datei), let s = try? JSONDecoder().decode(Gespeichert.self, from: d) {
            stand = s
        }
        if !FileManager.default.fileExists(atPath: spruchDatei.path) {
            try? FileManager.default.copyItem(at: standardSprueche, to: spruchDatei)
        }
        spruecheLaden()
    }

    // Liest die Datei neu, sobald sie sich geändert hat. Neue Sprüche gelten so sofort.
    private func spruecheLaden() {
        let geaendert = (try? FileManager.default.attributesOfItem(atPath: spruchDatei.path))?[.modificationDate] as? Date
        guard sprueche.isEmpty || geaendert != spruchStand else { return }
        spruchStand = geaendert
        let text = (try? String(contentsOf: spruchDatei, encoding: .utf8)) ?? ""
        let liste = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        sprueche = liste.isEmpty ? ["Deine Zeit ist zu wertvoll für endloses Scrollen."] : liste
    }

    var seiten: [Seite] {
        schloss.lock(); defer { schloss.unlock() }
        return stand.seiten
    }

    func seitenSetzen(_ neu: [Seite]) {
        schloss.lock(); defer { schloss.unlock() }
        stand.seiten = neu
        sichern()
    }

    // Zufällig, aber erst wenn alle einmal dran waren, geht es von vorne los.
    func naechsterSpruch() -> String {
        schloss.lock(); defer { schloss.unlock() }
        spruecheLaden()
        let alle = Array(sprueche.indices)
        var offen = alle.filter { !stand.gesehen.contains($0) }
        if offen.isEmpty {
            stand.gesehen = Array(stand.gesehen.suffix(1))
            offen = alle.filter { !stand.gesehen.contains($0) }
        }
        let i = offen.randomElement() ?? 0
        stand.gesehen.append(i)
        sichern()
        return sprueche[i]
    }

    func gestoppt() -> Int {
        schloss.lock(); defer { schloss.unlock() }
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd"
        let heute = format.string(from: Date())
        stand.stoppAnzahl = stand.stoppTag == heute ? stand.stoppAnzahl + 1 : 1
        stand.stoppTag = heute
        sichern()
        return stand.stoppAnzahl
    }

    private func sichern() {
        if let d = try? JSONEncoder().encode(stand) { try? d.write(to: datei, options: .atomic) }
    }
}
