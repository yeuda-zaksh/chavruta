// הטלפון עצמו: חיבור כדיבורית, מצב השיחה, והשמע שלה.
//
// רק שיחה שהתוסף חייג או הקצה לסנכרון (mine) מועברת למחשב ונושאת צלילים.
// בכל שיחה אחרת הטלפון מתנהג כרגיל, והדגימות שלה, אם מגיעות, נזרקות.
using System;
using System.Diagnostics;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Windows.ApplicationModel.Calls;
using Windows.Devices.Enumeration;
using Windows.Security.Authorization.AppCapabilityAccess;

class PhoneSession
{
    readonly Companion companion;
    readonly object gate = new object();

    PhoneLineTransportDevice device;
    PhoneLine line;
    string connection = "starting", reported;
    int attempt;

    volatile bool mine, seen, blocked;
    volatile DataLink link;
    int mineSince, lastSign;
    int lastSample = Environment.TickCount - 60000;

    public PhoneSession(Companion companion)
    {
        this.companion = companion;
        companion.Command += OnCommand;
    }

    public void Run()
    {
        try
        {
            var access = AppCapability.Create("microphone").RequestAccessAsync().AsTask().Result;
            Log.Write("microphone: " + access);
        }
        catch (Exception e) { Log.Write("microphone: " + e.GetBaseException().Message); }

        new Thread(AudioLoop) { IsBackground = true, Priority = ThreadPriority.AboveNormal }.Start();
        int nextConnect = Environment.TickCount;
        do
        {
            try
            {
                if (line == null && Environment.TickCount - nextConnect >= 0)
                {
                    string before = connection;
                    connection = Connect().Result ?? "ready";
                    if (connection != before) Log.Write("connection: " + connection);
                    nextConnect = Environment.TickCount + 5000;
                }
                Refresh();
            }
            catch (Exception e)
            {
                Log.Write("phone: " + e.GetBaseException().Message);
                line = null;
                nextConnect = Environment.TickCount + 5000;
            }
        } while (!companion.Closed.WaitOne(500));

        // המתאם נסגר: לא משאירים שיחה פתוחה שאיש אינו שולט בה.
        try { if (mine) HangUp(); } catch (Exception) { }
    }

    // null כשהחיבור הצליח, אחרת המצב שהתוסף מציג.
    async Task<string> Connect()
    {
        var found = await DeviceInformation.FindAllAsync(PhoneLineTransportDevice.GetDeviceSelector(PhoneLineTransport.Bluetooth)).AsTask().ConfigureAwait(false);
        if (found.Count == 0) return "nophone";
        // כמה טלפונים מותאמים: מנסים אותם בזה אחר זה, עד שאחד מתחבר.
        var paired = found[attempt++ % found.Count];
        Log.Write("connecting to paired phone " + (1 + (attempt - 1) % found.Count) + " of " + found.Count);
        device = PhoneLineTransportDevice.FromId(paired.Id);
        var access = await device.RequestAccessAsync().AsTask().ConfigureAwait(false);
        if (access != DeviceAccessStatus.Allowed) return "busy";
        if (!device.IsRegistered()) device.RegisterApp();
        if (!await device.ConnectAsync().AsTask().ConfigureAwait(false)) return "unreachable";
        var store = await PhoneCallManager.RequestStoreAsync().AsTask().ConfigureAwait(false);
        var id = await store.GetDefaultLineAsync().AsTask().ConfigureAwait(false);
        if (id == Guid.Empty) return "nophone";
        line = await PhoneLine.FromIdAsync(id).AsTask().ConfigureAwait(false);
        return line == null ? "nophone" : null;
    }

    PhoneCall Call()
    {
        return line == null ? null : line.GetAllActivePhoneCalls().AllActivePhoneCalls
            .FirstOrDefault(c => c.Status != PhoneCallStatus.Ended && c.Status != PhoneCallStatus.Lost);
    }

    bool Sounding { get { return Environment.TickCount - lastSample < 4000; } }

    void Refresh()
    {
        var call = Call();
        bool sounding = Sounding;
        if (call != null || sounding) { lastSign = Environment.TickCount; if (mine) seen = true; }
        lock (gate)
        {
            // השיחה הסתיימה, או שהחיוג לא הצליח.
            if (mine && (seen ? Environment.TickCount - lastSign > 3000 : Environment.TickCount - mineSince > 45000)) Release();
        }
        if (mine && call != null && call.Status == PhoneCallStatus.Talking && call.AudioDevice != PhoneCallAudioDevice.LocalDevice)
            Log.Write("audio to pc: " + call.ChangeAudioDevice(PhoneCallAudioDevice.LocalDevice));

        string state;
        if (blocked) state = "microphone";
        else if (call == null && !sounding) state = mine ? "dialing" : line == null ? connection : Wasapi.Phone(Wasapi.Capture) == null ? "nophone" : "ready";
        else if (call != null && call.Status == PhoneCallStatus.Incoming) state = "ringing";
        else if (!mine) state = "othercall";
        else state = sounding && (call == null || call.Status == PhoneCallStatus.Talking) ? "incall" : "dialing";
        if (state == reported) return;
        reported = state;
        companion.Send("state " + state);
    }

    void Claim()
    {
        lock (gate)
        {
            mine = true;
            seen = false;
            link = null;
            mineSince = lastSign = Environment.TickCount;
        }
    }

    void Release()
    {
        mine = seen = false;
        link = null;
    }

    void HangUp()
    {
        var call = Call();
        if (call != null) call.End();
        lock (gate) Release();
    }

    void OnCommand(string text)
    {
        if (text.StartsWith("send ")) { companion.Forward(link, text); return; }
        if (text == "hangup") HangUp();
        else if (text == "use")
        {
            var call = Call();
            if (call == null && !Sounding) return;
            Claim();
            if (call != null && call.Status == PhoneCallStatus.Incoming) Log.Write("accept: " + call.AcceptIncoming());
        }
        else if (text.StartsWith("dial ") && line != null && Call() == null)
        {
            Claim();
            line.Dial(text.Substring(5), "חברותא");
        }
    }

    void AudioLoop()
    {
        string lastError = null;
        while (!companion.Closed.WaitOne(0))
        {
            try
            {
                var input = Wasapi.Phone(Wasapi.Capture);
                var output = Wasapi.Phone(Wasapi.Render);
                if (input != null && output != null)
                {
                    Wasapi.Duplex(input.Id, output.Id, Audio, companion.Closed, () => blocked = false);
                    lastError = null;
                }
            }
            catch (Exception e)
            {
                // ההתקן מתחלף כשהטלפון מתנתק או כשהשיחה מתחילה; מנסים שוב.
                if (e.Message != lastError) Log.Write("audio: 0x" + e.HResult.ToString("X8"));
                lastError = e.Message;
                blocked = e.HResult == unchecked((int)0x80070005);
            }
            companion.Closed.WaitOne(1000);
        }
    }

    double[] Audio(double[] x)
    {
        lastSample = Environment.TickCount;
        DataLink current;
        lock (gate)
        {
            // בזמן צלצול עוד אין מי שיענה, אבל הקו כבר משמיע; reported מתעדכן כשענו.
            if (!mine || reported != "incall") return new double[x.Length];
            current = link ?? (link = companion.NewLink());
        }
        return current.Process(x);
    }
}
