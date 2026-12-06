# Zeitwache fuer Windows
# Sperrt Seiten in Chrome, Edge und Brave und zeigt stattdessen einen grossen Spruch.
# Start (zum Beispiel aus Notiziyya):
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<Ordner>\windows\start.ps1"
# Mit -Hintergrund startet es ohne Fenster, nur mit der Sanduhr unten rechts (so beim Autostart).
#
# Aufbau: Dieses Skript uebersetzt den C#-Teil unten mit Add-Type (nur Bordmittel von Windows)
# und startet ihn. Der C#-Teil enthaelt:
#   - einen kleinen Server auf 127.0.0.1:6080 (Verwaltungsseite und Spruchseite aus ..\web)
#   - die Wache: liest alle 0,4 Sekunden die Adressleiste des Browsers, der vorne ist (UI Automation)
#   - die Sanduhr im Infobereich unten rechts
# Daten:   %APPDATA%\Zeitwache\daten.json und sprueche.txt
# Protokoll: %LOCALAPPDATA%\Zeitwache\zeitwache.log

param([switch]$Hintergrund)

$ErrorActionPreference = 'Stop'

$Programm = Split-Path -Parent $PSScriptRoot
$Web = Join-Path $Programm 'web'
if ($env:ZEITWACHE_DATEN) { $DatenOrdner = $env:ZEITWACHE_DATEN } else { $DatenOrdner = Join-Path $env:APPDATA 'Zeitwache' }
$LogOrdner = Join-Path $env:LOCALAPPDATA 'Zeitwache'
New-Item -ItemType Directory -Force -Path $LogOrdner | Out-Null
$Log = Join-Path $LogOrdner 'zeitwache.log'

function Protokoll([string]$Text) {
    try { Add-Content -LiteralPath $Log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $Text) -Encoding UTF8 } catch { }
}

# Alte Protokolle klein halten
try { if ((Test-Path -LiteralPath $Log) -and ((Get-Item -LiteralPath $Log).Length -gt 1MB)) { Remove-Item -LiteralPath $Log -Force } } catch { }

# Alles Bordmittel von Windows (.NET Framework 4), nichts wird heruntergeladen.
$Bezuege = @('System.Windows.Forms', 'System.Drawing', 'UIAutomationClient', 'UIAutomationTypes', 'WindowsBase', 'System.Web.Extensions')
foreach ($n in $Bezuege) { Add-Type -AssemblyName $n }

$Quelle = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Automation;
using System.Windows.Forms;

namespace ZeitwacheWin
{
    // ------------------------------------------------------------ Protokoll

    public static class Protokoll
    {
        static readonly object schloss = new object();
        public static string Datei;

        public static void Schreiben(string text)
        {
            if (Datei == null) return;
            try
            {
                lock (schloss)
                {
                    File.AppendAllText(Datei, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) + "  " + text + "\r\n", new UTF8Encoding(false));
                }
            }
            catch { }
        }
    }

    // ------------------------------------------------------------ JSON-Hilfen

    public static class JsonHilfe
    {
        public static List<object> Liste(object o)
        {
            List<object> l = new List<object>();
            if (o == null || o is string || o is System.Collections.IDictionary) return l;
            System.Collections.IEnumerable e = o as System.Collections.IEnumerable;
            if (e == null) return l;
            foreach (object x in e) l.Add(x);
            return l;
        }

        public static bool IstListe(object o)
        {
            return o != null && !(o is string) && !(o is System.Collections.IDictionary) && (o is System.Collections.IEnumerable);
        }

        public static string Text(Dictionary<string, object> d, string schluessel)
        {
            object o;
            if (d != null && d.TryGetValue(schluessel, out o) && o is string) return (string)o;
            return null;
        }
    }

    // ------------------------------------------------------------ Daten

    public class Seite
    {
        public string Id;
        public string Titel;
        public List<string> Domains;
    }

    // Liste der gesperrten Seiten, welche Sprueche schon dran waren und der Tageszaehler.
    public class Daten
    {
        readonly object schloss = new object();
        readonly string datei;
        readonly string spruchDatei;
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        readonly Random zufall = new Random();
        List<Seite> seiten = new List<Seite>();
        List<int> gesehen = new List<int>();
        string stoppTag = "";
        int stoppAnzahl = 0;
        List<string> sprueche = new List<string>();
        DateTime spruchStand = DateTime.MinValue;

        static readonly Regex DomainMuster = new Regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+(/[a-z0-9._~-]+)*$");

        public Daten(string ordner, string standardSprueche)
        {
            Directory.CreateDirectory(ordner);
            datei = Path.Combine(ordner, "daten.json");
            spruchDatei = Path.Combine(ordner, "sprueche.txt");
            try
            {
                if (File.Exists(datei)) Laden(File.ReadAllText(datei, Encoding.UTF8));
            }
            catch (Exception e) { Protokoll.Schreiben("daten.json nicht lesbar: " + e.Message); }
            // Beim allerersten Start kommen die Sprueche aus dem Programmordner.
            if (!File.Exists(spruchDatei) && File.Exists(standardSprueche))
            {
                try { File.Copy(standardSprueche, spruchDatei); }
                catch (Exception e) { Protokoll.Schreiben("sprueche.txt nicht kopiert: " + e.Message); }
            }
            lock (schloss) { SpruecheLaden(); }
        }

        void Laden(string text)
        {
            Dictionary<string, object> d = json.DeserializeObject(text) as Dictionary<string, object>;
            if (d == null) return;
            object o;
            if (d.TryGetValue("seiten", out o))
            {
                List<Seite> l = SeitenAus(o);
                if (l != null) seiten = l;
            }
            if (d.TryGetValue("gesehen", out o))
            {
                foreach (object x in JsonHilfe.Liste(o))
                {
                    int n;
                    if (ZahlAus(x, out n)) gesehen.Add(n);
                }
            }
            string tag = JsonHilfe.Text(d, "stoppTag");
            if (tag != null) stoppTag = tag;
            int anzahl;
            if (d.TryGetValue("stoppAnzahl", out o) && ZahlAus(o, out anzahl)) stoppAnzahl = anzahl;
        }

        static bool ZahlAus(object o, out int n)
        {
            n = 0;
            if (o == null || o is string) return false;
            try { n = Convert.ToInt32(o, CultureInfo.InvariantCulture); return true; }
            catch { return false; }
        }

        // Liest eine Seitenliste aus JSON. Gibt null zurueck, wenn etwas nicht stimmt.
        public static List<Seite> SeitenAus(object o)
        {
            if (!JsonHilfe.IstListe(o)) return null;
            List<Seite> raus = new List<Seite>();
            foreach (object x in JsonHilfe.Liste(o))
            {
                Dictionary<string, object> d = x as Dictionary<string, object>;
                if (d == null) return null;
                Seite s = new Seite();
                s.Id = JsonHilfe.Text(d, "id") ?? "";
                s.Titel = JsonHilfe.Text(d, "titel") ?? "";
                s.Domains = new List<string>();
                object dl;
                if (d.TryGetValue("domains", out dl))
                {
                    foreach (object y in JsonHilfe.Liste(dl))
                    {
                        string t = y as string;
                        if (t == null) return null;
                        s.Domains.Add(t);
                    }
                }
                if (!Gueltig(s)) return null;
                raus.Add(s);
            }
            return raus;
        }

        static bool Gueltig(Seite s)
        {
            if (string.IsNullOrEmpty(s.Titel) || s.Titel.Length > 80 || s.Domains.Count == 0) return false;
            foreach (string d in s.Domains)
            {
                if (!DomainMuster.IsMatch(d)) return false;
                string host = d.Split('/')[0];
                if (host == "127.0.0.1" || host.EndsWith("localhost")) return false;
            }
            return true;
        }

        public List<Seite> Seiten
        {
            get { lock (schloss) { return new List<Seite>(seiten); } }
        }

        public void SeitenSetzen(List<Seite> neu)
        {
            lock (schloss)
            {
                seiten = neu;
                Sichern();
            }
        }

        public List<object> SeitenFuerJson()
        {
            List<object> l = new List<object>();
            foreach (Seite s in Seiten)
            {
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["id"] = s.Id;
                d["titel"] = s.Titel;
                d["domains"] = s.Domains;
                l.Add(d);
            }
            return l;
        }

        // Liest die Datei neu, sobald sie sich geaendert hat. Neue Sprueche gelten so sofort.
        void SpruecheLaden()
        {
            DateTime geaendert = DateTime.MinValue;
            try { if (File.Exists(spruchDatei)) geaendert = File.GetLastWriteTimeUtc(spruchDatei); }
            catch { }
            if (sprueche.Count > 0 && geaendert == spruchStand) return;
            spruchStand = geaendert;
            string text = "";
            try { if (File.Exists(spruchDatei)) text = File.ReadAllText(spruchDatei, Encoding.UTF8); }
            catch { }
            List<string> liste = new List<string>();
            foreach (string roh in text.Split('\n'))
            {
                string z = roh.Trim();
                if (z.Length == 0 || z.StartsWith("#")) continue;
                liste.Add(z);
            }
            if (liste.Count == 0) liste.Add("Deine Zeit ist zu wertvoll f\u00fcr endloses Scrollen.");
            sprueche = liste;
        }

        // Zufaellig, aber erst wenn alle einmal dran waren, geht es von vorne los.
        public string NaechsterSpruch()
        {
            lock (schloss)
            {
                SpruecheLaden();
                List<int> offen = new List<int>();
                for (int i = 0; i < sprueche.Count; i++) if (!gesehen.Contains(i)) offen.Add(i);
                if (offen.Count == 0)
                {
                    List<int> rest = new List<int>();
                    if (gesehen.Count > 0) rest.Add(gesehen[gesehen.Count - 1]);
                    gesehen = rest;
                    for (int i = 0; i < sprueche.Count; i++) if (!gesehen.Contains(i)) offen.Add(i);
                }
                int wahl = offen.Count > 0 ? offen[zufall.Next(offen.Count)] : 0;
                if (wahl >= sprueche.Count) wahl = 0;
                gesehen.Add(wahl);
                Sichern();
                return sprueche[wahl];
            }
        }

        public int Gestoppt()
        {
            lock (schloss)
            {
                string heute = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                stoppAnzahl = stoppTag == heute ? stoppAnzahl + 1 : 1;
                stoppTag = heute;
                Sichern();
                return stoppAnzahl;
            }
        }

        void Sichern()
        {
            try
            {
                List<object> l = new List<object>();
                foreach (Seite s in seiten)
                {
                    Dictionary<string, object> d = new Dictionary<string, object>();
                    d["id"] = s.Id;
                    d["titel"] = s.Titel;
                    d["domains"] = s.Domains;
                    l.Add(d);
                }
                Dictionary<string, object> alles = new Dictionary<string, object>();
                alles["seiten"] = l;
                alles["gesehen"] = gesehen;
                alles["stoppTag"] = stoppTag;
                alles["stoppAnzahl"] = stoppAnzahl;
                string text = json.Serialize(alles);
                string neu = datei + ".neu";
                File.WriteAllText(neu, text, new UTF8Encoding(false));
                try
                {
                    if (File.Exists(datei)) File.Replace(neu, datei, null);
                    else File.Move(neu, datei);
                }
                catch
                {
                    File.Copy(neu, datei, true);
                    try { File.Delete(neu); } catch { }
                }
            }
            catch (Exception e) { Protokoll.Schreiben("Speichern ging nicht: " + e.Message); }
        }
    }

    // ------------------------------------------------------------ Windows-Funktionen

    [StructLayout(LayoutKind.Sequential)]
    public struct MAUSEINGABE
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct TASTENEINGABE
    {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct GERAETEEINGABE
    {
        public uint uMsg;
        public ushort wParamL;
        public ushort wParamH;
    }

    [StructLayout(LayoutKind.Explicit)]
    public struct EINGABEINHALT
    {
        [FieldOffset(0)] public MAUSEINGABE mi;
        [FieldOffset(0)] public TASTENEINGABE ki;
        [FieldOffset(0)] public GERAETEEINGABE hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct EINGABE
    {
        public uint type;
        public EINGABEINHALT u;
    }

    public static class Nativ
    {
        public delegate bool FensterRueckruf(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint prozess);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern uint SendInput(uint anzahl, EINGABE[] eingaben, int groesse);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int art);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(FensterRueckruf rueckruf, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int hoechstens);

        static readonly object namenSchloss = new object();
        static readonly Dictionary<uint, string> namen = new Dictionary<uint, string>();

        public static string ProzessName(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero) return "";
            uint pid;
            GetWindowThreadProcessId(hwnd, out pid);
            if (pid == 0) return "";
            lock (namenSchloss)
            {
                string name;
                if (namen.TryGetValue(pid, out name)) return name;
                try
                {
                    using (Process p = Process.GetProcessById((int)pid)) { name = p.ProcessName.ToLowerInvariant(); }
                }
                catch { name = ""; }
                if (namen.Count > 300) namen.Clear();
                namen[pid] = name;
                return name;
            }
        }

        static readonly string[] Browser = new string[] { "chrome", "msedge", "brave" };

        public static bool IstBrowser(string prozessName)
        {
            return Array.IndexOf(Browser, prozessName) >= 0;
        }
    }

    // Tastendruecke an das Fenster, das vorne ist.
    public static class Tasten
    {
        const uint TASTATUR = 1;
        const uint LOS = 0x0002;
        const uint UNICODE = 0x0004;
        const uint ERWEITERT = 0x0001;
        public const ushort STRG = 0x11;
        public const ushort ENTF = 0x2E;
        public const ushort EINGABE_TASTE = 0x0D;

        static EINGABE Taste(ushort vk, ushort scan, uint art)
        {
            EINGABE e = new EINGABE();
            e.type = TASTATUR;
            e.u.ki.wVk = vk;
            e.u.ki.wScan = scan;
            e.u.ki.dwFlags = art;
            e.u.ki.time = 0;
            e.u.ki.dwExtraInfo = IntPtr.Zero;
            return e;
        }

        static void Senden(EINGABE[] liste)
        {
            Nativ.SendInput((uint)liste.Length, liste, Marshal.SizeOf(typeof(EINGABE)));
        }

        // Zum Beispiel Strg+L
        public static void Kombi(ushort zusatz, ushort taste)
        {
            Senden(new EINGABE[] { Taste(zusatz, 0, 0), Taste(taste, 0, 0), Taste(taste, 0, LOS), Taste(zusatz, 0, LOS) });
        }

        public static void Druecken(ushort taste, bool erweitert)
        {
            uint art = erweitert ? ERWEITERT : 0;
            Senden(new EINGABE[] { Taste(taste, 0, art), Taste(taste, 0, art | LOS) });
        }

        // Schreibt Text Zeichen fuer Zeichen, unabhaengig vom Tastaturlayout.
        public static void Schreiben(string text)
        {
            List<EINGABE> liste = new List<EINGABE>();
            foreach (char z in text)
            {
                liste.Add(Taste(0, z, UNICODE));
                liste.Add(Taste(0, z, UNICODE | LOS));
            }
            Senden(liste.ToArray());
        }
    }

    // ------------------------------------------------------------ Wache

    // Schaut alle 0,4 Sekunden in die Adressleiste des Browsers, der gerade vorne ist.
    // Ist dort eine gesperrte Seite offen, kommt in diesem Tab stattdessen die Spruchseite.
    public class Wache
    {
        readonly Daten daten;
        readonly string stoppAdresse;
        readonly object steuerSchloss = new object();
        readonly Dictionary<IntPtr, AutomationElement> leisten = new Dictionary<IntPtr, AutomationElement>();
        readonly Dictionary<IntPtr, DateTime> ohneLeiste = new Dictionary<IntPtr, DateTime>();
        readonly Dictionary<string, DateTime> umgeleitet = new Dictionary<string, DateTime>();
        static readonly Regex LeistenName = new Regex("adres|address|url", RegexOptions.IgnoreCase);

        public Wache(Daten daten, string stoppAdresse)
        {
            this.daten = daten;
            this.stoppAdresse = stoppAdresse;
        }

        public void Starten()
        {
            Thread t = new Thread(Schleife);
            t.IsBackground = true;
            t.Name = "Zeitwache Wache";
            t.SetApartmentState(ApartmentState.MTA);
            t.Start();
        }

        void Schleife()
        {
            string letzterFehler = "";
            while (true)
            {
                try
                {
                    Runde();
                    letzterFehler = "";
                }
                catch (Exception e)
                {
                    if (e.Message != letzterFehler) Protokoll.Schreiben("Wache: " + e.GetType().Name + ": " + e.Message);
                    letzterFehler = e.Message;
                }
                Thread.Sleep(400);
            }
        }

        void Runde()
        {
            List<Seite> seiten = daten.Seiten;
            if (seiten.Count == 0) return;
            IntPtr hwnd = Nativ.GetForegroundWindow();
            if (hwnd == IntPtr.Zero || !Nativ.IstBrowser(Nativ.ProzessName(hwnd))) return;

            lock (steuerSchloss)
            {
                string wert;
                bool fokus;
                if (!AdresseLesen(hwnd, out wert, out fokus)) return;
                // Tippt gerade jemand in die Adressleiste, wird nicht eingegriffen.
                if (fokus) return;
                Uri adresse = AlsAdresse(wert);
                if (adresse == null) return;
                Seite s = Gesperrt(adresse, seiten);
                if (s == null) return;

                // Bis die Spruchseite geladen ist, zeigt der Browser noch die alte Adresse.
                DateTime jetzt = DateTime.UtcNow;
                List<string> alt = new List<string>();
                foreach (KeyValuePair<string, DateTime> p in umgeleitet) if ((jetzt - p.Value).TotalSeconds >= 3) alt.Add(p.Key);
                foreach (string k in alt) umgeleitet.Remove(k);
                string merker = hwnd.ToInt64().ToString(CultureInfo.InvariantCulture) + " " + wert;
                if (umgeleitet.ContainsKey(merker)) return;
                umgeleitet[merker] = jetzt;

                string ziel = stoppAdresse + "?seite=" + Uri.EscapeDataString(s.Titel) + "&k=" + Guid.NewGuid().ToString("N").Substring(0, 8);
                Hingehen(hwnd, ziel);
            }
        }

        // Adressleiste fokussieren (Strg+L), Spruchseite eintippen, Enter.
        void Hingehen(IntPtr hwnd, string ziel)
        {
            if (Nativ.GetForegroundWindow() != hwnd) return;
            Tasten.Kombi(Tasten.STRG, 0x4C);
            Thread.Sleep(90);
            if (Nativ.GetForegroundWindow() != hwnd) return;
            Tasten.Schreiben(ziel);
            Thread.Sleep(40);
            // Entf nimmt einen Vorschlag weg, den der Browser hinten angehaengt hat.
            Tasten.Druecken(Tasten.ENTF, true);
            Tasten.Druecken(Tasten.EINGABE_TASTE, false);
        }

        /// Schliesst den Tab mit der Spruchseite, auf der gerade "Tab schliessen" geklickt wurde.
        public bool TabSchliessen(string k)
        {
            if (string.IsNullOrEmpty(k) || k.Length > 40) return false;
            lock (steuerSchloss)
            {
                IntPtr hwnd = Nativ.GetForegroundWindow();
                if (hwnd == IntPtr.Zero || !Nativ.IstBrowser(Nativ.ProzessName(hwnd))) return false;
                string wert;
                bool fokus;
                if (!AdresseLesen(hwnd, out wert, out fokus)) return false;
                if (!Regex.IsMatch(wert, "[?&]k=" + Regex.Escape(k) + "(&|$)")) return false;
                Tasten.Kombi(Tasten.STRG, 0x57);
                return true;
            }
        }

        bool AdresseLesen(IntPtr hwnd, out string wert, out bool fokus)
        {
            wert = "";
            fokus = false;
            AutomationElement leiste = Adressleiste(hwnd);
            if (leiste == null) return false;
            try
            {
                object muster;
                if (!leiste.TryGetCurrentPattern(ValuePattern.Pattern, out muster)) { leisten.Remove(hwnd); return false; }
                wert = ((ValuePattern)muster).Current.Value ?? "";
                fokus = leiste.Current.HasKeyboardFocus;
                return true;
            }
            catch
            {
                // Fenster zu oder Leiste neu gebaut: beim naechsten Mal neu suchen.
                leisten.Remove(hwnd);
                return false;
            }
        }

        AutomationElement Adressleiste(IntPtr hwnd)
        {
            AutomationElement e;
            if (leisten.TryGetValue(hwnd, out e)) return e;
            DateTime wann;
            if (ohneLeiste.TryGetValue(hwnd, out wann) && (DateTime.UtcNow - wann).TotalSeconds < 5) return null;
            e = LeisteSuchen(hwnd);
            if (e == null)
            {
                if (ohneLeiste.Count > 200) ohneLeiste.Clear();
                ohneLeiste[hwnd] = DateTime.UtcNow;
            }
            else
            {
                if (leisten.Count > 100) leisten.Clear();
                leisten[hwnd] = e;
            }
            return e;
        }

        // Sucht das Eingabefeld der Adressleiste. Der Inhalt der Webseite (Document) wird
        // uebersprungen, damit kein Suchfeld einer Seite fuer die Adressleiste gehalten wird.
        static AutomationElement LeisteSuchen(IntPtr hwnd)
        {
            AutomationElement wurzel;
            try { wurzel = AutomationElement.FromHandle(hwnd); }
            catch { return null; }
            TreeWalker gang = TreeWalker.ControlViewWalker;
            Stack<AutomationElement> stapel = new Stack<AutomationElement>();
            stapel.Push(wurzel);
            AutomationElement erstes = null;
            int besucht = 0;
            while (stapel.Count > 0 && besucht < 800)
            {
                AutomationElement e = stapel.Pop();
                besucht++;
                ControlType art;
                try { art = e.Current.ControlType; }
                catch { continue; }
                if (art == ControlType.Document) continue;
                if (art == ControlType.Edit)
                {
                    object muster;
                    bool hatWert = false;
                    try { hatWert = e.TryGetCurrentPattern(ValuePattern.Pattern, out muster); }
                    catch { }
                    if (hatWert)
                    {
                        string name = "";
                        try { name = e.Current.Name ?? ""; }
                        catch { }
                        if (LeistenName.IsMatch(name)) return e;
                        if (erstes == null) erstes = e;
                    }
                    continue;
                }
                List<AutomationElement> kinder = new List<AutomationElement>();
                try
                {
                    AutomationElement k = gang.GetFirstChild(e);
                    while (k != null && kinder.Count < 200)
                    {
                        kinder.Add(k);
                        k = gang.GetNextSibling(k);
                    }
                }
                catch { }
                for (int i = kinder.Count - 1; i >= 0; i--) stapel.Push(kinder[i]);
            }
            return erstes;
        }

        // Chrome und Edge zeigen die Adresse oft ohne "https://". Suchbegriffe sind keine Adresse.
        static Uri AlsAdresse(string wert)
        {
            string t = (wert ?? "").Trim();
            if (t.Length == 0 || t.IndexOf(' ') >= 0) return null;
            if (!Regex.IsMatch(t, "^[a-zA-Z][a-zA-Z0-9+.-]*://")) t = "http://" + t;
            Uri u;
            if (!Uri.TryCreate(t, UriKind.Absolute, out u)) return null;
            if (u.Scheme != "http" && u.Scheme != "https") return null;
            if (u.Host.IndexOf('.') < 0) return null;
            return u;
        }

        // "youtube.com" sperrt die ganze Seite, "youtube.com/shorts" nur diesen Bereich.
        public static Seite Gesperrt(Uri adresse, List<Seite> seiten)
        {
            string host = adresse.Host.ToLowerInvariant();
            string pfad = adresse.AbsolutePath.ToLowerInvariant();
            foreach (Seite s in seiten)
            {
                foreach (string eintrag in s.Domains)
                {
                    int schnitt = eintrag.IndexOf('/');
                    string eHost = schnitt >= 0 ? eintrag.Substring(0, schnitt) : eintrag;
                    if (host != eHost && !host.EndsWith("." + eHost)) continue;
                    if (schnitt < 0) return s;
                    string bereich = "/" + eintrag.Substring(schnitt + 1);
                    if (pfad == bereich || pfad.StartsWith(bereich + "/")) return s;
                }
            }
            return null;
        }
    }

    // ------------------------------------------------------------ Server

    public class Anfrage
    {
        public string Methode = "";
        public string Pfad = "";
        public Dictionary<string, string> Query = new Dictionary<string, string>();
        public Dictionary<string, string> Kopf = new Dictionary<string, string>();
        public byte[] Koerper = new byte[0];
    }

    public class Antwort
    {
        public int Status = 200;
        public string Typ = "application/json; charset=utf-8";
        public byte[] Daten = new byte[0];

        public static Antwort Json(object o)
        {
            Antwort a = new Antwort();
            a.Daten = Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(o));
            return a;
        }

        public static Antwort Fehler(string text, int status)
        {
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["fehler"] = text;
            Antwort a = Json(d);
            a.Status = status;
            return a;
        }

        public static Antwort Text(string text, int status)
        {
            Antwort a = new Antwort();
            a.Status = status;
            a.Typ = "text/plain; charset=utf-8";
            a.Daten = Encoding.UTF8.GetBytes(text);
            return a;
        }
    }

    // Ein ganz kleiner HTTP-Server, nur fuer diesen Computer (127.0.0.1).
    public class Server
    {
        const int Hoechstens = 1000000;
        readonly int port;
        readonly Api api;
        TcpListener lauscher;

        public Server(int port, Api api)
        {
            this.port = port;
            this.api = api;
        }

        public void Starten()
        {
            lauscher = new TcpListener(IPAddress.Loopback, port);
            lauscher.Start();
            Thread t = new Thread(Annehmen);
            t.IsBackground = true;
            t.Name = "Zeitwache Server";
            t.Start();
        }

        void Annehmen()
        {
            while (true)
            {
                TcpClient c;
                try { c = lauscher.AcceptTcpClient(); }
                catch (Exception e)
                {
                    Protokoll.Schreiben("Server: " + e.Message);
                    Thread.Sleep(500);
                    continue;
                }
                ThreadPool.QueueUserWorkItem(Bearbeiten, c);
            }
        }

        void Bearbeiten(object zustand)
        {
            TcpClient c = (TcpClient)zustand;
            try
            {
                c.ReceiveTimeout = 5000;
                c.SendTimeout = 5000;
                NetworkStream s = c.GetStream();
                Anfrage a = Lesen(s);
                if (a == null) return;
                Antwort r;
                try { r = api.Bearbeiten(a); }
                catch (Exception e)
                {
                    Protokoll.Schreiben("Fehler bei " + a.Pfad + ": " + e.Message);
                    r = Antwort.Text("Fehler", 500);
                }
                Senden(s, r);
            }
            catch { }
            finally
            {
                try { c.Client.Shutdown(SocketShutdown.Send); } catch { }
                try { c.Close(); } catch { }
            }
        }

        Anfrage Lesen(NetworkStream s)
        {
            MemoryStream puffer = new MemoryStream();
            byte[] stueck = new byte[16384];
            int kopfEnde = -1;
            while (kopfEnde < 0)
            {
                int n = s.Read(stueck, 0, stueck.Length);
                if (n <= 0) return null;
                puffer.Write(stueck, 0, n);
                if (puffer.Length > Hoechstens) return null;
                kopfEnde = KopfEnde(puffer.GetBuffer(), (int)puffer.Length);
            }
            byte[] alles = puffer.ToArray();
            string kopfText = Encoding.UTF8.GetString(alles, 0, kopfEnde);
            string[] zeilen = kopfText.Split(new string[] { "\r\n" }, StringSplitOptions.None);
            string[] erste = zeilen[0].Split(' ');
            if (erste.Length < 2) return null;
            Anfrage a = new Anfrage();
            a.Methode = erste[0].ToUpperInvariant();
            for (int i = 1; i < zeilen.Length; i++)
            {
                int p = zeilen[i].IndexOf(':');
                if (p < 1) continue;
                a.Kopf[zeilen[i].Substring(0, p).Trim().ToLowerInvariant()] = zeilen[i].Substring(p + 1).Trim();
            }
            int laenge = 0;
            string cl;
            if (a.Kopf.TryGetValue("content-length", out cl)) int.TryParse(cl, out laenge);
            if (laenge < 0 || laenge > Hoechstens) return null;
            int start = kopfEnde + 4;
            while (alles.Length - start < laenge)
            {
                int n = s.Read(stueck, 0, stueck.Length);
                if (n <= 0) return null;
                puffer.Write(stueck, 0, n);
                alles = puffer.ToArray();
            }
            a.Koerper = new byte[laenge];
            Array.Copy(alles, start, a.Koerper, 0, laenge);

            string ziel = erste[1];
            int q = ziel.IndexOf('?');
            a.Pfad = q >= 0 ? ziel.Substring(0, q) : ziel;
            if (q >= 0)
            {
                foreach (string paar in ziel.Substring(q + 1).Split('&'))
                {
                    if (paar.Length == 0) continue;
                    int g = paar.IndexOf('=');
                    string k = Entschluesseln(g >= 0 ? paar.Substring(0, g) : paar);
                    string v = g >= 0 ? Entschluesseln(paar.Substring(g + 1)) : "";
                    a.Query[k] = v;
                }
            }
            return a;
        }

        static string Entschluesseln(string s)
        {
            try { return Uri.UnescapeDataString(s.Replace('+', ' ')); }
            catch { return ""; }
        }

        static int KopfEnde(byte[] b, int laenge)
        {
            for (int i = 0; i + 3 < laenge; i++)
            {
                if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
            }
            return -1;
        }

        static void Senden(NetworkStream s, Antwort a)
        {
            string grund = "OK";
            if (a.Status == 400) grund = "Bad Request";
            else if (a.Status == 403) grund = "Forbidden";
            else if (a.Status == 404) grund = "Not Found";
            else if (a.Status >= 500) grund = "Internal Server Error";
            StringBuilder k = new StringBuilder();
            k.Append("HTTP/1.1 ").Append(a.Status.ToString(CultureInfo.InvariantCulture)).Append(' ').Append(grund).Append("\r\n");
            k.Append("Content-Type: ").Append(a.Typ).Append("\r\n");
            k.Append("Content-Length: ").Append(a.Daten.Length.ToString(CultureInfo.InvariantCulture)).Append("\r\n");
            k.Append("Cache-Control: no-store\r\n");
            k.Append("Connection: close\r\n\r\n");
            byte[] kopf = Encoding.ASCII.GetBytes(k.ToString());
            s.Write(kopf, 0, kopf.Length);
            s.Write(a.Daten, 0, a.Daten.Length);
            s.Flush();
        }
    }

    // Was der kleine Server beantwortet: das Fenster, die Spruchseite und ein paar Befehle.
    public class Api
    {
        readonly Daten daten;
        readonly Wache wache;
        readonly string web;

        public Api(Daten daten, Wache wache, string web)
        {
            this.daten = daten;
            this.wache = wache;
            this.web = web;
        }

        public Antwort Bearbeiten(Anfrage a)
        {
            // Befehle nur mit eigenem Kopf: fremde Internetseiten koennen ihn nicht mitschicken.
            string x;
            if (a.Methode == "POST" && (!a.Kopf.TryGetValue("x-zeitwache", out x) || x != "1"))
                return Antwort.Fehler("Nicht erlaubt", 403);
            string m = a.Methode;
            string p = a.Pfad;
            if (m == "GET" && p == "/") return Verwalten();
            if (m == "GET" && p == "/stopp") return StoppSeite(a);
            if (m == "GET" && (p == "/stopp.css" || p == "/stopp.js" || p == "/symbol.png")) return Datei(p.Substring(1));
            if (m == "GET" && p == "/api/seiten")
            {
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["seiten"] = daten.SeitenFuerJson();
                d["ohneErlaubnis"] = new string[0];
                return Antwort.Json(d);
            }
            if (m == "POST" && p == "/api/seiten")
            {
                List<Seite> neu = null;
                try
                {
                    Dictionary<string, object> d = new JavaScriptSerializer().DeserializeObject(Encoding.UTF8.GetString(a.Koerper)) as Dictionary<string, object>;
                    object o;
                    if (d != null && d.TryGetValue("seiten", out o)) neu = Daten.SeitenAus(o);
                }
                catch { neu = null; }
                if (neu == null) return Antwort.Fehler("Liste ung\u00fcltig", 400);
                daten.SeitenSetzen(neu);
                return Ok(true);
            }
            if (m == "GET" && p == "/api/spruch")
            {
                Dictionary<string, object> d = new Dictionary<string, object>();
                d["text"] = daten.NaechsterSpruch();
                return Antwort.Json(d);
            }
            if (m == "POST" && p == "/api/tabzu")
            {
                string k = "";
                try
                {
                    Dictionary<string, object> d = new JavaScriptSerializer().DeserializeObject(Encoding.UTF8.GetString(a.Koerper)) as Dictionary<string, object>;
                    k = JsonHilfe.Text(d, "k") ?? "";
                }
                catch { }
                return Ok(wache.TabSchliessen(k));
            }
            // Auf Windows braucht es keine Erlaubnis zum Steuern der Browser.
            if (m == "POST" && p == "/api/erlaubnis") return Ok(true);
            return Antwort.Text("Nicht gefunden", 404);
        }

        static Antwort Ok(bool ok)
        {
            Dictionary<string, object> d = new Dictionary<string, object>();
            d["ok"] = ok;
            return Antwort.Json(d);
        }

        // Die Seite ist dieselbe wie am Mac. Nur ein paar Saetze passen fuer Windows nicht.
        Antwort Verwalten()
        {
            string pfad = Path.Combine(web, "verwalten.html");
            if (!File.Exists(pfad)) return Antwort.Text("Nicht gefunden", 404);
            string html = File.ReadAllText(pfad, Encoding.UTF8);
            html = html.Replace("Zeitwache wirkt in Safari, Chrome, Brave und Edge.",
                                "Zeitwache wirkt in Chrome, Edge und Brave. Sie schaut immer auf den Tab, der gerade vorne ist.");
            html = html.Replace("Zeitwache passt weiter auf und startet beim Einschalten des Mac von selbst. Die Sanduhr oben in der Men\u00fcleiste \u00f6ffnet das Fenster wieder.",
                                "Zeitwache passt weiter auf und startet beim Einschalten des Computers von selbst. Die Sanduhr unten rechts bei der Uhr \u00f6ffnet das Fenster wieder. Manchmal steckt sie hinter dem kleinen Pfeil.");
            html = html.Replace("Alles bleibt auf deinem Mac.", "Alles bleibt auf deinem Computer.");
            Antwort a = new Antwort();
            a.Typ = "text/html; charset=utf-8";
            a.Daten = Encoding.UTF8.GetBytes(html);
            return a;
        }

        // Spruch, Ueberschrift und Zaehler kommen gleich fertig in die Seite, ganz ohne Warten.
        Antwort StoppSeite(Anfrage a)
        {
            string pfad = Path.Combine(web, "stopp.html");
            if (!File.Exists(pfad)) return Antwort.Text("Spruchseite fehlt", 404);
            string html = File.ReadAllText(pfad, Encoding.UTF8);
            bool vorschau = a.Query.ContainsKey("vorschau");
            string seite;
            if (!a.Query.TryGetValue("seite", out seite)) seite = "";
            string oben = vorschau ? "Vorschau: So sieht eine gesperrte Seite aus"
                : (seite.Length == 0 ? "Diese Seite ist gesperrt" : seite + " ist gesperrt");
            string zaehler = "";
            if (!vorschau)
            {
                int n = daten.Gestoppt();
                zaehler = n == 1 ? "Heute zum ersten Mal hier gestoppt." : "Heute zum " + n.ToString(CultureInfo.InvariantCulture) + ". Mal hier gestoppt.";
            }
            html = html.Replace("{{SPRUCH}}", Maskieren(daten.NaechsterSpruch()))
                       .Replace("{{OBEN}}", Maskieren(oben))
                       .Replace("{{TITEL}}", Maskieren(seite.Length == 0 ? "Zeitwache" : "Gesperrt: " + seite))
                       .Replace("{{ZAEHLER}}", zaehler);
            Antwort r = new Antwort();
            r.Typ = "text/html; charset=utf-8";
            r.Daten = Encoding.UTF8.GetBytes(html);
            return r;
        }

        Antwort Datei(string name)
        {
            string pfad = Path.Combine(web, name);
            if (!File.Exists(pfad)) return Antwort.Text("Nicht gefunden", 404);
            Antwort a = new Antwort();
            string endung = Path.GetExtension(name).ToLowerInvariant();
            if (endung == ".css") a.Typ = "text/css; charset=utf-8";
            else if (endung == ".js") a.Typ = "text/javascript; charset=utf-8";
            else if (endung == ".png") a.Typ = "image/png";
            else if (endung == ".html") a.Typ = "text/html; charset=utf-8";
            else a.Typ = "application/octet-stream";
            a.Daten = File.ReadAllBytes(pfad);
            return a;
        }

        static string Maskieren(string s)
        {
            return s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
        }
    }

    // ------------------------------------------------------------ Programm und Sanduhr

    public static class Programm
    {
        public const int Port = 6080;
        static Mutex einzig;

        public static int Starten(string webOrdner, string datenOrdner, bool hintergrund, string logDatei, bool ohneWache)
        {
            Protokoll.Datei = logDatei;
            bool neu;
            einzig = new Mutex(true, "Local\\Zeitwache.Wache", out neu);
            if (!neu)
            {
                // Laeuft schon: nur das Fenster zeigen.
                if (!hintergrund) FensterZeigen();
                return 0;
            }

            Daten daten = new Daten(datenOrdner, Path.Combine(webOrdner, "sprueche.txt"));
            Wache wache = new Wache(daten, "http://127.0.0.1:" + Port.ToString(CultureInfo.InvariantCulture) + "/stopp");
            Api api = new Api(daten, wache, webOrdner);
            Server server = new Server(Port, api);
            try { server.Starten(); }
            catch (Exception e) { Protokoll.Schreiben("Server startet nicht (Port " + Port + " belegt?): " + e.Message); }
            if (!ohneWache) wache.Starten();
            Protokoll.Schreiben("Zeitwache l\u00e4uft");

            Thread ui = new Thread(() => Oberflaeche(webOrdner, hintergrund));
            ui.SetApartmentState(ApartmentState.STA);
            ui.Name = "Zeitwache Sanduhr";
            ui.Start();
            ui.Join();
            Protokoll.Schreiben("Zeitwache beendet");
            return 0;
        }

        static void Oberflaeche(string webOrdner, bool hintergrund)
        {
            try
            {
                Application.EnableVisualStyles();
                NotifyIcon symbol = new NotifyIcon();
                symbol.Text = "Zeitwache";
                symbol.Icon = Sanduhr();

                ContextMenuStrip menue = new ContextMenuStrip();
                ToolStripMenuItem an = new ToolStripMenuItem("Zeitwache passt auf");
                an.Enabled = false;
                menue.Items.Add(an);
                menue.Items.Add(new ToolStripSeparator());
                ToolStripMenuItem verwalten = new ToolStripMenuItem("Seiten verwalten \u2026");
                verwalten.Click += delegate { FensterZeigen(); };
                menue.Items.Add(verwalten);
                menue.Items.Add(new ToolStripSeparator());
                ToolStripMenuItem ende = new ToolStripMenuItem("Zeitwache beenden");
                ende.Click += delegate
                {
                    symbol.Visible = false;
                    Application.ExitThread();
                };
                menue.Items.Add(ende);
                symbol.ContextMenuStrip = menue;
                symbol.MouseClick += delegate(object s, MouseEventArgs e)
                {
                    if (e.Button == MouseButtons.Left) FensterZeigen();
                };
                symbol.Visible = true;

                if (!hintergrund) FensterZeigen();
                Application.Run();
                symbol.Visible = false;
                symbol.Dispose();
            }
            catch (Exception e)
            {
                Protokoll.Schreiben("Sanduhr: " + e.Message);
            }
        }

        // Die gleiche Sanduhr wie am Mac, in Orange, damit sie auf hell und dunkel zu sehen ist.
        static Icon Sanduhr()
        {
            try
            {
                Bitmap bild = new Bitmap(32, 32);
                using (Graphics g = Graphics.FromImage(bild))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.Clear(Color.Transparent);
                    float s = 0.17f * 32f / 18f;
                    float x0 = 16f - 64f * s;
                    float y0 = (1.2f - 18f * 0.17f) * 32f / 18f;
                    Color farbe = Color.FromArgb(255, 0xF5, 0xA5, 0x24);
                    using (SolidBrush voll = new SolidBrush(farbe))
                    using (SolidBrush halb = new SolidBrush(Color.FromArgb(110, farbe)))
                    {
                        g.FillRectangle(voll, x0 + 30f * s, y0 + 18f * s, 68f * s, 12f * s);
                        g.FillRectangle(voll, x0 + 30f * s, y0 + 98f * s, 68f * s, 12f * s);
                        PointF[] oben = new PointF[] {
                            new PointF(x0 + 40f * s, y0 + 34f * s), new PointF(x0 + 88f * s, y0 + 34f * s), new PointF(x0 + 64f * s, y0 + 64f * s) };
                        PointF[] unten = new PointF[] {
                            new PointF(x0 + 64f * s, y0 + 64f * s), new PointF(x0 + 88f * s, y0 + 94f * s), new PointF(x0 + 40f * s, y0 + 94f * s) };
                        g.FillPolygon(halb, oben);
                        g.FillPolygon(voll, unten);
                    }
                }
                return Icon.FromHandle(bild.GetHicon());
            }
            catch
            {
                return SystemIcons.Application;
            }
        }

        // Oeffnet die Verwaltung als kleines Fenster (Edge oder Chrome im App-Modus).
        // Ist es schon offen, kommt es nach vorne.
        public static void FensterZeigen()
        {
            try
            {
                IntPtr offen = FensterFinden();
                if (offen != IntPtr.Zero)
                {
                    if (Nativ.IsIconic(offen)) Nativ.ShowWindow(offen, 9);
                    Nativ.SetForegroundWindow(offen);
                    return;
                }
                string adresse = "http://127.0.0.1:" + Port.ToString(CultureInfo.InvariantCulture) + "/";
                string browser = BrowserFinden();
                if (browser != null)
                {
                    ProcessStartInfo info = new ProcessStartInfo(browser, "--app=" + adresse + " --window-size=440,700");
                    info.UseShellExecute = false;
                    Process.Start(info);
                }
                else
                {
                    Process.Start(adresse);
                }
            }
            catch (Exception e)
            {
                Protokoll.Schreiben("Fenster: " + e.Message);
            }
        }

        static IntPtr FensterFinden()
        {
            IntPtr gefunden = IntPtr.Zero;
            Nativ.EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                if (!Nativ.IsWindowVisible(h)) return true;
                StringBuilder titel = new StringBuilder(64);
                Nativ.GetWindowText(h, titel, 64);
                if (titel.ToString() != "Zeitwache") return true;
                if (!Nativ.IstBrowser(Nativ.ProzessName(h))) return true;
                gefunden = h;
                return false;
            }, IntPtr.Zero);
            return gefunden;
        }

        static string BrowserFinden()
        {
            string[] grund = new string[] {
                Environment.GetEnvironmentVariable("ProgramFiles(x86)"),
                Environment.GetEnvironmentVariable("ProgramFiles"),
                Environment.GetEnvironmentVariable("LOCALAPPDATA") };
            string[] teile = new string[] {
                "Microsoft\\Edge\\Application\\msedge.exe",
                "Google\\Chrome\\Application\\chrome.exe" };
            foreach (string teil in teile)
            {
                foreach (string g in grund)
                {
                    if (string.IsNullOrEmpty(g)) continue;
                    string p = Path.Combine(g, teil);
                    if (File.Exists(p)) return p;
                }
            }
            return null;
        }
    }
}
'@

try {
    # -IgnoreWarnings: sonst bricht Windows PowerShell schon bei harmlosen Compiler-Warnungen ab.
    Add-Type -TypeDefinition $Quelle -ReferencedAssemblies $Bezuege -Language CSharp -IgnoreWarnings
} catch {
    Protokoll ('Uebersetzen ging nicht: ' + ($_ | Out-String))
    [System.Windows.Forms.MessageBox]::Show('Zeitwache konnte nicht starten. Der Grund steht in ' + $Log, 'Zeitwache', 'OK', 'Warning') | Out-Null
    exit 1
}

# Autostart: bei jeder Anmeldung still im Hintergrund starten (nur Sanduhr, kein Fenster).
if ($env:ZEITWACHE_TEST -ne '1') {
    try {
        $Befehl = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Hintergrund'
        $Schluessel = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        $Jetzt = (Get-ItemProperty -Path $Schluessel -Name 'Zeitwache' -ErrorAction SilentlyContinue).Zeitwache
        if ($Jetzt -ne $Befehl) { Set-ItemProperty -Path $Schluessel -Name 'Zeitwache' -Value $Befehl }
    } catch {
        Protokoll ('Autostart nicht eingerichtet: ' + $_.Exception.Message)
    }
}

$OhneWache = ($env:ZEITWACHE_OHNE_WACHE -eq '1')
try {
    $null = [ZeitwacheWin.Programm]::Starten($Web, $DatenOrdner, $Hintergrund.IsPresent, $Log, $OhneWache)
} catch {
    Protokoll ('Absturz: ' + ($_ | Out-String))
}
[Environment]::Exit(0)
