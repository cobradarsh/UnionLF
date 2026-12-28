// Setu.cs — Setu's program for Windows: an icon next to the clock. It keeps the line to the phone, watches the clipboard, saves screenshots.
//
//   Setu.exe              runs (once)
//   Setu.exe --folder X   keeps its settings, key and log in X instead of next to itself (tests)
//
// Next to it: setu.ini (settings), key.bin (the key, encrypted for this Windows user), setu.log (kinds and sizes, no contents).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("Setu")]
[assembly: AssemblyVersion("1.0.0.0")]

static class Store {
    public static string Folder;
    static readonly object writing = new object();
    static readonly Dictionary<string, string> held = new Dictionary<string, string>();

    static string At(string name) { return Path.Combine(Folder, name); }

    public static void Load() {
        if (!File.Exists(At("setu.ini"))) return;
        foreach (string l in File.ReadAllLines(At("setu.ini"))) {
            int i = l.IndexOf('=');
            if (i > 0) held[l.Substring(0, i).Trim()] = l.Substring(i + 1).Trim();
        }
    }
    public static string Get(string key, string otherwise) { string v; lock (held) return held.TryGetValue(key, out v) ? v : otherwise; }
    public static bool On(string key, bool otherwise) { return Get(key, otherwise ? "1" : "0") == "1"; }
    public static void Set(string key, string value) {
        lock (held) {
            if (Get(key, null) == value) return;
            held[key] = value;
            var lines = new List<string>();
            foreach (var p in held) lines.Add(p.Key + "=" + p.Value);
            try { File.WriteAllLines(At("setu.ini"), lines); } catch (IOException) { }
        }
    }

    public static byte[] Key() {
        try {
            byte[] k = ProtectedData.Unprotect(File.ReadAllBytes(At("key.bin")), null, DataProtectionScope.CurrentUser);
            return k.Length == 32 ? k : null;
        } catch (IOException) { return null; } catch (CryptographicException) { return null; }
    }

    public static void Log(string text) {
        lock (writing) try {
            string file = At("setu.log");
            if (File.Exists(file) && new FileInfo(file).Length > 200000) { File.Copy(file, At("setu.old.log"), true); File.Delete(file); }
            File.AppendAllText(file, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss ", CultureInfo.InvariantCulture) + text + "\r\n");
        } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
}

// The line to the phone, on a thread of its own: looks for it, greets, receives, and starts again when it is gone.
sealed class Link {
    readonly Control ui;
    readonly Action<Kind, byte[]> came;
    readonly Action changed;
    readonly AutoResetEvent wake = new AutoResetEvent(false);
    long reason, asked;                                        // seconds: a reason to expect the phone; a look on Wi-Fi
    volatile Line line;
    volatile bool stop;
    public volatile string Problem = "";

    public Link(Control ui, Action<Kind, byte[]> came, Action changed) {
        this.ui = ui; this.came = came; this.changed = changed;
        new Thread(Run) { IsBackground = true, Name = "line" }.Start();
        new Thread(Pings) { IsBackground = true, Name = "pings" }.Start();
    }

    public string How { get { Line l = line; return l == null ? null : l.How; } }
    public bool Ready { get { Line l = line; return l != null && l.Ready; } }
    public void Drop() { Line l = line; if (l != null) l.Dispose(); wake.Set(); }
    public void Stop() { stop = true; Drop(); }

    // Something happened that makes it likely that the phone is there: look at once, and often for two minutes.
    public void Hurry() { Interlocked.Exchange(ref reason, Now()); Interlocked.Exchange(ref asked, 0); wake.Set(); }
    static long Now() { return DateTime.UtcNow.Ticks / TimeSpan.TicksPerSecond; }

    // `ping` goes after it and comes back when the phone has it.
    public void Send(Kind kind, byte[] data, string what = null, byte[] ping = null) {
        Line l = line;
        if (l == null) return;
        l.Later(delegate {
            try {
                l.Send(kind, data);
                if (what != null) Store.Log(what + " to the phone, " + data.Length + " bytes");
                if (ping != null) l.Send(Kind.Ping, ping);
            } catch (Exception e) { if (!Usual(e)) Store.Log("sending: " + e); l.Dispose(); }
        });
    }

    static bool Usual(Exception e) { return e is IOException || e is SocketException || e is ObjectDisposedException || e is UnauthorizedAccessException || e is InvalidOperationException; }
    void Tell(Action a) { try { ui.BeginInvoke(a); } catch (InvalidOperationException) { } }

    void Pings() {
        for (int i = 1; !stop; i++) {
            Thread.Sleep(45000);
            if (How == "cable" || i % 7 == 0) Send(Kind.Ping, new byte[0]);             // on Wi-Fi each one can wake the phone
        }
    }

    static int PortNumber() { int p; return int.TryParse(Store.Get("port", ""), out p) ? p : Wire.Port; }

    Line Look(byte[] key, bool wide) {
        foreach (int device in Usb.Devices()) {
            Stream s = Usb.Connect(device, PortNumber());
            if (s == null) continue;                           // another phone, or Setu is off there
            try { return Line.Call(s, key, "cable"); }
            catch (Exception e) { if (!Usual(e)) throw; s.Dispose(); if (e is UnauthorizedAccessException) Problem = "The phone has a new key: set up again"; }
        }
        if (!wide || !Store.On("wifi", true)) return null;
        IPAddress last;
        IPAddress.TryParse(Store.Get("last", ""), out last);
        IPAddress at = Finder.Find(key, last, PortNumber(), 1500);
        if (at == null) return null;
        var c = new TcpClient { NoDelay = true };
        try {
            if (!c.ConnectAsync(at, PortNumber()).Wait(5000)) { c.Close(); return null; }
            Line l = Line.Call(c.GetStream(), key, "Wi-Fi");
            Store.Set("last", at.ToString());
            return l;
        } catch (Exception e) { if (!Usual(e) && !(e is AggregateException)) throw; c.Close(); return null; }
    }

    void Run() {
        Hurry();
        while (!stop) {
            byte[] key = Store.Key();
            if (key == null) { Problem = "No key yet: run setup"; Tell(changed); wake.WaitOne(20000); continue; }
            bool battery = SystemInformation.PowerStatus.PowerLineStatus == PowerLineStatus.Offline;
            // a look on Wi-Fi is a broadcast to everything there, so not often without a reason
            bool wide = Now() - Interlocked.Read(ref asked) >= (Now() - Interlocked.Read(ref reason) < 120 ? 15 : battery ? 120 : 60);
            if (wide) Interlocked.Exchange(ref asked, Now());
            Line l = null;
            try { l = Look(key, wide); } catch (Exception e) { Store.Log("looking: " + e.Message); }
            if (l == null) { Tell(changed); wake.WaitOne(Problem != "" ? 60000 : battery ? 15000 : 6000); continue; }
            Problem = "";
            line = l;
            Store.Log("connected (" + l.How + ")");
            var hello = new Dictionary<string, object> { { "name", Environment.MachineName } };
            if (Clip.Copied) hello["copied"] = Clip.Ago;
            Send(Kind.Hello, Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(hello)));
            Tell(changed);
            try {
                for (;;) {
                    Kind kind;
                    byte[] data = l.Receive(out kind);
                    if (kind == Kind.Hello) l.Ready = true;
                    Tell(delegate { came(kind, data); });
                }
            } catch (Exception e) { if (!Usual(e)) Store.Log("line: " + e); }
            line = null;
            l.Dispose();
            Store.Log("disconnected");
            Interlocked.Exchange(ref reason, Now());
            Tell(changed);
            wake.WaitOne(1000);
        }
    }
}

static class Clip {
    const string Mine = "Setu";                                // marks what this program put there
    static readonly string[] Private = { "ExcludeClipboardContentFromMonitorProcessing", "Clipboard Viewer Ignore" };
    static readonly string[] No = { "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard" };        // a password manager writes 0 here
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterClipboardFormat(string name);
    [DllImport("user32.dll")] static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll")] static extern int CountClipboardFormats();
    static long when;                                          // the user copied something here, whatever it was

    public static bool Copied { get { return Interlocked.Read(ref when) != 0; } }
    public static double Ago { get { return (DateTime.UtcNow.Ticks - Interlocked.Read(ref when)) / 1e7; } }     // seconds
    public static void Now() { Interlocked.Exchange(ref when, DateTime.UtcNow.Ticks); }
    public static bool TheirOwn() { return CountClipboardFormats() > 0 && !IsClipboardFormatAvailable(RegisterClipboardFormat(Mine)); }    // the user's, not ours

    static bool Hidden(IDataObject d) {
        foreach (string f in Private) if (d.GetDataPresent(f, false)) return true;
        foreach (string f in No) {
            if (!d.GetDataPresent(f, false)) continue;
            var s = d.GetData(f, false) as MemoryStream;
            if (s == null || s.Length < 4 || BitConverter.ToInt32(s.ToArray(), 0) == 0) return true;
        }
        return false;
    }

    // What the user copied. false: nothing for the phone (private, our own, files, empty).
    public static bool Read(out string text, out byte[] image, bool byHand) {
        text = null; image = null;
        IDataObject d = null;
        for (int i = 0; i < 5 && d == null; i++) try { d = Clipboard.GetDataObject(); } catch (ExternalException) { Thread.Sleep(60); }    // another program has it open
        if (d == null || (!byHand && d.GetDataPresent(Mine, false)) || Hidden(d)) return false;
        try {
            if (d.GetDataPresent(DataFormats.UnicodeText)) { text = d.GetData(DataFormats.UnicodeText) as string; return !string.IsNullOrEmpty(text) && text.Length < 1000000; }
            if (!d.GetDataPresent(DataFormats.Bitmap)) return false;
            var png = d.GetData("PNG") as MemoryStream;
            if (png != null) image = png.ToArray();
            else using (var b = d.GetData(DataFormats.Bitmap) as Image) {
                if (b == null) return false;
                using (var m = new MemoryStream()) { b.Save(m, ImageFormat.Png); image = m.ToArray(); }
            }
            return image.Length > 0 && image.Length < 30000000;
        } catch (ExternalException) { return false; }
    }

    static void Put(DataObject d, string mark) {
        d.SetData(Mine, mark);
        try { Clipboard.SetDataObject(d, true, 10, 60); } catch (ExternalException) { Store.Log("the clipboard is in use"); }
    }

    public static void Text(string text) { var d = new DataObject(); d.SetData(DataFormats.UnicodeText, true, text); Put(d, "text"); }

    static readonly RotateFlipType[] Turns = { 0, 0, RotateFlipType.RotateNoneFlipX, RotateFlipType.Rotate180FlipNone, RotateFlipType.Rotate180FlipX,
                                               RotateFlipType.Rotate90FlipX, RotateFlipType.Rotate90FlipNone, RotateFlipType.Rotate270FlipX, RotateFlipType.Rotate270FlipNone };

    static void Upright(Image b) {                             // a photo taken upright lies on its side and says so in this field
        const int Orientation = 0x0112;
        if (Array.IndexOf(b.PropertyIdList, Orientation) < 0) return;
        byte[] v = b.GetPropertyItem(Orientation).Value;
        int o = v == null || v.Length < 2 ? 1 : BitConverter.ToUInt16(v, 0);
        if (o > 1 && o < Turns.Length) b.RotateFlip(Turns[o]);
    }

    public static void Picture(byte[] data) {
        using (var m = new MemoryStream(data)) using (var b = Image.FromStream(m)) {
            Upright(b);
            var d = new DataObject();
            d.SetData(DataFormats.Bitmap, true, new Bitmap(b));
            if (data.Length > 4 && data[1] == 'P') d.SetData("PNG", false, new MemoryStream(data));
            Put(d, "picture");
        }
    }

    // A code: kept out of Windows' clipboard history and its cloud.
    public static void Secret(string text, string mark) {
        var d = new DataObject();
        d.SetData(DataFormats.UnicodeText, true, text);
        foreach (string f in Private) d.SetData(f, false, new MemoryStream(new byte[4]));
        foreach (string f in No) d.SetData(f, false, new MemoryStream(new byte[4]));
        Put(d, mark);
    }

    public static void Forget(string mark) {                   // only if it is still that one
        try { IDataObject d = Clipboard.GetDataObject(); if (d != null && d.GetData(Mine, false) as string == mark) Clipboard.Clear(); } catch (ExternalException) { }
    }
}

sealed class Tray : Form {
    [DllImport("user32.dll", SetLastError = true)] static extern bool AddClipboardFormatListener(IntPtr window);
    [DllImport("user32.dll")] static extern bool RemoveClipboardFormatListener(IntPtr window);
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr icon);

    readonly NotifyIcon icon = new NotifyIcon();
    readonly System.Windows.Forms.Timer settle = new System.Windows.Forms.Timer { Interval = 200 };
    readonly Icon connected = Draw(true), waiting = Draw(false);
    readonly ToolStripMenuItem state = new ToolStripMenuItem("") { Enabled = false };
    Link link;
    string open;                                               // what a click on the message opens
    int codes;

    // What was copied here last, until the phone has it. Not longer than ten minutes, and not if something newer is copied there.
    byte[] held;
    Kind heldKind;
    int heldNumber;                                            // goes along with the ping after it and comes back

    public Tray() {
        ShowInTaskbar = false;
        FormBorderStyle = FormBorderStyle.None;
        settle.Tick += delegate { settle.Stop(); Copied(false); };
        var menu = new ContextMenuStrip();
        menu.Items.Add(state);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Send the clipboard now", null, delegate { Copied(true); });
        menu.Items.Add("Open the screenshots", null, delegate { Directory.CreateDirectory(Shots()); Process.Start(Shots()); });
        menu.Items.Add(new ToolStripSeparator());
        Switch(menu, "Clipboard, both ways", "clipboard", true);
        Switch(menu, "Save screenshots", "shots", true);
        Switch(menu, "Screenshots also to the clipboard", "shotclip", false);
        Switch(menu, "One-time codes", "codes", true);
        Switch(menu, "Wi-Fi (off: only the cable)", "wifi", true);
        var start = new ToolStripMenuItem("Start with Windows") { Checked = Starts() };
        start.Click += delegate { Starts(!start.Checked); start.Checked = Starts(); };
        menu.Items.Add(start);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, delegate { Close(); });
        icon.ContextMenuStrip = menu;
        icon.BalloonTipClicked += delegate { if (open != null && File.Exists(open)) Process.Start("explorer.exe", "/select,\"" + open + "\""); };
        SystemEvents.PowerModeChanged += Power;
        SystemEvents.SessionSwitch += Session;
        NetworkChange.NetworkAddressChanged += Network;
    }

    protected override void SetVisibleCore(bool value) {       // never seen, but it has a window for the clipboard's messages
        if (!IsHandleCreated) {
            CreateHandle();
            AddClipboardFormatListener(Handle);
            link = new Link(this, Came, Show2);
            Show2();
            icon.Visible = true;
        }
        base.SetVisibleCore(false);
    }

    void Power(object sender, PowerModeChangedEventArgs e) { if (e.Mode == PowerModes.Resume && link != null) { link.Drop(); link.Hurry(); } }
    void Session(object sender, SessionSwitchEventArgs e) { if (e.Reason == SessionSwitchReason.SessionUnlock && link != null) link.Hurry(); }
    void Network(object sender, EventArgs e) { if (link != null) link.Hurry(); }

    protected override void OnFormClosed(FormClosedEventArgs e) {
        SystemEvents.PowerModeChanged -= Power;
        SystemEvents.SessionSwitch -= Session;
        NetworkChange.NetworkAddressChanged -= Network;
        RemoveClipboardFormatListener(Handle);
        icon.Visible = false;
        link.Stop();
        Store.Log("ended");
        base.OnFormClosed(e);
        Application.ExitThread();
    }

    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x031D) { settle.Stop(); settle.Start(); }         // WM_CLIPBOARDUPDATE; some programs write several times
        base.WndProc(ref m);
    }

    void Switch(ContextMenuStrip menu, string label, string key, bool otherwise) {
        var i = new ToolStripMenuItem(label) { CheckOnClick = true, Checked = Store.On(key, otherwise) };
        i.CheckedChanged += delegate {
            Store.Set(key, i.Checked ? "1" : "0");
            if (key == "clipboard") held = null;
            if (key == "wifi" && link.How != "cable") { link.Drop(); link.Hurry(); }
        };
        menu.Items.Add(i);
    }

    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    static bool Starts() { using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey)) return k != null && k.GetValue("Setu") != null; }
    static void Starts(bool on) {
        using (RegistryKey k = Registry.CurrentUser.CreateSubKey(RunKey)) if (on) k.SetValue("Setu", "\"" + Application.ExecutablePath + "\""); else k.DeleteValue("Setu", false);
    }

    static string Shots() { return Store.Get("folder", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Setu")); }

    void Show2() {
        string how = link.How, text = how != null ? "Setu: connected (" + how + ")" : link.Problem != "" ? "Setu: " + link.Problem : "Setu: waiting for the phone";
        state.Text = text.Substring(6);
        icon.Text = text.Length > 63 ? text.Substring(0, 63) : text;
        icon.Icon = how != null ? connected : waiting;
    }

    void Copied(bool byHand) {
        if (!byHand && !Clip.TheirOwn()) return;
        Clip.Now();
        held = null;                                           // this one is newer
        if (!byHand && !Store.On("clipboard", true)) return;
        string text;
        byte[] image;
        if (!Clip.Read(out text, out image, byHand)) return;
        held = text != null ? Encoding.UTF8.GetBytes(text) : image;
        heldKind = text != null ? Kind.Text : Kind.Image;
        heldNumber++;
        if (link.How == null) link.Hurry();
        SendHeld();
    }

    void SendHeld() {
        if (Clip.Ago > 600) held = null;
        if (held != null && link.Ready) link.Send(heldKind, held, heldKind == Kind.Text ? "text" : "picture", BitConverter.GetBytes(heldNumber));
    }

    void Hello(byte[] data) {                                  // the phone says how long ago something was copied there
        var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(Encoding.UTF8.GetString(data));
        object copied;
        if (held != null && d != null && d.TryGetValue("copied", out copied) && Convert.ToDouble(copied, CultureInfo.InvariantCulture) < Clip.Ago) {
            held = null;
            Store.Log("something newer was copied on the phone: ours is not sent");
        }
        SendHeld();
    }

    void Say(string title, string text, string opens) {
        open = opens;
        icon.ShowBalloonTip(4000, title, text, ToolTipIcon.None);
    }

    void Came(Kind kind, byte[] data) {
        try {
            if (kind == Kind.Hello) { Hello(data); return; }
            if (kind == Kind.Ping) { link.Send(Kind.Pong, data); return; }              // what came before it is in the clipboard by now
            if (kind == Kind.Pong) { if (data.Length == 4 && BitConverter.ToInt32(data, 0) == heldNumber) held = null; return; }
            if ((kind == Kind.Text || kind == Kind.Image) && Store.On("clipboard", true)) {
                held = null;                                   // the phone's is newer
                if (kind == Kind.Text) Clip.Text(Encoding.UTF8.GetString(data)); else Clip.Picture(data);
            }
            else if (kind == Kind.Shot && Store.On("shots", true)) Shot(data);
            else if (kind == Kind.Code && Store.On("codes", true)) Code(data);
            else return;
            Store.Log(kind.ToString().ToLowerInvariant() + " from the phone, " + data.Length + " bytes");
        } catch (Exception e) {
            if (!(e is IOException || e is ArgumentException || e is UnauthorizedAccessException || e is ExternalException || e is InvalidOperationException || e is InvalidCastException || e is FormatException)) throw;
            Store.Log(kind + ": " + e.Message);
        }
    }

    void Shot(byte[] data) {
        int n = data.Length < 2 ? -1 : data[0] << 8 | data[1];
        if (n < 1 || n > 200 || data.Length < 2 + n + 8 || data[2 + n + 1] != 'P') throw new ArgumentException("not a screenshot");
        // the name comes from outside: letters, digits and a few signs, never a folder
        string name = Regex.Replace(Path.GetFileNameWithoutExtension(Regex.Replace(Encoding.UTF8.GetString(data, 2, n), @"[^A-Za-z0-9 ._-]", "_")), @"^[. ]+|[. ]+$", "");
        if (name == "") name = "iPhone";
        Directory.CreateDirectory(Shots());
        string file = Path.Combine(Shots(), name + ".png");
        for (int i = 2; File.Exists(file); i++) file = Path.Combine(Shots(), name + " " + i + ".png");
        var picture = new byte[data.Length - 2 - n];
        Array.Copy(data, 2 + n, picture, 0, picture.Length);
        File.WriteAllBytes(file, picture);
        if (Store.On("shotclip", false)) Clip.Picture(picture);
        Say("Screenshot from the phone", Path.GetFileName(file), file);
    }

    void Code(byte[] data) {
        var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(Encoding.UTF8.GetString(data));
        object code, from;
        if (!d.TryGetValue("code", out code) || !Regex.IsMatch(code + "", @"^[A-Za-z0-9]{3,12}$")) throw new ArgumentException("not a code");
        d.TryGetValue("from", out from);
        string mark = "code " + ++codes;
        Clip.Secret(code + "", mark);
        Say(code + "", "Copied. From " + from + " on the phone", null);
        var t = new System.Windows.Forms.Timer { Interval = 120000 };
        t.Tick += delegate { t.Dispose(); Clip.Forget(mark); };
        t.Start();
    }

    static Icon Draw(bool on) {                                // the bridge, gold while connected
        using (var b = new Bitmap(32, 32)) {
            using (Graphics g = Graphics.FromImage(b)) using (var back = new SolidBrush(Color.FromArgb(8, 8, 9))) using (var pen = new Pen(on ? Color.FromArgb(226, 190, 122) : Color.FromArgb(120, 120, 124), 2.6f)) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.FillEllipse(back, 0, 0, 31, 31);
                g.DrawLine(pen, 4, 20, 28, 20);
                g.DrawLine(pen, 10.5f, 10, 10.5f, 25);
                g.DrawLine(pen, 21.5f, 10, 21.5f, 25);
                g.DrawBezier(pen, 10.5f, 10, 13, 18, 19, 18, 21.5f, 10);
                g.DrawLine(pen, 10.5f, 10, 4.5f, 17);
                g.DrawLine(pen, 21.5f, 10, 27.5f, 17);
            }
            IntPtr h = b.GetHicon();
            try { using (Icon i = Icon.FromHandle(h)) return (Icon)i.Clone(); } finally { DestroyIcon(h); }
        }
    }
}

static class Program {
    [STAThread]
    static int Main(string[] args) {
        int at = Array.IndexOf(args, "--folder");
        Store.Folder = at >= 0 && at + 1 < args.Length ? args[at + 1] : AppDomain.CurrentDomain.BaseDirectory;
        Store.Load();
        int door;
        if (int.TryParse(Store.Get("door", ""), out door)) Usb.Door = door;             // tests
        bool first;
        using (new Mutex(true, "Setu " + Store.Folder.ToLowerInvariant().Replace('\\', '/'), out first)) {
            if (!first) return 0;
            Application.EnableVisualStyles();
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Store.Log("error: " + e.Exception); };
            Store.Log("Setu 1.0.0 started");
            Application.Run(new Tray());
        }
        return 0;
    }
}
