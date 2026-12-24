// קו טלפון מדומה, לכיוון אחד: פס צר, דחיסת μ-law, רעש, השהיה, קיטועים וחיתוך תחילת הקול.
// עם cellular השמע עובר גם במקודד הדיבור הסלולרי GSM.
using System;
using System.Collections.Generic;
using System.Linq;

class LineSimulator
{
    readonly Random random;
    readonly double noise, dropout;
    readonly Queue<double> delay;
    double low, high, previous;
    readonly Gsm gsm;
    int silence = 8000, muted, lost;

    public LineSimulator(int seed, double noise, double dropout, int delayMs, bool cellular)
    {
        if (cellular) gsm = new Gsm();
        random = new Random(seed);
        this.noise = noise;
        this.dropout = dropout;
        delay = new Queue<double>(new double[delayMs * 8]);
    }

    public double[] Pass(double[] x)
    {
        var y0 = x.Select(v =>
        {
            // אחרי שקט ממושך הרשת בולעת את 60 האלפיות הראשונות.
            if (Math.Abs(v) < 1e-4) { if (++silence > 1600) muted = 480; }
            else { silence = 0; if (muted > 0) { muted--; v = 0; } }

            high = 0.8 * (high + v - previous);
            previous = v;
            low += 0.8 * (high - low);
            double y = low * 0.6 + (random.NextDouble() - 0.5) * 2 * noise;

            if (random.NextDouble() < dropout / 160) lost = 160;
            if (lost > 0) { lost--; y = 0; }

            y = Math.Max(-1, Math.Min(1, y));
            double code = Math.Round(Math.Sign(y) * Math.Log(1 + 255 * Math.Abs(y)) / Math.Log(256) * 127) / 127;
            delay.Enqueue(Math.Sign(code) * (Math.Pow(256, Math.Abs(code)) - 1) / 255);
            return delay.Dequeue();
        }).ToArray();
        return gsm == null ? y0 : gsm.Pass(y0);
    }
}
