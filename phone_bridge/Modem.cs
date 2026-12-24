// מודם צלילים לשיחת טלפון: מסגרת בייטים ← צלילים, וקליטה רציפה בכיוון ההפוך.
// הכול סביב 800Hz: מקודד סלולרי (נמדד ב-GSM 6.10) שומר היטב רק על התחום הנמוך,
// ושם היסטי פאזה של גל אחד עוברים מהר בהרבה מהחלפת צלילים.
using System;
using System.Collections.Generic;
using System.Linq;

class Rung
{
    public readonly int Baud, Points;
    public readonly bool Tones, Dense;

    // tones: כל סימן הוא צליל אחר. אחרת: היסט פאזה. dense: קוד תיקון 3/4 במקום 1/2.
    public Rung(int baud, int points, bool tones, bool dense) { Baud = baud; Points = points; Tones = tones; Dense = dense; }

    public int BitsPerSymbol { get { return Points == 2 ? 1 : 2; } }
    public int BitsPerSecond { get { return Baud * BitsPerSymbol * (Dense ? 3 : 2) / 4; } }
    public int SymbolLength { get { return Modem.SampleRate / Baud; } }
    public int CodedBits(int bytes) { int n = bytes * 8 + 6; return Dense ? n + (n + 2) / 3 : n * 2; }
    // בהיסטי פאזה יש סימן ייחוס בהתחלה.
    public int Symbols(int bytes) { return (CodedBits(bytes) + BitsPerSymbol - 1) / BitsPerSymbol + (Tones ? 0 : 1); }
}

static class Modem
{
    public const int SampleRate = 8000;
    public const int PreambleLength = SampleRate * 3 / 50;
    public const int Guard = SampleRate / 200;
    const int Wake = SampleRate * 3 / 50;
    const double Amplitude = 0.5, Carrier = 800;
    const int Check = 3;

    // גדלי המסגרות האפשריים, כולל 3 בייטים של CRC.
    public static readonly int[] FrameSizes = { 7, 12, 14, 16, 20, 28, 40, 52 };
    public const int MaxContent = 52 - Check;

    public static int Padding(int content) { return FrameSizes.First(s => s >= content + Check) - Check - content; }

    // מהאיטי והעמיד למהיר.
    public static readonly Rung[] Rungs =
    {
        new Rung(100, 4, true, false),
        new Rung(400, 2, false, false),
        new Rung(400, 4, false, false),
        new Rung(400, 4, false, true),
        new Rung(500, 4, false, true)
    };

    static double ToneOf(int t) { return 600 + 100 * t; }

    // צ'ירפ 450→1250Hz: שיא קורלציה חד, בתוך התחום שהמקודד שומר.
    public static readonly double[] Preamble = Enumerable.Range(0, PreambleLength).Select(i =>
    {
        double t = (double)i / SampleRate, duration = (double)PreambleLength / SampleRate;
        return Amplitude * Math.Sin(2 * Math.PI * (450 * t + 800 * t * t / (2 * duration)));
    }).ToArray();

    static int Gray(int v) { return v ^ (v >> 1); }

    static int Crc(byte[] data, int length)
    {
        // CRC-24; אורך המסגרת הוא חלק מהחישוב.
        int crc = 0xB704CE ^ length;
        for (int i = 0; i < length; i++)
        {
            crc ^= data[i] << 16;
            for (int b = 0; b < 8; b++) { crc <<= 1; if ((crc & 0x1000000) != 0) crc ^= 0x1864CFB; }
        }
        return crc & 0xFFFFFF;
    }

    // ---- קוד קונבולוציה, 64 מצבים ----

    static readonly int[] Outputs = Enumerable.Range(0, 128).Select(r => Parity(r & 0x79) | Parity(r & 0x5B) << 1).ToArray();

    static int Parity(int v) { v ^= v >> 4; v ^= v >> 2; v ^= v >> 1; return v & 1; }

    // בקצב הצפוף משמיטים שני ביטים מכל שישה.
    static bool Sent(Rung rung, int step, int output) { return !rung.Dense || step % 3 == 0 || (step % 3 == 1) == (output == 0); }

    // שזירה: ביטים סמוכים בקוד מתרחקים באוויר, כך שרעש קצר מתפזר.
    static int Stride(int count)
    {
        int s = (int)(count * 0.382) | 1;
        while (Divisor(s, count) != 1) s += 2;
        return s;
    }

    static int Divisor(int a, int b) { return b == 0 ? a : Divisor(b, a % b); }

    public static double[] Modulate(byte[] content, Rung rung)
    {
        int size = FrameSizes.First(s => s >= content.Length + Check);
        var frame = new byte[size];
        content.CopyTo(frame, 0);
        int crc = Crc(frame, size - Check);
        for (int i = 0; i < Check; i++) frame[size - 1 - i] = (byte)(crc >> 8 * i);

        int count = rung.CodedBits(size), stride = Stride(count), at = 0, register = 0;
        var air = new int[count];
        for (int step = 0; step < size * 8 + 6; step++)
        {
            int bit = step < size * 8 ? frame[step / 8] >> (7 - step % 8) & 1 : 0;
            register = register >> 1 | bit << 6;
            for (int o = 0; o < 2; o++)
                if (Sent(rung, step, o)) air[(int)((long)at++ * stride % count)] = Outputs[register] >> o & 1;
        }

        var signal = new List<double>();
        // צליל מקדים: הרשת חותכת את תחילת הקול אחרי שקט, ועדיף שתחתוך אותו.
        for (int i = 0; i < Wake; i++)
            signal.Add(Amplitude * Math.Min(1, i / 160.0) * Math.Sin(2 * Math.PI * Carrier * i / SampleRate));
        signal.AddRange(new double[Guard]);
        signal.AddRange(Preamble);
        signal.AddRange(new double[Guard]);

        int per = rung.BitsPerSymbol, length = rung.SymbolLength, first = rung.Tones ? 0 : 1;
        double phase = 0;
        for (int s = 0; s < rung.Symbols(size); s++)
        {
            int value = 0;
            for (int b = 0; b < per && s >= first; b++)
            {
                int i = (s - first) * per + b;
                if (i < count) value |= air[i] << b;
            }
            int point = Enumerable.Range(0, rung.Points).First(p => Gray(p) == value);
            if (!rung.Tones && s >= first) phase += Turn(rung, point);
            for (int n = 0; n < length; n++)
            {
                if (rung.Tones)
                {
                    signal.Add(Amplitude * Math.Sin(phase));
                    phase += 2 * Math.PI * ToneOf(point) / SampleRate;
                }
                else signal.Add(Amplitude * Math.Min(1, Math.Min(n + 0.5, length - n - 0.5) / 6) * Math.Cos(2 * Math.PI * Carrier * (s * length + n) / SampleRate + phase));
            }
        }
        return signal.ToArray();
    }

    static double Turn(Rung rung, int point) { return 2 * Math.PI * point / rung.Points + (rung.Points == 2 ? 0 : Math.PI / 4); }

    // עוצמת תדר אחד בחלון (Goertzel).
    static double Magnitude(double[] x, int start, int length, double coefficient)
    {
        double s1 = 0, s2 = 0;
        for (int i = start; i < start + length; i++)
        {
            double s0 = x[i] + coefficient * s1 - s2;
            s2 = s1;
            s1 = s0;
        }
        return Math.Sqrt(Math.Max(0, s1 * s1 + s2 * s2 - coefficient * s1 * s2));
    }

    // לכל סימן: מידת ההתאמה לכל אחת מהאפשרויות. clarity משמש לבחירת התזמון המדויק.
    static double[][] Listen(double[] x, int start, Rung rung, int count, out double clarity)
    {
        int length = rung.SymbolLength, points = rung.Points;
        clarity = 0;
        var levels = new List<double[]>();
        double lastRe = 0, lastIm = 0, total = 1e-9;
        for (int s = 0; s < count; s++)
        {
            var level = new double[points];
            int from = start + s * length;
            if (rung.Tones)
            {
                double sum = 1e-9;
                for (int t = 0; t < points; t++) sum += level[t] = Magnitude(x, from + 4, length - 8, 2 * Math.Cos(2 * Math.PI * ToneOf(t) / SampleRate));
                for (int t = 0; t < points; t++) level[t] /= sum;
                clarity += level.Max();
                levels.Add(level);
                continue;
            }
            double re = 0, im = 0;
            for (int n = 2; n < length - 2; n++)
            {
                double a = 2 * Math.PI * Carrier * (s * length + n) / SampleRate;
                re += x[from + n] * Math.Cos(a);
                im -= x[from + n] * Math.Sin(a);
            }
            if (s > 0)
            {
                double dRe = re * lastRe + im * lastIm, dIm = im * lastRe - re * lastIm;
                for (int p = 0; p < points; p++) level[p] = dRe * Math.Cos(Turn(rung, p)) + dIm * Math.Sin(Turn(rung, p));
                total += Math.Sqrt(dRe * dRe + dIm * dIm);
                clarity += level.Max() * 2 - Math.Sqrt(dRe * dRe + dIm * dIm);
                levels.Add(level);
            }
            lastRe = re;
            lastIm = im;
        }
        if (!rung.Tones) foreach (var level in levels) for (int p = 0; p < points; p++) level[p] *= levels.Count / total;
        return levels.ToArray();
    }

    // מפענח מסגרת שמתחילה סביב at; null כשה-CRC אינו מתאים (רעש, קצב אחר או גודל אחר).
    public static byte[] Demodulate(double[] x, int at, Rung rung, int size)
    {
        int symbols = rung.Symbols(size), reach = 16;
        double[][] best = null;
        double bestClarity = double.MinValue;
        for (int shift = -reach; shift <= reach; shift += 2)
        {
            int start = at + shift;
            if (start < 0 || start + symbols * rung.SymbolLength > x.Length) continue;
            double clarity;
            var levels = Listen(x, start, rung, symbols, out clarity);
            if (clarity > bestClarity) { bestClarity = clarity; best = levels; }
        }
        if (best == null) return null;

        int count = rung.CodedBits(size), stride = Stride(count), per = rung.BitsPerSymbol;
        var soft = new double[count];
        for (int i = 0; i < count; i++)
        {
            var level = best[i / per];
            double one = double.MinValue, zero = double.MinValue;
            for (int p = 0; p < level.Length; p++)
                if ((Gray(p) >> i % per & 1) == 1) one = Math.Max(one, level[p]);
                else zero = Math.Max(zero, level[p]);
            soft[i] = one - zero;
        }

        // ויטרבי: המסלול הסביר ביותר לפי מידת הביטחון בכל ביט.
        int steps = size * 8 + 6, taken = 0;
        var score = Enumerable.Repeat(-1e9, 64).ToArray();
        score[0] = 0;
        var from = new byte[steps, 64];
        for (int step = 0; step < steps; step++)
        {
            double a = Sent(rung, step, 0) ? soft[(int)((long)taken++ * stride % count)] : 0;
            double b = Sent(rung, step, 1) ? soft[(int)((long)taken++ * stride % count)] : 0;
            var next = new double[64];
            for (int state = 0; state < 64; state++)
            {
                // המצב החדש הוא ששת הביטים האחרונים; הקודם נבדל בביט הישן ביותר.
                double top = double.MinValue;
                for (int old = 0; old < 2; old++)
                {
                    int register = state << 1 | old, o = Outputs[register];
                    double s = score[register & 63] + ((o & 1) == 1 ? a : -a) + ((o & 2) == 2 ? b : -b);
                    if (s > top) { top = s; from[step, state] = (byte)(register & 63); }
                }
                next[state] = top;
            }
            score = next;
        }
        var frame = new byte[size];
        for (int step = steps - 1, state = 0; step >= 0; step--)
        {
            if (step < size * 8) frame[step / 8] |= (byte)((state >> 5) << (7 - step % 8));
            state = from[step, state];
        }
        int crc = frame[size - 3] << 16 | frame[size - 2] << 8 | frame[size - 1];
        return Crc(frame, size - Check) == crc ? frame.Take(size - Check).ToArray() : null;
    }
}

// קליטה רציפה: מקבל מקטעי שמע בכל גודל ומחזיר מסגרות שהושלמו.
class Receiver
{
    class Attempt { public Rung Rung; public int Size, Length; }

    static readonly Attempt[] Attempts = Modem.Rungs.SelectMany(r => Modem.FrameSizes.Select(s =>
        new Attempt { Rung = r, Size = s, Length = r.Symbols(s) * r.SymbolLength })).OrderBy(a => a.Length).ToArray();
    const int Margin = 32;
    static readonly double Reference = Modem.Preamble.Sum(v => v * v);

    class Pending { public long Start; public int Next; }

    readonly List<double> buffer = new List<double>();
    readonly List<Pending> pending = new List<Pending>();
    long origin;            // מיקום הדגימה הראשונה במאגר
    long next;              // הפתיח הבא לבדיקה
    double energy = -1;
    long peakAt = -1, decodedEnd;
    double peak;

    // הצד השני כנראה באמצע שידור, של מסגרת שאורכה לכל היותר longest דגימות.
    public bool Busy(int longest)
    {
        long end = origin + buffer.Count;
        return pending.Any(p => end - p.Start < longest);
    }

    public List<byte[]> Feed(double[] x)
    {
        var frames = new List<byte[]>();
        buffer.AddRange(x);
        long end = origin + buffer.Count;
        const int n = Modem.PreambleLength;
        var data = buffer.ToArray();

        for (; next + n < end; next++)
        {
            int at = (int)(next - origin);
            if (energy < 0)
            {
                energy = 0;
                for (int i = 0; i < n; i++) energy += data[at + i] * data[at + i];
            }
            double score = 0;
            // סף עוצמה: בשקט הנרמול הופך שאריות לשיא מדומה.
            if (energy > 1e-3)
            {
                double dot = 0;
                for (int i = 0; i < n; i++) dot += data[at + i] * Modem.Preamble[i];
                score = Math.Abs(dot) / Math.Sqrt(energy * Reference);
            }
            energy = next % 4000 == 0 ? -1 : Math.Max(0, energy + data[at + n] * data[at + n] - data[at] * data[at]);
            if (score > 0.35 && score > peak) { peak = score; peakAt = next; }
            if (peakAt >= 0 && next - peakAt > 240)
            {
                long start = peakAt + n + Modem.Guard;
                // שיא בתוך מסגרת שכבר פוענחה הוא צליל נתונים, גם אם התגלה רק אחריה.
                if (start >= decodedEnd) pending.Add(new Pending { Start = start });
                peakAt = -1;
                peak = 0;
            }
        }

        foreach (var p in pending.ToArray())
        {
            if (!pending.Contains(p)) continue;
            while (p.Next < Attempts.Length && p.Start + Attempts[p.Next].Length + Margin <= end)
            {
                var attempt = Attempts[p.Next++];
                int from = (int)(p.Start - origin) - Margin;
                if (from < 0) continue;
                var frame = Modem.Demodulate(data.Skip(from).Take(attempt.Length + 2 * Margin).ToArray(), Margin, attempt.Rung, attempt.Size);
                if (frame == null) continue;
                frames.Add(frame);
                // פתיחים שנמצאו בתוך מסגרת שפוענחה הם צלילי נתונים.
                decodedEnd = p.Start + attempt.Length;
                pending.RemoveAll(q => q.Start < decodedEnd);
                break;
            }
            if (p.Next >= Attempts.Length) pending.Remove(p);
        }

        long keep = Math.Min(next, pending.Count == 0 ? next : pending.Min(p => p.Start) - 2 * Margin);
        if (keep - origin > 8000)
        {
            buffer.RemoveRange(0, (int)(keep - origin));
            origin = keep;
        }
        return frames;
    }
}
