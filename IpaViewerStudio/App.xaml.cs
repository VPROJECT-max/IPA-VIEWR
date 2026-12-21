// IpaViewerStudio/App.xaml.cs
using System;
using System.Net;
using System.Runtime.InteropServices;
using System.Windows;

namespace IpaViewerStudio
{
    public sealed class StartupOptions
    {
        public string ConnectUrl = "";
        public string Token = "";
        public string AutoScreenshotPath = "";
    }

    public sealed class App : Application
    {
        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        [STAThread]
        public static int Main(string[] args)
        {
            try { SetProcessDPIAware(); } catch { }
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)3072;

            var opts = new StartupOptions();
            if (args != null)
            {
                for (int i = 0; i < args.Length; i++)
                {
                    if (string.Equals(args[i], "--connect", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    {
                        opts.ConnectUrl = args[++i];
                    }
                    else if (string.Equals(args[i], "--token", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    {
                        opts.Token = args[++i];
                    }
                    else if (string.Equals(args[i], "--auto-screenshot", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    {
                        opts.AutoScreenshotPath = args[++i];
                    }
                }
            }

            var app = new App();
            var win = new MainWindow(opts);
            return app.Run(win);
        }
    }
}
