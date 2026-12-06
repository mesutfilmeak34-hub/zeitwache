// Zeitwache: sperrt Seiten in Safari und Chrome und zeigt stattdessen einen Spruch.
// Fenster zum Verwalten, Sanduhr oben in der Menüleiste, die Wache läuft im Hintergrund.

import Cocoa
import WebKit

let PORT: UInt16 = 6080
let UMGEBUNG = ProcessInfo.processInfo.environment
let TESTMODUS = UMGEBUNG["ZEITWACHE_TEST"] == "1"
let IM_HINTERGRUND = CommandLine.arguments.contains("--hintergrund")
let FENSTER_ZEIGEN = Notification.Name("de.mesut.zeitwache.zeigen")

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate {
    private var fenster: NSWindow?
    private var web: WKWebView?
    private var sanduhr: NSStatusItem!
    private let server = Server(port: PORT)
    private var api: Api!
    private var wache: Wache!

    func applicationDidFinishLaunching(_ n: Notification) {
        // Läuft Zeitwache schon? Dann dort das Fenster zeigen und hier aufhören.
        let andere = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }
        if !andere.isEmpty {
            if !IM_HINTERGRUND {
                DistributedNotificationCenter.default().postNotificationName(FENSTER_ZEIGEN, object: nil, userInfo: nil, deliverImmediately: true)
            }
            NSApp.terminate(nil)
            return
        }

        let ordner = UMGEBUNG["ZEITWACHE_DATEN"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Zeitwache")
        let webOrdner = Bundle.main.resourceURL!.appendingPathComponent("web")
        let daten = Daten(ordner: ordner, standardSprueche: webOrdner.appendingPathComponent("sprueche.txt"))
        wache = Wache(daten: daten, stoppAdresse: "http://127.0.0.1:\(PORT)/stopp")
        if let extra = UMGEBUNG["ZEITWACHE_EXTRA_BROWSER"] {
            wache.browser.append(Wache.Browser(name: "Test", appID: extra))
        }
        api = Api(daten: daten, wache: wache, web: webOrdner)
        server.bearbeiter = { [api] a, fertig in api!.bearbeiten(a, fertig) }
        do {
            try server.starten()
        } catch {
            NSLog("Zeitwache: Server startet nicht: \(error)")
        }
        // Zum Testen der Oberfläche ohne Eingriff in offene Browser.
        if UMGEBUNG["ZEITWACHE_OHNE_WACHE"] != "1" { wache.starten() }

        menueBauen()
        sanduhrBauen()
        if !TESTMODUS { autostartEinrichten() }

        DistributedNotificationCenter.default().addObserver(forName: FENSTER_ZEIGEN, object: nil, queue: .main) { [weak self] _ in
            self?.fensterZeigen()
        }

        if IM_HINTERGRUND {
            NSApp.setActivationPolicy(.accessory)
        } else {
            fensterZeigen()
        }
    }

    // MARK: Fenster

    @objc func fensterZeigen() {
        if fenster == nil { fensterBauen() }
        NSApp.setActivationPolicy(.regular)
        fenster?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        web?.evaluateJavaScript("window.neuLaden && neuLaden()")
    }

    private func fensterBauen() {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        let w = WKWebView(frame: .zero, configuration: conf)
        w.uiDelegate = self
        w.navigationDelegate = self
        w.setValue(false, forKey: "drawsBackground")

        let f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        f.title = "Zeitwache"
        f.titlebarAppearsTransparent = true
        f.backgroundColor = NSColor(name: nil) { erscheinung in
            erscheinung.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0x12 / 255, green: 0x13 / 255, blue: 0x17 / 255, alpha: 1)
                : NSColor(srgbRed: 0xF6 / 255, green: 0xF5 / 255, blue: 0xF2 / 255, alpha: 1)
        }
        f.minSize = NSSize(width: 360, height: 460)
        f.contentView = w
        f.delegate = self
        f.isReleasedWhenClosed = false
        f.setFrameAutosaveName("zeitwache-fenster")
        if !f.setFrameUsingName("zeitwache-fenster") { f.center() }
        fenster = f
        web = w
        w.load(URLRequest(url: URL(string: "http://127.0.0.1:\(PORT)/")!))
    }

    // Fenster zu heißt nicht Zeitwache aus: die Wache läuft weiter, nur das Dock-Symbol geht.
    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        fensterZeigen()
        return true
    }

    // "Spruch ansehen" öffnet die Seite im normalen Browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { NSWorkspace.shared.open(u) }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = action.request.url, u.path != "/", action.navigationType == .linkActivated {
            NSWorkspace.shared.open(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: Sanduhr in der Menüleiste

    private func sanduhrBauen() {
        sanduhr = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        sanduhr.button?.image = Self.sanduhrBild()
        sanduhr.button?.toolTip = "Zeitwache"
        let menue = NSMenu()
        let an = NSMenuItem(title: "Zeitwache passt auf", action: nil, keyEquivalent: "")
        an.isEnabled = false
        menue.addItem(an)
        menue.addItem(.separator())
        menue.addItem(withTitle: "Seiten verwalten …", action: #selector(fensterZeigen), keyEquivalent: "").target = self
        menue.addItem(.separator())
        menue.addItem(withTitle: "Zeitwache beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        sanduhr.menu = menue
    }

    static func sanduhrBild() -> NSImage {
        let bild = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let s: CGFloat = 0.17
            let x0: CGFloat = 9 - 64 * s, y0: CGFloat = 1.2 - 18 * s
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x0 + x * s, y: y0 + y * s) }
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: x0 + 30 * s, y: y0 + 18 * s, width: 68 * s, height: 12 * s), xRadius: 1, yRadius: 1).fill()
            NSBezierPath(roundedRect: NSRect(x: x0 + 30 * s, y: y0 + 98 * s, width: 68 * s, height: 12 * s), xRadius: 1, yRadius: 1).fill()
            let oben = NSBezierPath()
            oben.move(to: p(40, 34)); oben.line(to: p(88, 34)); oben.line(to: p(64, 64)); oben.close()
            let unten = NSBezierPath()
            unten.move(to: p(64, 64)); unten.line(to: p(88, 94)); unten.line(to: p(40, 94)); unten.close()
            NSColor.black.withAlphaComponent(0.4).setFill()
            oben.fill()
            NSColor.black.setFill()
            unten.fill()
            return true
        }
        bild.isTemplate = true
        return bild
    }

    // MARK: Autostart

    // Startet Zeitwache bei jeder Anmeldung still im Hintergrund (nur Sanduhr, kein Fenster).
    private func autostartEinrichten() {
        let ordner = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        let datei = ordner.appendingPathComponent("de.mesut.zeitwache.plist")
        let inhalt: [String: Any] = [
            "Label": "de.mesut.zeitwache",
            "ProgramArguments": [Bundle.main.executablePath!, "--hintergrund"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "StandardOutPath": NSHomeDirectory() + "/Library/Logs/zeitwache.log",
            "StandardErrorPath": NSHomeDirectory() + "/Library/Logs/zeitwache.log",
        ]
        guard let neu = try? PropertyListSerialization.data(fromPropertyList: inhalt, format: .xml, options: 0) else { return }
        if (try? Data(contentsOf: datei)) == neu { return }
        try? FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
        try? neu.write(to: datei)
    }

    // MARK: Menü (nötig, damit Kopieren und Einfügen funktionieren)

    private func menueBauen() {
        let leiste = NSMenu()

        let appMenue = NSMenu()
        appMenue.addItem(withTitle: "Über Zeitwache", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenue.addItem(.separator())
        appMenue.addItem(withTitle: "Fenster schließen", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // Bewusst ohne ⌘Q: ein schneller Tastendruck soll die Wache nicht ausschalten.
        appMenue.addItem(withTitle: "Zeitwache beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let appEintrag = NSMenuItem()
        appEintrag.submenu = appMenue
        leiste.addItem(appEintrag)

        let bearbeiten = NSMenu(title: "Bearbeiten")
        bearbeiten.addItem(withTitle: "Widerrufen", action: Selector(("undo:")), keyEquivalent: "z")
        bearbeiten.addItem(withTitle: "Wiederholen", action: Selector(("redo:")), keyEquivalent: "Z")
        bearbeiten.addItem(.separator())
        bearbeiten.addItem(withTitle: "Ausschneiden", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        bearbeiten.addItem(withTitle: "Kopieren", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        bearbeiten.addItem(withTitle: "Einsetzen", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        bearbeiten.addItem(withTitle: "Alles auswählen", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let bearbeitenEintrag = NSMenuItem()
        bearbeitenEintrag.submenu = bearbeiten
        leiste.addItem(bearbeitenEintrag)

        NSApp.mainMenu = leiste
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(IM_HINTERGRUND ? .accessory : .regular)
app.run()
