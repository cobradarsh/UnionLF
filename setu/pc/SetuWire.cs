// SetuWire.cs — the PC's side of the connection (setu/SetuWire.h describes it), the way to the phone over the cable, and finding it on Wi-Fi.
// Written for the C# 5 compiler that comes with Windows.
using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Xml;

enum Kind : byte { Hello = 1, Text = 2, Image = 3, Shot = 4, Code = 5, Ping = 6, Pong = 7 }

static class Wire {
    public const int Port = 47815;
    public const int Most = 40 << 20;

    public static byte[] Word(string s) { return Encoding.ASCII.GetBytes(s); }

    public static byte[] Mac(byte[] key, params byte[][] parts) {
        using (var h = new HMACSHA256(key)) {
            foreach (byte[] p in parts) h.TransformBlock(p, 0, p.Length, null, 0);
            h.TransformFinalBlock(new byte[0], 0, 0);
            return h.Hash;
        }
    }

    public static bool Same(byte[] a, byte[] b) {              // takes the same time whatever differs
        if (a.Length != b.Length) return false;
        int d = 0;
        for (int i = 0; i < a.Length; i++) d |= a[i] ^ b[i];
        return d == 0;
    }

    public static byte[] Random(int n) {
        var b = new byte[n];
        using (var r = RandomNumberGenerator.Create()) r.GetBytes(b);
        return b;
    }

    public static byte[] Big(ulong number, uint n) {           // 8 bytes and 4 bytes, the big end first
        var b = new byte[12];
        for (int i = 0; i < 8; i++) b[i] = (byte)(number >> (56 - 8 * i));
        for (int i = 0; i < 4; i++) b[8 + i] = (byte)(n >> (24 - 8 * i));
        return b;
    }

    public static byte[] Crypt(byte[] key, ulong number, byte[] data) {        // AES-256-CTR, the same both ways
        int blocks = (data.Length + 15) / 16;
        var pad = new byte[blocks * 16];
        for (int b = 0; b < blocks; b++) {
            int at = b * 16;
            for (int i = 0; i < 8; i++) { pad[at + i] = (byte)(number >> (56 - 8 * i)); pad[at + 8 + i] = (byte)((ulong)b >> (56 - 8 * i)); }
        }
        using (var aes = new AesCryptoServiceProvider()) {
            aes.Mode = CipherMode.ECB;
            aes.Padding = PaddingMode.None;
            aes.KeySize = 256;
            aes.Key = key;
            using (var t = aes.CreateEncryptor()) if (pad.Length > 0) t.TransformBlock(pad, 0, pad.Length, pad, 0);
        }
        var o = new byte[data.Length];
        for (int i = 0; i < o.Length; i++) o[i] = (byte)(data[i] ^ pad[i]);
        return o;
    }

    public static byte[] Take(Stream s, int n) {
        var b = new byte[n];
        for (int got = 0; got < n;) {
            int r = s.Read(b, got, n - got);
            if (r <= 0) throw new IOException("the line is closed");
            got += r;
        }
        return b;
    }
}

// One connection. Any thread may send; one thread receives.
sealed class Line : IDisposable {
    readonly Stream stream;
    readonly byte[] encOut, macOut, encIn, macIn;
    readonly object sending = new object(), queueing = new object();
    Task last = Task.FromResult(0);
    ulong sent, got;
    public readonly string How;
    public volatile bool Ready;                                // the phone said hello

    Line(Stream s, byte[] key, byte[] p, byte[] h, string how) {
        stream = s;
        How = how;
        encOut = Wire.Mac(key, Wire.Word("pc-enc"), p, h);
        macOut = Wire.Mac(key, Wire.Word("pc-mac"), p, h);
        encIn = Wire.Mac(key, Wire.Word("phone-enc"), p, h);
        macIn = Wire.Mac(key, Wire.Word("phone-mac"), p, h);
    }

    // Greets the phone. Throws if nobody is there or it does not have the key.
    public static Line Call(Stream s, byte[] key, string how) {
        s.ReadTimeout = s.WriteTimeout = 7000;
        byte[] p = Wire.Random(16), first = Wire.Word("SETU1\n");
        var hello = new byte[22];
        first.CopyTo(hello, 0);
        p.CopyTo(hello, 6);
        s.Write(hello, 0, hello.Length);
        byte[] back = Wire.Take(s, 6 + 16 + 32), h = new byte[16], proof = new byte[32];
        for (int i = 0; i < 6; i++) if (back[i] != first[i]) throw new IOException("that is not Setu");
        Array.Copy(back, 6, h, 0, 16);
        Array.Copy(back, 22, proof, 0, 32);
        if (!Wire.Same(proof, Wire.Mac(key, Wire.Word("phone"), p, h))) throw new UnauthorizedAccessException("the phone has another key");
        byte[] mine = Wire.Mac(key, Wire.Word("pc"), p, h);
        s.Write(mine, 0, mine.Length);
        s.ReadTimeout = how == "cable" ? 90000 : 660000;       // a ping every 45 s is answered, on Wi-Fi one every five minutes
        s.WriteTimeout = 30000;
        return new Line(s, key, p, h, how);
    }

    public void Later(Action what) { lock (queueing) last = last.ContinueWith(delegate { what(); }); }          // one after the other, in this order

    public void Send(Kind kind, byte[] data) {
        if (data.Length + 1 > Wire.Most) throw new IOException("too long");
        var plain = new byte[data.Length + 1];
        plain[0] = (byte)kind;
        data.CopyTo(plain, 1);
        lock (sending) {
            byte[] body = Wire.Crypt(encOut, sent, plain), head = Wire.Big(sent, (uint)body.Length), tag = Wire.Mac(macOut, head, body);
            sent++;
            var all = new byte[4 + body.Length + 32];
            Array.Copy(head, 8, all, 0, 4);
            body.CopyTo(all, 4);
            tag.CopyTo(all, 4 + body.Length);
            stream.Write(all, 0, all.Length);
            stream.Flush();
        }
    }

    public byte[] Receive(out Kind kind) {
        byte[] l = Wire.Take(stream, 4);
        uint n = (uint)(l[0] << 24 | l[1] << 16 | l[2] << 8 | l[3]);
        if (n < 1 || n > Wire.Most) throw new IOException("a wrong length");
        byte[] body = Wire.Take(stream, (int)n), tag = Wire.Take(stream, 32);
        if (!Wire.Same(tag, Wire.Mac(macIn, Wire.Big(got, n), body))) throw new IOException("a message was not from the phone");
        byte[] plain = Wire.Crypt(encIn, got++, body), data = new byte[plain.Length - 1];
        Array.Copy(plain, 1, data, 0, data.Length);
        kind = (Kind)plain[0];
        return data;
    }

    public void Dispose() { stream.Dispose(); }
}

// Over the cable: Apple's driver ("Apple Mobile Device Service") passes a connection on to a port of the phone.
static class Usb {
    public static int Door = 27015;

    static void Say(Stream s, string keys) {
        byte[] body = Encoding.UTF8.GetBytes("<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>ClientVersionString</key><string>Setu</string>" +
                                             "<key>ProgName</key><string>Setu</string>" + keys + "</dict></plist>");
        var all = new byte[16 + body.Length];
        BitConverter.GetBytes(all.Length).CopyTo(all, 0);
        BitConverter.GetBytes(1).CopyTo(all, 4);
        BitConverter.GetBytes(8).CopyTo(all, 8);
        BitConverter.GetBytes(1).CopyTo(all, 12);
        body.CopyTo(all, 16);
        s.Write(all, 0, all.Length);
    }

    static XmlDocument Hear(Stream s) {
        int n = BitConverter.ToInt32(Wire.Take(s, 16), 0) - 16;
        if (n < 0 || n > 1 << 20) throw new IOException("a wrong answer from Apple's service");
        var settings = new XmlReaderSettings { DtdProcessing = DtdProcessing.Ignore, XmlResolver = null };
        var doc = new XmlDocument { XmlResolver = null };
        using (var r = XmlReader.Create(new MemoryStream(Wire.Take(s, n)), settings)) doc.Load(r);
        return doc;
    }

    static string Value(XmlNode dict, string key) {
        XmlNode k = dict.SelectSingleNode("key[.='" + key + "']");
        return k == null || k.NextSibling == null ? null : k.NextSibling.InnerText;
    }

    static Stream Open() {
        var c = new TcpClient { NoDelay = true };
        c.Connect(IPAddress.Loopback, Door);
        Stream s = c.GetStream();
        s.ReadTimeout = s.WriteTimeout = 5000;
        return s;
    }

    public static List<int> Devices() {
        var list = new List<int>();
        try {
            using (Stream s = Open()) {
                Say(s, "<key>MessageType</key><string>ListDevices</string>");
                foreach (XmlNode d in Hear(s).SelectNodes("//array/dict")) {
                    XmlNode p = d.SelectSingleNode("dict");
                    int id;
                    if (int.TryParse(Value(d, "DeviceID"), out id) && p != null && Value(p, "ConnectionType") == "USB") list.Add(id);
                }
            }
        } catch (Exception e) { if (!(e is SocketException || e is IOException || e is XmlException)) throw; }
        return list;
    }

    // null: nobody listens on that port of that device
    public static Stream Connect(int device, int port) {
        Stream s = null;
        try {
            s = Open();
            int swapped = (port & 0xff) << 8 | port >> 8 & 0xff;
            Say(s, "<key>MessageType</key><string>Connect</string><key>DeviceID</key><integer>" + device + "</integer><key>PortNumber</key><integer>" + swapped + "</integer>");
            if (Value(Hear(s).SelectSingleNode("//dict"), "Number") == "0") return s;
        } catch (Exception e) { if (!(e is SocketException || e is IOException || e is XmlException)) throw; }
        if (s != null) s.Dispose();
        return null;
    }
}

// On Wi-Fi: a broadcast that only the phone with the key answers.
static class Finder {
    static IEnumerable<IPAddress> Everywhere(IPAddress last) {
        if (last != null) yield return last;
        foreach (NetworkInterface i in NetworkInterface.GetAllNetworkInterfaces()) {
            if (i.OperationalStatus != OperationalStatus.Up || i.NetworkInterfaceType == NetworkInterfaceType.Loopback || i.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
            foreach (UnicastIPAddressInformation u in i.GetIPProperties().UnicastAddresses) {
                if (u.Address.AddressFamily != AddressFamily.InterNetwork || u.IPv4Mask == null) continue;
                byte[] a = u.Address.GetAddressBytes(), m = u.IPv4Mask.GetAddressBytes();
                if (m[0] == 0 || m[3] == 255) continue;
                for (int b = 0; b < 4; b++) a[b] |= (byte)~m[b];
                yield return new IPAddress(a);
            }
        }
    }

    public static IPAddress Find(byte[] key, IPAddress last, int port, int milliseconds) {
        byte[] n = Wire.Random(16), sign = Wire.Mac(key, Wire.Word("find"), n), want = Wire.Mac(key, Wire.Word("here"), n);
        var ask = new byte[5 + 16 + 32];
        Wire.Word("SETUQ").CopyTo(ask, 0);
        n.CopyTo(ask, 5);
        sign.CopyTo(ask, 21);
        using (var u = new UdpClient(new IPEndPoint(IPAddress.Any, 0))) {
            u.EnableBroadcast = true;
            foreach (IPAddress to in Everywhere(last)) try { u.Send(ask, ask.Length, new IPEndPoint(to, port)); } catch (SocketException) { }
            DateTime end = DateTime.UtcNow.AddMilliseconds(milliseconds);
            while (DateTime.UtcNow < end) {
                u.Client.ReceiveTimeout = Math.Max(1, (int)(end - DateTime.UtcNow).TotalMilliseconds);
                try {
                    IPEndPoint from = null;
                    byte[] a = u.Receive(ref from), proof = new byte[32];
                    if (a.Length != 37 || Encoding.ASCII.GetString(a, 0, 5) != "SETUA") continue;
                    Array.Copy(a, 5, proof, 0, 32);
                    if (Wire.Same(proof, want)) return from.Address;
                } catch (SocketException) { }                  // nobody, or a "port unreachable" from the last address
            }
        }
        return null;
    }
}
