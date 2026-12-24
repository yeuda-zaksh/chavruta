// שני מתאמים אמיתיים בשיחה מדומה, בזמן אמת, דרך מקודד הדיבור של הטלפון. לבדיקה בלי טלפון.
using System;
using System.Diagnostics;
using System.Threading;

static class Simulation
{
    public static void Run(string[] a)
    {
        var sides = new[] { new Companion(int.Parse(a[0]), a[1]), new Companion(int.Parse(a[2]), a[3]) };
        var links = new DataLink[2];
        var gate = new object();
        for (int i = 0; i < 2; i++)
        {
            int me = i, other = 1 - i;
            sides[me].Command += line =>
            {
                lock (gate)
                {
                    if (line.StartsWith("send ")) sides[me].Forward(links[me], line);
                    else if (line.StartsWith("dial ")) { sides[me].Send("state dialing"); sides[other].Send("state ringing"); }
                    else if (line == "use")
                        for (int k = 0; k < 2; k++) { links[k] = sides[k].NewLink(); sides[k].Send("state incall"); }
                    else if (line == "hangup")
                        for (int k = 0; k < 2; k++) { links[k] = null; sides[k].Send("state ready"); }
                }
            };
            sides[me].Send("state ready");
            sides[me].Start();
        }
        var ab = new LineSimulator(1, 0.01, 0.003, 250, true);
        var ba = new LineSimulator(2, 0.01, 0.003, 250, true);
        var toA = new double[160];
        var clock = Stopwatch.StartNew();
        for (long block = 0; WaitHandle.WaitAny(new WaitHandle[] { sides[0].Closed, sides[1].Closed }, 0) == WaitHandle.WaitTimeout; block++)
        {
            while (clock.ElapsedMilliseconds < block * 20) Thread.Sleep(2);
            lock (gate)
            {
                if (links[0] == null) continue;
                var fromA = ab.Pass(links[0].Process(toA));
                toA = ba.Pass(links[1].Process(fromA));
            }
        }
        foreach (var side in sides) side.Dispose();
    }
}
