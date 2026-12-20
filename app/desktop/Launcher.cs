using System;
using System.Diagnostics;
using System.Drawing;
using System.Net.Sockets;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("UAV-USV 协同仿真平台 · 本地版")]
[assembly: AssemblyProduct("UAV-USV 协同仿真平台")]
[assembly: AssemblyVersion("1.1.1.0")]

internal static class Launcher
{
    private const string Title = "UAV-USV 协同仿真平台 · 本地版";
    private static readonly string Key = @"Local\UavUsv.Viewer.17874." + Assembly.GetExecutingAssembly().GetName().Version + ".";

    [STAThread]
    private static int Main(string[] args)
    {
        if (Array.IndexOf(args, "--self-test") >= 0) return StaticServer.SelfTest();
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        bool first;
        using (var show = new EventWaitHandle(false, EventResetMode.AutoReset, Key + "Open", out first))
        {
            if (!first)
            {
                show.Set();
                return 0;
            }
            using (var server = new StaticServer())
            using (var icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath))
            using (var tray = new NotifyIcon())
            using (var menu = new ContextMenuStrip())
            using (var timer = new System.Windows.Forms.Timer())
            {
                try { server.Start(); }
                catch (SocketException)
                {
                    MessageBox.Show("本机端口 17874 正在使用。如已启动旧版，请先从托盘退出旧版，再打开新版。", Title,
                        MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return 1;
                }
                tray.Icon = icon;
                tray.Text = Title;
                menu.Items.Add("打开本地网页", null, delegate { Open(); });
                menu.Items.Add("退出本地版", null, delegate { Application.ExitThread(); });
                tray.ContextMenuStrip = menu;
                tray.DoubleClick += delegate { Open(); };
                tray.Visible = true;
                timer.Interval = 250;
                timer.Tick += delegate {
                    if (show.WaitOne(0)) Open();
                };
                timer.Start();
                Open();
                try { Application.Run(); }
                finally { tray.Visible = false; }
            }
        }
        return 0;
    }

    private static void Open()
    {
        try { Process.Start(new ProcessStartInfo(StaticServer.Home) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception)
        {
            MessageBox.Show("无法启动默认浏览器，请手动访问 " + StaticServer.Home, Title,
                MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }
}
