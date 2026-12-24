// החיבור אל המתאם: שורות טקסט ב-loopback. הפרוטוקול מתועד ב-companion/lib/phone_bridge.dart.
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

class Companion : IDisposable
{
    public event Action<string> Command = delegate { };
    public readonly ManualResetEvent Closed = new ManualResetEvent(false);

    readonly TcpClient client = new TcpClient();
    readonly StreamReader reader;
    readonly StreamWriter writer;

    public Companion(int port, string token)
    {
        client.Connect(IPAddress.Loopback, port);
        client.NoDelay = true;
        var encoding = new UTF8Encoding(false);
        reader = new StreamReader(client.GetStream(), encoding);
        writer = new StreamWriter(client.GetStream(), encoding) { AutoFlush = true, NewLine = "\n" };
        Send("hello " + token);
    }

    public void Start()
    {
        new Thread(() =>
        {
            try
            {
                for (string line; (line = reader.ReadLine()) != null;)
                {
                    try { Command(line); }
                    catch (Exception e) { Log.Write("command: " + e.GetBaseException().Message); }
                }
            }
            catch (IOException) { }
            catch (ObjectDisposedException) { }
            Closed.Set();
        }) { IsBackground = true }.Start();
    }

    public void Send(string line)
    {
        try { lock (writer) writer.WriteLine(line); }
        catch (IOException) { Closed.Set(); }
        catch (ObjectDisposedException) { }
    }

    public void Dispose() { client.Close(); }

    // מחבר קישור של שיחה אחת אל המתאם.
    public DataLink NewLink()
    {
        var link = new DataLink((byte)(1 + new Random(Guid.NewGuid().GetHashCode()).Next(254)));
        link.PeerFound += id => Send("peer");
        link.RateChanged += bps => Send("rate " + bps);
        link.Received += bytes => Send("data " + Convert.ToBase64String(bytes));
        return link;
    }

    public void Forward(DataLink link, string line)
    {
        var parts = line.Split(' ');
        if (parts.Length != 3 || parts[0] != "send") return;
        string id = parts[1];
        if (link == null) Send("done " + id + " 0");
        else link.Send(Convert.FromBase64String(parts[2]), ok => Send("done " + id + (ok ? " 1" : " 0")));
    }
}
