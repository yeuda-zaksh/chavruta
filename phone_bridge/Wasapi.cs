// שמע דרך WASAPI. winmm אינו מציג את התקני ה-Hands-Free HF של הטלפון, גם כשהם פעילים.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

class AudioDevice
{
    public string Id;
    public string Name;
}

static class Wasapi
{
    public const int Render = 0, Capture = 1;
    const int Active = 1;
    const int ConvertFormat = unchecked((int)0x88000000); // AUTOCONVERTPCM | SRC_DEFAULT_QUALITY

    [StructLayout(LayoutKind.Sequential, Pack = 2)]
    public struct WaveFormat
    {
        public short Tag, Channels;
        public int Rate, BytesPerSecond;
        public short BlockAlign, Bits, Extra;
    }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEnumerator
    {
        IntPtr EnumAudioEndpoints(int flow, int state);
        IDevice GetDefaultAudioEndpoint(int flow, int role);
        IDevice GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice
    {
        [return: MarshalAs(UnmanagedType.IUnknown)] object Activate([MarshalAs(UnmanagedType.LPStruct)] Guid iid, int context, IntPtr parameters);
        IntPtr OpenPropertyStore(int access);
        [return: MarshalAs(UnmanagedType.LPWStr)] string GetId();
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioClient
    {
        void Initialize(int mode, int flags, long duration, long period, ref WaveFormat format, IntPtr session);
        int GetBufferSize();
        long GetStreamLatency();
        int GetCurrentPadding();
        [PreserveSig] int IsFormatSupported(int mode, ref WaveFormat format, out IntPtr closest);
        IntPtr GetMixFormat();
        void GetDevicePeriod(out long normal, out long minimum);
        void Start();
        void Stop();
        void Reset();
        void SetEventHandle(IntPtr handle);
        [return: MarshalAs(UnmanagedType.IUnknown)] object GetService([MarshalAs(UnmanagedType.LPStruct)] Guid iid);
    }

    [ComImport, Guid("F294ACFC-3146-4483-A7BF-ADDCA7C260E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IRenderClient
    {
        IntPtr GetBuffer(int frames);
        void ReleaseBuffer(int frames, int flags);
    }

    [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ICaptureClient
    {
        void GetBuffer(out IntPtr data, out int frames, out int flags, out long position, out long time);
        void ReleaseBuffer(int frames);
        int GetNextPacketSize();
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEndpointVolume
    {
        void RegisterControlChangeNotify(IntPtr notify);
        void UnregisterControlChangeNotify(IntPtr notify);
        int GetChannelCount();
        void SetMasterVolumeLevel(float level, IntPtr context);
        void SetMasterVolumeLevelScalar(float level, IntPtr context);
        float GetMasterVolumeLevel();
        float GetMasterVolumeLevelScalar();
        void SetChannelVolumeLevel(int channel, float level, IntPtr context);
        void SetChannelVolumeLevelScalar(int channel, float level, IntPtr context);
        float GetChannelVolumeLevel(int channel);
        float GetChannelVolumeLevelScalar(int channel);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, IntPtr context);
        [return: MarshalAs(UnmanagedType.Bool)] bool GetMute();
    }

    static IEnumerator Devices()
    {
        return (IEnumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")));
    }

    // ההתקן שדרכו שמע השיחה עובר מהטלפון ואליו; null כשאין טלפון.
    // Windows מסתיר אותו מכל רשימות ההתקנים, ולכן המזהה נקרא מהרישום ונפתח ישירות.
    public static AudioDevice Phone(int flow)
    {
        string path = @"SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\" + (flow == Render ? "Render" : "Capture");
        using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
        using (var all = machine.OpenSubKey(path))
            foreach (string guid in all.GetSubKeyNames())
                using (var device = all.OpenSubKey(guid))
                using (var properties = device.OpenSubKey("Properties"))
                {
                    if (properties == null || !Equals(device.GetValue("DeviceState"), Active)) continue;
                    string name = properties.GetValue("{b3f8fa53-0004-438e-9003-51a46e139bfc},6") as string;
                    if (name == null || !name.Contains("Hands-Free HF")) continue;
                    return new AudioDevice { Id = "{0.0." + flow + ".00000000}." + guid, Name = name };
                }
        return null;
    }

    static IAudioClient Open(string id)
    {
        var format = new WaveFormat { Tag = 1, Channels = 1, Rate = Modem.SampleRate, BytesPerSecond = Modem.SampleRate * 2, BlockAlign = 2, Bits = 16 };
        var client = (IAudioClient)Devices().GetDevice(id).Activate(typeof(IAudioClient).GUID, 23, IntPtr.Zero);
        client.Initialize(0, ConvertFormat, 2000000, 0, ref format, IntPtr.Zero); // מאגר של 200ms
        return client;
    }

    // מריץ את process על כל מקטע שנקלט ומשמיע את מה שהוא מחזיר, עד ש-stop נדלק. tick נקרא בכל סיבוב.
    // הקליטה היא השעון של כל התקשורת.
    public static void Duplex(string captureId, string renderId, Func<double[], double[]> process, WaitHandle stop, Action tick)
    {
        var input = Open(captureId);
        var output = Open(renderId);
        var capture = (ICaptureClient)input.GetService(typeof(ICaptureClient).GUID);
        var render = (IRenderClient)output.GetService(typeof(IRenderClient).GUID);
        int capacity = output.GetBufferSize();
        var waiting = new Queue<double>();
        try
        {
            input.Start();
            output.Start();
            while (!stop.WaitOne(10))
            {
                tick();
                while (capture.GetNextPacketSize() > 0)
                {
                    IntPtr data; int frames, flags; long position, time;
                    capture.GetBuffer(out data, out frames, out flags, out position, out time);
                    var pcm = new short[frames];
                    if ((flags & 2) == 0) Marshal.Copy(data, pcm, 0, frames);
                    capture.ReleaseBuffer(frames);
                    var x = new double[frames];
                    for (int i = 0; i < frames; i++) x[i] = pcm[i] / 32768.0;
                    foreach (double v in process(x)) waiting.Enqueue(v);
                }
                int free = Math.Min(capacity - output.GetCurrentPadding(), waiting.Count);
                if (free > 0)
                {
                    var pcm = new short[free];
                    for (int i = 0; i < free; i++) pcm[i] = (short)(Math.Max(-1, Math.Min(1, waiting.Dequeue())) * 32767);
                    var buffer = render.GetBuffer(free);
                    Marshal.Copy(pcm, 0, buffer, free);
                    render.ReleaseBuffer(free, 0);
                }
            }
        }
        finally
        {
            try { input.Stop(); } catch (COMException) { }
            try { output.Stop(); } catch (COMException) { }
            Marshal.ReleaseComObject(input);
            Marshal.ReleaseComObject(output);
        }
    }

    // משתיק או מחזיר את המיקרופון של המחשב; מחזיר את המצב הקודם.
    public static bool MuteMicrophone(bool mute)
    {
        var device = Devices().GetDefaultAudioEndpoint(Capture, 2);
        var volume = (IEndpointVolume)device.Activate(typeof(IEndpointVolume).GUID, 23, IntPtr.Zero);
        bool before = volume.GetMute();
        volume.SetMute(mute, IntPtr.Zero);
        return before;
    }
}
