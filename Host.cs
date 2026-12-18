using System;
using System.Drawing;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static void Main()
    {
        // 临时目录重定向到 EXE 目录，避免低权限/沙箱下 Add-Type 写 %TEMP% 失败
        try
        {
            string dir = AppDomain.CurrentDomain.BaseDirectory;
            Environment.SetEnvironmentVariable("TEMP", dir);
            Environment.SetEnvironmentVariable("TMP", dir);
        }
        catch { }

        // 预加载托盘图标（由脚本在消息循环建立后调用 SetupFromStored 创建）
        try
        {
            Icon ic = LoadTrayIcon();
            TrayBridge.StoreIcon(ic);
        }
        catch { }

        string script = ReadEmbeddedScript();
        if (script == null)
        {
            LogText("无法读取内嵌脚本");
            return;
        }

        RunScript(script);

        // 脚本退出后清理托盘图标
        TrayBridge.DisposeIcon();
    }

    static void RunScript(string script)
    {
        using (Runspace rs = RunspaceFactory.CreateRunspace())
        {
            // 强制在当前线程（STA）运行，WPF 需要 STA
            rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
            rs.ApartmentState = ApartmentState.STA;
            rs.Open();

            using (PowerShell ps = PowerShell.Create())
            {
                ps.Runspace = rs;
                ps.AddScript(script);
                try
                {
                    ps.Invoke();
                }
                catch (Exception ex)
                {
                    LogText(ex == null ? "unknown error" : ex.ToString());
                }

                if (ps.HadErrors)
                {
                    var sb = new StringBuilder();
                    foreach (ErrorRecord err in ps.Streams.Error)
                    {
                        sb.AppendLine(err.ToString());
                    }
                    LogText(sb.ToString());
                }
            }
        }
    }

    static Icon LoadTrayIcon()
    {
        // 优先从 EXE 关联图标加载（/win32icon 嵌入的鲸鱼图标）
        try
        {
            Icon ic = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            if (ic != null && ic.Handle != IntPtr.Zero) return ic;
        }
        catch { }
        // 回退：从 whale.png 生成 32x32 图标
        string png = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "whale.png");
        if (File.Exists(png))
        {
            using (Bitmap src = new Bitmap(png))
            using (Bitmap bmp = new Bitmap(32, 32))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.HighQuality;
                    g.DrawImage(src, 0, 0, 32, 32);
                }
                return Icon.FromHandle(bmp.GetHicon());
            }
        }
        return SystemIcons.Application;
    }

    static string ReadEmbeddedScript()
    {
        try
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream("PrototypeScript"))
            {
                if (s == null) return null;
                using (StreamReader r = new StreamReader(s, Encoding.UTF8))
                {
                    return r.ReadToEnd();
                }
            }
        }
        catch
        {
            return null;
        }
    }

    public static void LogText(string text)
    {
        try
        {
            File.AppendAllText(
                Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "windowtopper-error.log"),
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss ") + text + Environment.NewLine);
        }
        catch { }
    }
}

// 托盘图标桥接：C# 创建托盘图标，菜单点击通过命令队列传给 PowerShell 脚本
public static class TrayBridge
{
    static string _pendingCommand = null;
    static readonly object _lock = new object();
    static NotifyIcon _icon;
    static Icon _iconSource;

    public static void StoreIcon(Icon icon)
    {
        _iconSource = icon;
    }

    // 由脚本在消息循环建立后调用，创建托盘图标
    public static void SetupFromStored()
    {
        if (_icon != null) return;
        if (_iconSource == null) return;
        Setup(_iconSource);
    }

    public static void Setup(Icon icon)
    {
        _icon = new NotifyIcon();
        _icon.Icon = icon;
        _icon.Text = "窗口置顶";

        var menu = new ContextMenuStrip();
        menu.Items.Add("显示主窗口", null, delegate { Set("show"); });
        menu.Items.Add("瞄准选窗", null, delegate { Set("pick"); });
        menu.Items.Add("全部取消置顶", null, delegate { Set("clear"); });
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出", null, delegate { Set("exit"); });
        _icon.ContextMenuStrip = menu;
        _icon.DoubleClick += delegate { Set("show"); };
        _icon.Visible = true;
    }

    static void Set(string cmd)
    {
        lock (_lock) { _pendingCommand = cmd; }
    }

    public static string TakeCommand()
    {
        lock (_lock)
        {
            string c = _pendingCommand;
            _pendingCommand = null;
            return c;
        }
    }

    public static void DisposeIcon()
    {
        if (_icon != null)
        {
            try { _icon.Visible = false; _icon.Dispose(); } catch { }
            _icon = null;
        }
    }
}
