// Ein ganz kleiner HTTP-Server, nur für diesen Mac (127.0.0.1).
// Er liefert das Verwaltungsfenster und die Spruchseite für den Browser.

import Foundation
import Network

struct Anfrage {
    let methode: String
    let pfad: String
    let query: [String: String]
    let kopf: [String: String]    // Schlüssel klein geschrieben
    let koerper: Data
    let vonHier: Bool             // kommt vom eigenen Mac
}

struct Antwort {
    var status = 200
    var typ = "application/json; charset=utf-8"
    var daten = Data()
    var zwischenspeichern = false

    static func json(_ o: Any, status: Int = 200) -> Antwort {
        let d = (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8)
        return Antwort(status: status, daten: d)
    }

    static func fehler(_ text: String, status: Int = 400) -> Antwort {
        json(["fehler": text], status: status)
    }

    static func codable<T: Encodable>(_ o: T) -> Antwort {
        Antwort(daten: (try? JSONEncoder().encode(o)) ?? Data("{}".utf8))
    }

    static func text(_ s: String, status: Int) -> Antwort {
        Antwort(status: status, typ: "text/plain; charset=utf-8", daten: Data(s.utf8))
    }
}

final class Server {
    let port: UInt16
    var bearbeiter: ((Anfrage, @escaping (Antwort) -> Void) -> Void)?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "zeitwache.server")
    private let hoechstens = 1_000_000

    init(port: UInt16) { self.port = port }

    func starten() throws {
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: p)
        l.newConnectionHandler = { [weak self] c in self?.annehmen(c) }
        l.stateUpdateHandler = { zustand in
            if case .failed(let f) = zustand { NSLog("Zeitwache Server: \(f)") }
        }
        l.start(queue: queue)
        listener = l
    }

    private func annehmen(_ c: NWConnection) {
        c.start(queue: queue)
        lesen(c, Data())
    }

    private func lesen(_ c: NWConnection, _ bisher: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] daten, _, ende, fehler in
            guard let self else { return }
            var puffer = bisher
            if let daten { puffer.append(daten) }
            if let a = self.zerlegen(puffer, c) {
                self.beantworten(a, c)
            } else if ende || fehler != nil || puffer.count > self.hoechstens {
                c.cancel()
            } else {
                self.lesen(c, puffer)
            }
        }
    }

    private func zerlegen(_ p: Data, _ c: NWConnection) -> Anfrage? {
        guard let trenner = p.range(of: Data("\r\n\r\n".utf8)),
              let kopfText = String(data: p[p.startIndex..<trenner.lowerBound], encoding: .utf8) else { return nil }
        var zeilen = kopfText.components(separatedBy: "\r\n")
        let erste = zeilen.removeFirst().split(separator: " ")
        guard erste.count >= 2 else { return nil }
        var kopf: [String: String] = [:]
        for z in zeilen {
            guard let i = z.firstIndex(of: ":") else { continue }
            kopf[z[..<i].lowercased()] = z[z.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let laenge = Int(kopf["content-length"] ?? "0") ?? 0
        guard laenge <= hoechstens, p.count - trenner.upperBound >= laenge else { return nil }
        let koerper = p.subdata(in: trenner.upperBound..<(trenner.upperBound + laenge))

        let ziel = String(erste[1])
        let teile = ziel.split(separator: "?", maxSplits: 1)
        var query: [String: String] = [:]
        if teile.count > 1 {
            for paar in teile[1].split(separator: "&") {
                let kv = paar.split(separator: "=", maxSplits: 1)
                let k = String(kv[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
                let v = kv.count > 1 ? (String(kv[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "") : ""
                query[k] = v
            }
        }
        return Anfrage(methode: String(erste[0]), pfad: String(teile[0]), query: query,
                       kopf: kopf, koerper: koerper, vonHier: vomEigenenMac(c))
    }

    private func vomEigenenMac(_ c: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = c.endpoint else { return false }
        let s = "\(host)"
        return s.hasPrefix("127.") || s.hasPrefix("::1") || s.contains("::ffff:127.")
    }

    private func beantworten(_ a: Anfrage, _ c: NWConnection) {
        guard let bearbeiter else { senden(.text("Noch nicht bereit", status: 503), c); return }
        bearbeiter(a) { [weak self] antwort in self?.senden(antwort, c) }
    }

    private func senden(_ a: Antwort, _ c: NWConnection) {
        let gruende = [200: "OK", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 429: "Too Many Requests", 502: "Bad Gateway", 503: "Service Unavailable"]
        var kopf = "HTTP/1.1 \(a.status) \(gruende[a.status] ?? "OK")\r\n"
        kopf += "Content-Type: \(a.typ)\r\n"
        kopf += "Content-Length: \(a.daten.count)\r\n"
        kopf += a.zwischenspeichern ? "Cache-Control: max-age=86400\r\n" : "Cache-Control: no-store\r\n"
        kopf += "Connection: close\r\n\r\n"
        var d = Data(kopf.utf8)
        d.append(a.daten)
        c.send(content: d, completion: .contentProcessed { _ in c.cancel() })
    }
}
