// הגשר בין מתאם חברותא לטלפון. בלי חלון: כל מה שהמשתמש רואה הוא בתוסף.
//   ChavrutaPhoneBridge.exe <פורט> <אסימון>      מופעל על ידי המתאם
//   ChavrutaPhoneBridge.exe --unregister         לפני הסרה
//   ChavrutaPhoneBridge.exe --test               בדיקות בלי טלפון
//   ChavrutaPhoneBridge.exe --simulate <פורט> <אסימון> <פורט> <אסימון>   שני מתאמים בשיחה מדומה
using System;
using System.Linq;
using System.Threading;

static class Program
{
    static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--test") return Tests.Run();
        if (args.Length == 1 && args[0] == "--unregister") { Identity.Unregister(); return 0; }
        if (args.Length == 5 && args[0] == "--simulate") { Simulation.Run(args.Skip(1).ToArray()); return 0; }
        int port;
        if (args.Length != 2 || !int.TryParse(args[0], out port)) return 2;

        // ה-API של השיחות דורש זהות של אפליקציה, ולכן נרשמים פעם אחת ומופעלים דרך Windows.
        if (!Identity.Present)
        {
            string state = "developer", error = null;
            if (Identity.DeveloperMode)
            {
                try { Identity.RegisterAndActivate(args[0] + " " + args[1]); return 0; }
                catch (Exception e) { state = "failed"; error = e.GetBaseException().Message; }
            }
            using (var c = new Companion(port, args[1]))
            {
                if (error != null) c.Send("log " + error.Replace('\r', ' ').Replace('\n', ' '));
                c.Command += line => { if (line == "developer") Identity.OpenSettings(); };
                c.Send("state " + state);
                c.Start();
                // כשמצב מפתחים הופעל יוצאים, והמתאם מפעיל אותנו מחדש.
                while (!c.Closed.WaitOne(state == "failed" ? 60000 : 1500))
                    if (state == "failed" || Identity.DeveloperMode) break;
            }
            return 0;
        }

        using (var c = new Companion(port, args[1]))
        {
            Log.Target = text => c.Send("log " + text.Replace('\r', ' ').Replace('\n', ' '));
            var phone = new PhoneSession(c);
            c.Start();
            phone.Run();
        }
        return 0;
    }
}

static class Log
{
    public static volatile Action<string> Target;

    // יומן טכני בלבד: בלי תוכן ובלי מספרי טלפון.
    public static void Write(string text) { var t = Target; if (t != null) t(text); }
}
