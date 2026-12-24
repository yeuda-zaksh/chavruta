// רישום התיקייה כאפליקציה של Windows. ה-API של השיחות אינו עובד בלי זה.
using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;
using Windows.Management.Deployment;

static class Identity
{
    const string Name = "Chavruta.PhoneLink", Publisher = "CN=Chavruta";

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetCurrentPackageFullName(ref int length, StringBuilder name);

    [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager
    {
        void ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.LPWStr)] string arguments, int options, out uint process);
    }

    public static bool Present
    {
        get
        {
            int length = 0;
            return GetCurrentPackageFullName(ref length, null) != 15700; // APPMODEL_ERROR_NO_PACKAGE
        }
    }

    public static bool DeveloperMode
    {
        get
        {
            using (var machine = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
            using (var key = machine.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock"))
                return key != null && Equals(key.GetValue("AllowDevelopmentWithoutDevLicense"), 1);
        }
    }

    public static void OpenSettings() { Process.Start("ms-settings:developers"); }

    public static void RegisterAndActivate(string arguments)
    {
        string folder = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string manifest = Path.Combine(folder, "AppxManifest.xml");
        byte[] wanted = Resource("AppxManifest.xml");
        var manager = new PackageManager();
        var package = manager.FindPackagesForUser("", Name, Publisher).FirstOrDefault();

        // רישום מחדש מאפס את אישור המיקרופון, ולכן רק כשבאמת השתנה משהו.
        bool current = package != null && File.Exists(manifest) && File.ReadAllBytes(manifest).SequenceEqual(wanted)
            && string.Equals(package.InstalledLocation.Path.TrimEnd('\\'), folder.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
        if (!current)
        {
            File.WriteAllBytes(manifest, wanted);
            File.WriteAllBytes(Path.Combine(folder, "logo.png"), Resource("logo.png"));
            if (package != null) manager.RemovePackageAsync(package.Id.FullName).AsTask().Wait();
            manager.RegisterPackageAsync(new Uri(manifest), null, DeploymentOptions.DevelopmentMode).AsTask().Wait();
            package = manager.FindPackagesForUser("", Name, Publisher).First();
        }
        uint process;
        var type = Type.GetTypeFromCLSID(new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C"));
        ((IApplicationActivationManager)Activator.CreateInstance(type)).ActivateApplication(package.Id.FamilyName + "!App", arguments, 0, out process);
    }

    public static void Unregister()
    {
        var manager = new PackageManager();
        foreach (var package in manager.FindPackagesForUser("", Name, Publisher).ToList())
            manager.RemovePackageAsync(package.Id.FullName).AsTask().Wait();
    }

    static byte[] Resource(string name)
    {
        using (var from = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        using (var to = new MemoryStream()) { from.CopyTo(to); return to.ToArray(); }
    }
}
