// מקודד הדיבור הסלולרי GSM 6.10 שמובנה ב-Windows, הלוך ושוב. לבדיקות בלבד.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

class Gsm
{
    const int Samples = 320, Coded = 65;

    [StructLayout(LayoutKind.Sequential)]
    struct Header
    {
        public int Size, Status; public IntPtr User;
        public IntPtr Source; public int SourceLength, SourceUsed; public IntPtr SourceUser;
        public IntPtr Target; public int TargetLength, TargetUsed; public IntPtr TargetUser;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 15)] public int[] Reserved;
    }

    [DllImport("msacm32.dll")] static extern int acmStreamOpen(out IntPtr stream, IntPtr driver, byte[] source, byte[] target, IntPtr filter, IntPtr callback, IntPtr instance, int flags);
    [DllImport("msacm32.dll")] static extern int acmStreamPrepareHeader(IntPtr stream, IntPtr header, int flags);
    [DllImport("msacm32.dll")] static extern int acmStreamConvert(IntPtr stream, IntPtr header, int flags);

    static readonly byte[] Pcm = Format(1, 16000, 2, 16, null), Compressed = Format(0x31, 1625, Coded, 0, Samples);

    static byte[] Format(short tag, int bytesPerSecond, short align, short bits, int? extra)
    {
        var f = new List<byte>();
        f.AddRange(BitConverter.GetBytes(tag)); f.AddRange(BitConverter.GetBytes((short)1));
        f.AddRange(BitConverter.GetBytes(8000)); f.AddRange(BitConverter.GetBytes(bytesPerSecond));
        f.AddRange(BitConverter.GetBytes(align)); f.AddRange(BitConverter.GetBytes(bits));
        f.AddRange(BitConverter.GetBytes((short)(extra.HasValue ? 2 : 0)));
        if (extra.HasValue) f.AddRange(BitConverter.GetBytes((short)extra.Value));
        return f.ToArray();
    }

    class Stage
    {
        readonly IntPtr stream, header, source, target;
        readonly int sourceSize, targetSize;

        public Stage(byte[] from, byte[] to, int sourceSize, int targetSize)
        {
            this.sourceSize = sourceSize; this.targetSize = targetSize;
            Check(acmStreamOpen(out stream, IntPtr.Zero, from, to, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 4));
            source = Marshal.AllocHGlobal(sourceSize); target = Marshal.AllocHGlobal(targetSize);
            var h = new Header { Size = Marshal.SizeOf(typeof(Header)), Source = source, SourceLength = sourceSize, Target = target, TargetLength = targetSize, Reserved = new int[15] };
            header = Marshal.AllocHGlobal(h.Size);
            Marshal.StructureToPtr(h, header, false);
            Check(acmStreamPrepareHeader(stream, header, 0));
        }

        public byte[] Convert(byte[] data)
        {
            Marshal.Copy(data, 0, source, sourceSize);
            Check(acmStreamConvert(stream, header, 4)); // BLOCKALIGN
            var result = new byte[targetSize];
            Marshal.Copy(target, result, 0, targetSize);
            return result;
        }

        static void Check(int code) { if (code != 0) throw new Win32Exception("ACM " + code); }
    }

    readonly Stage encode = new Stage(Pcm, Compressed, Samples * 2, Coded), decode = new Stage(Compressed, Pcm, Coded, Samples * 2);
    readonly List<double> waiting = new List<double>();
    readonly Queue<double> ready = new Queue<double>(new double[Samples]);

    public double[] Pass(double[] x)
    {
        waiting.AddRange(x);
        while (waiting.Count >= Samples)
        {
            var bytes = new byte[Samples * 2];
            for (int i = 0; i < Samples; i++)
                BitConverter.GetBytes((short)(Math.Max(-1, Math.Min(1, waiting[i])) * 32000)).CopyTo(bytes, i * 2);
            waiting.RemoveRange(0, Samples);
            var back = decode.Convert(encode.Convert(bytes));
            for (int i = 0; i < Samples; i++) ready.Enqueue(BitConverter.ToInt16(back, i * 2) / 32000.0);
        }
        var y = new double[x.Length];
        for (int i = 0; i < y.Length; i++) y[i] = ready.Dequeue();
        return y;
    }
}
