// בדיקות ללא טלפון: שני צדדים דרך קו מדומה. מורץ עם --test.
using System;
using System.Collections.Generic;
using System.Linq;

static class Tests
{
    class Pair
    {
        public DataLink A = new DataLink(11), B = new DataLink(200);
        public readonly List<string> AtA = new List<string>(), AtB = new List<string>();
        readonly LineSimulator ab, ba;
        double[] toA = new double[160];
        public bool Cut;
        public double Seconds;

        public Pair(int seed, double noise, double dropout, bool cellular)
        {
            ab = new LineSimulator(seed, noise, dropout, 250, cellular);
            ba = new LineSimulator(seed + 1, noise, dropout, 250, cellular);
            A.Received += m => AtA.Add(Convert.ToBase64String(m));
            B.Received += m => AtB.Add(Convert.ToBase64String(m));
        }

        public bool Run(double seconds, Func<bool> until)
        {
            for (double end = Seconds + seconds; Seconds < end; Seconds += 0.02)
            {
                if (until()) return true;
                var fromA = ab.Pass(A.Process(toA));
                toA = ba.Pass(B.Process(Cut ? new double[160] : fromA));
                if (Cut) toA = new double[160];
            }
            return until();
        }
    }

    static int failures;

    static void Check(string name, bool ok, string detail)
    {
        if (!ok) failures++;
        Console.WriteLine((ok ? "PASS " : "FAIL ") + name + "  " + detail);
    }

    // אפסים בסוף, כדי שהריפוד של המודם לא ייבלע בתוכן.
    static byte[] Packet(int length, int seed)
    {
        var bytes = new byte[length];
        new Random(seed).NextBytes(bytes);
        bytes[length - 1] = 0;
        return bytes;
    }

    public static int Run()
    {
        foreach (var c in new[] { new { n = "clean", noise = 0.002, drop = 0.0, gsm = false }, new { n = "bad line", noise = 0.12, drop = 0.03, gsm = false },
                                  new { n = "gsm", noise = 0.002, drop = 0.0, gsm = true }, new { n = "gsm noisy", noise = 0.03, drop = 0.01, gsm = true } })
        {
            var p = new Pair(5, c.noise, c.drop, c.gsm);
            byte found = 0;
            p.A.PeerFound += id => found = id;
            p.Run(14, () => false); // מציאת הקצב בתחילת שיחה
            foreach (int size in new[] { 20, 240 })
            {
                double start = p.Seconds, arrived = 0;
                Action<byte[]> note = x => arrived = p.Seconds - start;
                p.B.Received += note;
                bool? done = null;
                var packet = Packet(size, size);
                p.AtB.Clear();
                p.A.Send(packet, ok => done = ok);
                p.Run(90, () => done.HasValue);
                p.B.Received -= note;
                Check(size + " bytes, " + c.n, found == 200 && done == true && p.AtB.SequenceEqual(new[] { Convert.ToBase64String(packet) }),
                    "arrived " + arrived.ToString("0.0") + "s, rate " + p.A.BitsPerSecond);
            }
        }
        {
            var p = new Pair(7, 0.01, 0.005, true);
            int left = 16;
            var sent = Enumerable.Range(1, 8).Select(i => Packet(i * 5, i)).ToList();
            foreach (var m in sent) { p.A.Send(m, ok => { if (ok) left--; }); p.B.Send(m, ok => { if (ok) left--; }); }
            p.Run(120, () => left == 0);
            var all = sent.Select(m => Convert.ToBase64String(m));
            Check("both directions, order kept", left == 0 && p.AtA.SequenceEqual(all) && p.AtB.SequenceEqual(all), p.Seconds.ToString("0.0") + "s for 16");

            // הצד השני הופעל מחדש באמצע השיחה: צריך לדעת על כך, כי הוא שכח הכול.
            var peers = new List<byte>();
            p.A.PeerFound += peers.Add;
            p.B = new DataLink(77);
            p.Run(30, () => peers.Count > 0);
            Check("restarted peer is noticed", peers.SequenceEqual(new byte[] { 77 }), "");
        }
        {
            var p = new Pair(4, 0.01, 0, false) { Cut = true };
            bool? done = null;
            p.A.Send(Packet(9, 1), ok => done = ok);
            p.Run(90, () => done.HasValue);
            Check("cut line reports failure", done == false && p.AtB.Count == 0, p.Seconds.ToString("0.0") + "s");
        }
        {
            // רעש שנשמע כמו דיבור: אסור שיתגלה בו צד שני.
            var link = new DataLink(1);
            int phantom = 0;
            link.Received += m => phantom++;
            link.PeerFound += m => phantom++;
            var random = new Random(2);
            double phase = 0, f = 300;
            for (int block = 0; block < 1500; block++)
            {
                if (block % 8 == 0) f = 150 + random.NextDouble() * 2500;
                link.Process(Enumerable.Range(0, 160).Select(i => Math.Sin(phase += 2 * Math.PI * f / 8000) * 0.4 + (random.NextDouble() - 0.5) * 0.2).ToArray());
            }
            Check("no phantom data in 30s of noise", phantom == 0, "");
        }
        Console.WriteLine(failures == 0 ? "ALL PASS" : failures + " FAILED");
        return failures == 0 ? 0 : 1;
    }
}
