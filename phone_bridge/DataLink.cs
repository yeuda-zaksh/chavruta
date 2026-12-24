// העברת מנות בתים דרך שיחה: חלוקה למקטעים, אישור קבלה, שליחה חוזרת ומציאת הקצב המהיר שעובר.
// אין כאן חוטים ואין שעון: Process מקבל שמע נכנס ומחזיר שמע יוצא באותו אורך,
// והזמן נמדד בדגימות. לכן אותו קוד רץ גם בשיחה אמיתית וגם בבדיקות.
using System;
using System.Collections.Generic;
using System.Linq;

class DataLink
{
    class Outgoing
    {
        public byte[] Bytes;
        public byte Sequence;
        public int Parts, PartsDone;
        public Action<bool> Done;
    }

    const int Data = 1, Ack = 2, Ping = 3, Probe = 4, Whole = 5;
    const int Header = 4, PartBytes = Modem.MaxContent - Header, MaxParts = 15, Tries = 6;
    const int Second = Modem.SampleRate, Quiet = 1; // Quiet: הקצב שבו מחפשים את הצד השני
    public const int MaxBytes = PartBytes * MaxParts;

    public event Action<byte[]> Received = delegate { };
    // מחשב נשמע בצד השני, לראשונה או אחרי שהופעל מחדש. כל מה שהוא ידע קודם אבד.
    public event Action<byte> PeerFound = delegate { };
    public event Action<int> RateChanged = delegate { };

    readonly object gate = new object();
    readonly byte id;
    readonly Receiver receiver = new Receiver();
    readonly List<Outgoing> outbox = new List<Outgoing>();
    readonly Queue<byte[]> acks = new Queue<byte[]>();
    readonly Dictionary<int, byte[][]> partial = new Dictionary<int, byte[][]>();
    readonly List<int> finished = new List<int>();
    readonly List<Action> events = new List<Action>();

    double[] playing;
    int position, peer = -1;
    bool playingAck, pinging, probed, timed;
    long now, deadline = -1, nextPing, nextProbe, sentAt, roundTrip = Second * 5 / 2;
    int tries, successes, rate = 2, ceiling = Modem.Rungs.Length - 1, probing = -1, probeAt = 2, reported;
    byte sequence, waitingSequence, waitingPart;

    public DataLink(byte id)
    {
        this.id = id;
        sequence = (byte)(id * 7);
        nextPing = Second + id * 20;
    }

    public int BitsPerSecond { get { return Modem.Rungs[rate].BitsPerSecond; } }

    // done נקרא פעם אחת: true כשכל המקטעים אושרו.
    public void Send(byte[] bytes, Action<bool> done)
    {
        if (bytes.Length == 0 || bytes.Length > MaxBytes) throw new ArgumentException("אורך המנה");
        lock (gate)
            outbox.Add(new Outgoing { Bytes = bytes, Sequence = ++sequence, Parts = (bytes.Length + PartBytes - 1) / PartBytes, Done = done });
    }

    public double[] Process(double[] input)
    {
        var output = new double[input.Length];
        Action[] due;
        lock (gate)
        {
            foreach (var frame in receiver.Feed(input)) Handle(frame);
            for (int i = 0; i < output.Length; i++, now++)
            {
                if (playing == null) Next();
                if (playing == null) { now += output.Length - i; break; }
                output[i] = playing[position++];
                if (position < playing.Length) continue;
                playing = null;
                if (!playingAck) { sentAt = now; deadline = now + roundTrip + Second * 4 / 10; }
            }
            if (reported != BitsPerSecond && probed)
            {
                int value = reported = BitsPerSecond;
                events.Add(() => RateChanged(value));
            }
            due = events.ToArray();
            events.Clear();
        }
        // האירועים יוצאים מחוץ לנעילה, כדי שמאזין יוכל לקרוא ל-Send.
        foreach (var e in due) e();
        return output;
    }

    // הצד השני משדר בקצב דומה לשלנו, עד שתי דרגות מתחתיו.
    int LongestReply
    {
        get
        {
            var rung = Modem.Rungs[Math.Max(0, rate - 2)];
            return rung.Symbols(Modem.FrameSizes.Last()) * rung.SymbolLength;
        }
    }

    void Next()
    {
        if (acks.Count > 0)
        {
            // אישור שאבד עולה שידור שלם, ולכן הוא נשלח מדרגה אחת מתחת לקצב שעובד.
            Play(Modem.Modulate(acks.Dequeue(), Modem.Rungs[peer >= 0 && !pinging ? Math.Max(0, Math.Min(rate - 1, 2)) : Quiet]), true);
            return;
        }
        if (deadline >= 0)
        {
            if (now < deadline || (receiver.Busy(LongestReply) && now < deadline + Second * 6)) return;
            deadline = -1;
            Missed();
        }
        pinging = false;
        if (outbox.Count > 0)
        {
            probing = -1;
            var m = outbox[0];
            var body = m.Bytes.Skip(m.PartsDone * PartBytes).Take(PartBytes).ToArray();
            waitingSequence = m.Sequence;
            waitingPart = (byte)m.PartsDone;
            Transmit(m.Parts == 1 ? Whole : Data, (byte)(m.PartsDone << 4 | m.Parts), body, rate);
        }
        else if (peer < 0 && now >= nextPing)
        {
            // עד שמישהו עונה בודקים מדי פעם אם יש בצד השני מחשב, לסירוגין גם בקצב העמיד ביותר.
            nextPing = now + Second * 6;
            pinging = true;
            waitingSequence = ++sequence;
            waitingPart = 0;
            Transmit(Ping, 0, new byte[0], sequence % 3 == 0 ? 0 : Quiet);
        }
        else if (peer >= 0 && !probed && now >= nextProbe)
        {
            // כל עוד אין מה לשלוח, מגששים כלפי מעלה עם מסגרת בגודל של הודעה.
            probing = probeAt;
            waitingSequence = ++sequence;
            waitingPart = 0;
            Transmit(Probe, 0, Enumerable.Range(0, 18).Select(i => (byte)(i * 73 + sequence)).ToArray(), probing);
        }
    }

    // הבייט הראשון: סוג, וכמה אפסים המודם מוסיף בסוף כדי להגיע לגודל מסגרת.
    void Transmit(int type, byte part, byte[] body, int rung)
    {
        // מנה שלמה במקטע אחד, כמו מעבר דף, חוסכת את הבייט של מספר המקטע.
        int header = type == Whole ? Header - 1 : Header, length = header + body.Length;
        var head = new[] { (byte)(type | Modem.Padding(length) << 4), id, waitingSequence, part }.Take(header);
        Play(Modem.Modulate(head.Concat(body).ToArray(), Modem.Rungs[rung]), false);
    }

    void Play(double[] signal, bool ack)
    {
        playing = signal;
        position = 0;
        playingAck = ack;
    }

    void Missed()
    {
        if (probing >= 0)
        {
            // נכשל פעמיים באותו קצב: זה הגבול של השיחה הזו.
            if (++tries < 2) return;
            tries = 0;
            rate = ceiling = Math.Max(0, probing - 1);
            probed = probing > 2 || probing == 0;
            probeAt = probing - 1;
            probing = -1;
            return;
        }
        if (outbox.Count == 0) return;
        successes = 0;
        // קצב שנכשל נחסם עד שתצטבר סדרת הצלחות.
        if (rate > 0) ceiling = --rate;
        if (++tries < Tries) return;
        tries = 0;
        var m = outbox[0];
        outbox.RemoveAt(0);
        events.Add(() => m.Done(false));
    }

    void Acknowledged()
    {
        // לפי מה שנמדד בשיחה הזו: המתנה ארוכה מדי מעכבת כל הודעה שנפגעה ברעש.
        long measured = now - sentAt;
        roundTrip = Math.Max(Second * 6 / 10, Math.Min(Second * 4, timed ? Math.Max(measured, (roundTrip * 3 + measured) / 4) : measured));
        timed = true;
        deadline = -1;
        tries = 0;
        if (probing >= 0)
        {
            rate = Math.Max(rate, probing);
            // אם כבר ירדנו לקצב נמוך והוא עבר, אין טעם לנסות שוב את מה שנכשל.
            probed = ++probeAt > ceiling;
            probing = -1;
            return;
        }
        if (outbox.Count == 0) return;
        var m = outbox[0];
        if (m.Sequence != waitingSequence) return;
        successes++;
        if (successes % 12 == 0) ceiling = Math.Min(ceiling + 1, Modem.Rungs.Length - 1);
        if (successes % 2 == 0 && rate < ceiling) rate++;
        if (++m.PartsDone < m.Parts) return;
        outbox.RemoveAt(0);
        events.Add(() => m.Done(true));
    }

    void Handle(byte[] f)
    {
        // הד של השידור שלנו חוזר לפעמים מהקו.
        if (f[1] == id) return;
        int type = f[0] & 15, padding = f[0] >> 4;
        int header = type == Whole ? Header - 1 : Header;
        if (type < Data || type > Whole || header + padding > f.Length) return;
        if (peer != f[1])
        {
            byte found = f[1];
            if (peer < 0) nextProbe = now + Second * 3 / 10 + id * 4;
            peer = found;
            events.Add(() => PeerFound(found));
        }

        if (type == Ack)
        {
            if (AwaitingAck() && f[2] == waitingSequence && f[3] == waitingPart) Acknowledged();
            return;
        }
        acks.Enqueue(new byte[] { Ack, id, f[2], (byte)(type == Data ? f[3] >> 4 : 0) });
        if (type != Data && type != Whole) return;

        int key = f[1] << 8 | f[2], part = type == Whole ? 0 : f[3] >> 4, parts = type == Whole ? 1 : f[3] & 15;
        if (finished.Contains(key) || part >= parts) return;
        byte[][] pieces;
        if (!partial.TryGetValue(key, out pieces) || pieces.Length != parts) partial[key] = pieces = new byte[parts][];
        pieces[part] = f.Skip(header).Take(f.Length - header - padding).ToArray();
        if (pieces.Any(p => p == null)) return;
        partial.Remove(key);
        finished.Add(key);
        if (finished.Count > 50) finished.RemoveAt(0);
        var bytes = pieces.SelectMany(p => p).ToArray();
        events.Add(() => Received(bytes));
    }

    bool AwaitingAck() { return deadline >= 0 || (playing != null && !playingAck); }
}
