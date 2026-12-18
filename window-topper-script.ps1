#requires -Version 5.1
# 窗口置顶
# 功能：任选窗口置顶 + 多窗口 + 守护 + 可调轮询 + 列表/网格视图 + 缩略图 + 瞄准选窗 + 配置持久化 + 系统托盘 + 实时窗口监控。
# 交互：单击=选中（列表右侧预览 / 网格高亮）；双击=启动/停止置顶守护。
# 用法：
#   启动界面：  powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\window-topmost-prototype.ps1
#   无界面自检：powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\window-topmost-prototype.ps1 -SelfTest
param(
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'

# 快速隐藏控制台（在主 C# 助手编译前执行，避免启动闪窗；同时不影响 WPF 窗口正常显示）
if (-not $SelfTest) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HideConsoleFast {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    public static void Run() { IntPtr c = GetConsoleWindow(); if (c != IntPtr.Zero) ShowWindow(c, 0); }
}
'@
    [HideConsoleFast]::Run()
}

# ---------------------------------------------------------------
# 原生 Win32 助手（C# 5 语法）
# ---------------------------------------------------------------
if (-not ('TopmostNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Text;
using System.Runtime.InteropServices;

public static class TopmostNative
{
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxCount);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder text, int maxCount);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    public static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int index);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    public static extern IntPtr GetWindowLong32(IntPtr hWnd, int index);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);

    [DllImport("user32.dll")]
    public static extern IntPtr GetWindow(IntPtr hWnd, uint command);

    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);

    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);

    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public struct WindowInfo
    {
        public long Hwnd;
        public string Title;
        public string ProcessName;
    }

    public static void HideOwnConsole()
    {
        IntPtr console = GetConsoleWindow();
        if (console != IntPtr.Zero) ShowWindow(console, 0); // SW_HIDE
    }

    private static long GetExtendedStyle(IntPtr hWnd)
    {
        return (IntPtr.Size == 8 ? GetWindowLongPtr64(hWnd, -20) : GetWindowLong32(hWnd, -20)).ToInt64();
    }

    public static bool IsTopmost(IntPtr hWnd)
    {
        return (GetExtendedStyle(hWnd) & 0x8) != 0; // WS_EX_TOPMOST
    }

    public static bool SetTopmost(IntPtr hWnd, bool topmost)
    {
        IntPtr insertAfter = new IntPtr(topmost ? -1 : -2); // HWND_TOPMOST / HWND_NOTOPMOST
        const uint flags = 0x0001 | 0x0002 | 0x0010; // SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
        return SetWindowPos(hWnd, insertAfter, 0, 0, 0, 0, flags);
    }

    public static bool IsCoveredByAnotherWindow(IntPtr hWnd)
    {
        IntPtr p = GetWindow(hWnd, 3); // GW_HWNDPREV
        while (p != IntPtr.Zero)
        {
            if (IsWindowVisible(p))
            {
                RECT r;
                if (GetWindowRect(p, out r) &&
                    (r.Right - r.Left) > 1 && (r.Bottom - r.Top) > 1 &&
                    r.Right > 0 && r.Bottom > 0)
                {
                    return true;
                }
            }
            p = GetWindow(p, 3);
        }
        return false;
    }

    public static string GetTitle(IntPtr hWnd)
    {
        StringBuilder sb = new StringBuilder(1024);
        GetWindowText(hWnd, sb, sb.Capacity);
        return sb.ToString();
    }

    public static WindowInfo GetWindowInfo(IntPtr hWnd)
    {
        WindowInfo info = new WindowInfo();
        info.Hwnd = hWnd.ToInt64();
        info.Title = GetTitle(hWnd);
        info.ProcessName = "";
        uint pid;
        GetWindowThreadProcessId(hWnd, out pid);
        try { info.ProcessName = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; }
        catch { }
        return info;
    }

    [DllImport("user32.dll")]
    public static extern IntPtr GetDC(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

    [DllImport("gdi32.dll")]
    public static extern bool BitBlt(IntPtr hdcDest, int xDest, int yDest, int width, int height, IntPtr hdcSrc, int xSrc, int ySrc, int rop);

    const int SRCCOPY = 0x00CC0020;

    public static System.Drawing.Bitmap CaptureWindow(IntPtr hWnd)
    {
        if (IsIconic(hWnd)) return null;
        RECT rect;
        if (!GetWindowRect(hWnd, out rect)) return null;
        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        if (width <= 0 || height <= 0) return null;

        System.Drawing.Bitmap bmp = new System.Drawing.Bitmap(width, height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(bmp))
        {
            IntPtr hdc = g.GetHdc();
            try { PrintWindow(hWnd, hdc, 0x00000002); } // PW_RENDERFULLCONTENT
            finally { g.ReleaseHdc(hdc); }
        }
        return bmp;
    }

    // 从屏幕 DC 截取窗口区域（对硬件加速/Chromium 窗口更可靠）
    public static System.Drawing.Bitmap CaptureWindowScreen(IntPtr hWnd)
    {
        if (IsIconic(hWnd)) return null;
        RECT rect;
        if (!GetWindowRect(hWnd, out rect)) return null;
        int width = rect.Right - rect.Left;
        int height = rect.Bottom - rect.Top;
        if (width <= 0 || height <= 0) return null;

        System.Drawing.Bitmap bmp = new System.Drawing.Bitmap(width, height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using (System.Drawing.Graphics g = System.Drawing.Graphics.FromImage(bmp))
        {
            IntPtr destDC = g.GetHdc();
            IntPtr srcDC = GetDC(IntPtr.Zero);
            try { BitBlt(destDC, 0, 0, width, height, srcDC, rect.Left, rect.Top, SRCCOPY); }
            finally { ReleaseDC(IntPtr.Zero, srcDC); g.ReleaseHdc(destDC); }
        }
        return bmp;
    }

    // 优先 PrintWindow，黑屏则回退到屏幕截取
    public static System.Drawing.Bitmap CaptureWindowSmart(IntPtr hWnd)
    {
        System.Drawing.Bitmap bmp = CaptureWindow(hWnd);
        if (bmp != null && IsMostlyBlack(bmp))
        {
            bmp.Dispose();
            bmp = CaptureWindowScreen(hWnd);
        }
        return bmp;
    }

    static bool IsMostlyBlack(System.Drawing.Bitmap bmp)
    {
        int w = bmp.Width, h = bmp.Height;
        int[,] pts = new int[,] { { w / 2, h / 2 }, { 10, 10 }, { w - 11, h - 11 }, { w / 4, h / 4 }, { 3 * w / 4, 3 * h / 4 } };
        int black = 0, valid = 0;
        for (int i = 0; i < 5; i++)
        {
            int x = pts[i, 0], y = pts[i, 1];
            if (x < 0 || y < 0 || x >= w || y >= h) continue;
            System.Drawing.Color c = bmp.GetPixel(x, y);
            valid++;
            if (c.R < 16 && c.G < 16 && c.B < 16) black++;
        }
        return valid > 0 && black * 5 >= valid * 4;
    }

    public static List<WindowInfo> ListWindows(int excludePid)
    {
        List<WindowInfo> result = new List<WindowInfo>();
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hWnd)) return true;

            StringBuilder cls = new StringBuilder(256);
            GetClassName(hWnd, cls, cls.Capacity);
            if (cls.ToString() == "ConsoleWindowClass") return true;

            string title = GetTitle(hWnd);
            if (title.Length == 0) return true;

            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            if ((int)pid == excludePid) return true;

            RECT r;
            if (!GetWindowRect(hWnd, out r)) return true;
            if ((r.Right - r.Left) < 20 || (r.Bottom - r.Top) < 20) return true;
            if (r.Right <= 0 || r.Bottom <= 0) return true;

            string proc = "";
            try { proc = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; }
            catch { }

            WindowInfo info = new WindowInfo();
            info.Hwnd = hWnd.ToInt64();
            info.Title = title;
            info.ProcessName = proc;
            result.Add(info);
            return true;
        }, IntPtr.Zero);
        return result;
    }
}

public static class WindowPicker
{
    private const int WH_MOUSE_LL = 14;
    private const int WM_LBUTTONDOWN = 0x0201;
    private const uint GA_ROOT = 2;

    private delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    private struct MSG
    {
        public IntPtr hwnd;
        public uint message;
        public IntPtr wParam;
        public IntPtr lParam;
        public uint time;
        public POINT pt;
        public uint lPrivate;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelMouseProc proc, IntPtr hMod, uint threadId);

    [DllImport("user32.dll")]
    private static extern bool UnhookWindowsHookEx(IntPtr hook);

    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandle(string name);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT p);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(POINT p);

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);

    [DllImport("user32.dll")]
    private static extern bool GetMessage(out MSG msg, IntPtr hWnd, uint min, uint max);

    [DllImport("user32.dll")]
    private static extern bool TranslateMessage(ref MSG msg);

    [DllImport("user32.dll")]
    private static extern IntPtr DispatchMessage(ref MSG msg);

    private static IntPtr _hook = IntPtr.Zero;
    private static LowLevelMouseProc _proc;
    private static IntPtr _picked = IntPtr.Zero;
    private static System.Threading.ManualResetEvent _done = new System.Threading.ManualResetEvent(false);

    public static void Begin()
    {
        _picked = IntPtr.Zero;
        _done.Reset();
        System.Threading.Thread t = new System.Threading.Thread(PickThread);
        t.IsBackground = true;
        t.SetApartmentState(System.Threading.ApartmentState.STA);
        t.Start();
    }

    private static void PickThread()
    {
        _proc = new LowLevelMouseProc(HookCallback);
        _hook = SetWindowsHookEx(WH_MOUSE_LL, _proc, GetModuleHandle(null), 0);
        MSG msg;
        while (!_done.WaitOne(0) && GetMessage(out msg, IntPtr.Zero, 0, 0))
        {
            TranslateMessage(ref msg);
            DispatchMessage(ref msg);
        }
        if (_hook != IntPtr.Zero) { UnhookWindowsHookEx(_hook); _hook = IntPtr.Zero; }
    }

    private static IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && wParam.ToInt32() == WM_LBUTTONDOWN)
        {
            POINT pt;
            if (GetCursorPos(out pt))
            {
                IntPtr h = WindowFromPoint(pt);
                if (h != IntPtr.Zero)
                {
                    IntPtr root = GetAncestor(h, GA_ROOT);
                    if (root != IntPtr.Zero) h = root;
                    _picked = h;
                    _done.Set();
                }
            }
        }
        return CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    public static bool IsDone() { return _done.WaitOne(0); }
    public static long GetPicked() { return _picked.ToInt64(); }
}

// ---------------------------------------------------------------
// DWM 实时缩略图（顶层窗口承载）
// ---------------------------------------------------------------
public static class Dwm
{
    [StructLayout(LayoutKind.Sequential)]
    public struct THUMBNAIL_PROPERTIES
    {
        public int dwFlags;
        public TopmostNative.RECT rcDestination;
        public TopmostNative.RECT rcSource;
        public byte opacity;
        public int fVisible;
        public int fSourceClientAreaOnly;
    }

    [DllImport("dwmapi.dll")]
    public static extern int DwmRegisterThumbnail(IntPtr destWindow, IntPtr srcWindow, out IntPtr thumbnail);

    [DllImport("dwmapi.dll")]
    public static extern int DwmUnregisterThumbnail(IntPtr thumbnail);

    [DllImport("dwmapi.dll")]
    public static extern int DwmUpdateThumbnailProperties(IntPtr thumbnail, ref THUMBNAIL_PROPERTIES props);
}

public class DwmThumbWindow : System.Windows.Forms.Form
{
    IntPtr _thumb = IntPtr.Zero;
    IntPtr _src = IntPtr.Zero;

    public DwmThumbWindow()
    {
        FormBorderStyle = System.Windows.Forms.FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = System.Windows.Forms.FormStartPosition.Manual;
        BackColor = System.Drawing.Color.FromArgb(0xF5, 0xF7, 0xFA);
        TopLevel = true;
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    public int SetSource(IntPtr src)
    {
        Clear();
        if (src == IntPtr.Zero) return 0;
        _src = src;
        int hr = Dwm.DwmRegisterThumbnail(Handle, src, out _thumb);
        if (hr == 0) UpdateThumb();
        return hr;
    }

    public void Clear()
    {
        if (_thumb != IntPtr.Zero) { Dwm.DwmUnregisterThumbnail(_thumb); _thumb = IntPtr.Zero; }
        _src = IntPtr.Zero;
    }

    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")]
    static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int index, IntPtr value);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    static extern IntPtr SetWindowLong32(IntPtr hWnd, int index, IntPtr value);

    public void SetOwner(IntPtr owner)
    {
        if (owner == IntPtr.Zero) return;
        if (IntPtr.Size == 8) SetWindowLongPtr64(Handle, -8, owner);
        else SetWindowLong32(Handle, -8, owner);
    }

    protected override void OnResize(System.EventArgs e)
    {
        base.OnResize(e);
        UpdateThumb();
    }

    protected override void OnHandleDestroyed(System.EventArgs e)
    {
        Clear();
        base.OnHandleDestroyed(e);
    }

    // 供脚本定时调用：源窗口尺寸变化时刷新缩放比例
    public void RefreshThumbnail()
    {
        UpdateThumb();
    }

    void UpdateThumb()
    {
        if (_thumb == IntPtr.Zero) return;
        TopmostNative.RECT srcRect;
        if (!TopmostNative.GetWindowRect(_src, out srcRect)) return;
        int sw = srcRect.Right - srcRect.Left;
        int sh = srcRect.Bottom - srcRect.Top;
        if (sw <= 0 || sh <= 0) return;
        int cw = ClientSize.Width, ch = ClientSize.Height;
        if (cw <= 0 || ch <= 0) return;
        double scale = Math.Min((double)cw / sw, (double)ch / sh);
        int dw = (int)(sw * scale), dh = (int)(sh * scale);
        if (dw < 1) dw = 1;
        if (dh < 1) dh = 1;
        int dx = (cw - dw) / 2, dy = (ch - dh) / 2;
        var props = new Dwm.THUMBNAIL_PROPERTIES();
        props.dwFlags = 0x1 | 0x2 | 0x4 | 0x8;
        props.rcDestination = new TopmostNative.RECT { Left = dx, Top = dy, Right = dx + dw, Bottom = dy + dh };
        props.rcSource = new TopmostNative.RECT { Left = 0, Top = 0, Right = sw, Bottom = sh };
        props.opacity = 255;
        props.fVisible = 1;
        props.fSourceClientAreaOnly = 0;
        Dwm.DwmUpdateThumbnailProperties(_thumb, ref props);
    }
}

// 监听 explorer 重启（TaskbarCreated），用于重建托盘图标
public class TrayWatcher : System.Windows.Forms.NativeWindow, IDisposable
{
    static int _msgTaskbarCreated = 0;
    public event System.Action TaskbarCreated;

    public TrayWatcher()
    {
        if (_msgTaskbarCreated == 0) _msgTaskbarCreated = RegisterWindowMessage("TaskbarCreated");
        CreateHandle(new System.Windows.Forms.CreateParams());
    }

    protected override void WndProc(ref System.Windows.Forms.Message m)
    {
        if (m.Msg == _msgTaskbarCreated)
        {
            if (TaskbarCreated != null) TaskbarCreated();
        }
        base.WndProc(ref m);
    }

    [System.Runtime.InteropServices.DllImport("user32.dll", CharSet = System.Runtime.InteropServices.CharSet.Auto)]
    static extern int RegisterWindowMessage(string msg);

    public void Dispose()
    {
        DestroyHandle();
    }
}
'@ -ReferencedAssemblies 'System.Drawing','System.Windows.Forms'
}

# ---------------------------------------------------------------
# 自检模式
# ---------------------------------------------------------------
if ($SelfTest) {
    $wins = @([TopmostNative]::ListWindows($PID))
    "SELFTEST OK — C# helper compiled, visible windows enumerated: $($wins.Count)"
    $wins | Sort-Object ProcessName, Title | Select-Object -First 30 | ForEach-Object {
        "0x{0:X}  [{1}]  {2}" -f [long]$_.Hwnd, $_.ProcessName, $_.Title
    }
    exit 0
}

# ---------------------------------------------------------------
# GUI 部分（WPF + WinForms 托盘）
# ---------------------------------------------------------------
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, System.Drawing

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="窗口置顶" Height="700" Width="980"
        WindowStartupLocation="CenterScreen" FontSize="13"
        Background="#FFFFFF" FontFamily="Microsoft YaHei UI, Microsoft YaHei, Segoe UI">
  <Window.Resources>
    <SolidColorBrush x:Key="AccentBrush" Color="#4D6BFE"/>
    <SolidColorBrush x:Key="AccentHoverBrush" Color="#3B5BDB"/>
    <SolidColorBrush x:Key="AccentDownBrush" Color="#2F4DB8"/>
    <SolidColorBrush x:Key="BorderBrush" Color="#E6E9F0"/>
    <SolidColorBrush x:Key="PanelBrush" Color="#F5F7FA"/>
    <SolidColorBrush x:Key="MutedBrush" Color="#8A93A6"/>
    <SolidColorBrush x:Key="DarkText" Color="#1F2430"/>

    <Style TargetType="Button">
      <Setter Property="Background" Value="{StaticResource AccentBrush}"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter Property="Background" Value="{StaticResource AccentHoverBrush}"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter Property="Background" Value="{StaticResource AccentDownBrush}"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Background" Value="#C9D1F2"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="GhostButtonStyle" TargetType="Button">
      <Setter Property="Background" Value="#EFF1F6"/>
      <Setter Property="Foreground" Value="#4A5060"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#E2E6F0"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="#D5DAE6"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ListBoxItem">
      <Setter Property="Margin" Value="0,1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="Bd" Background="Transparent" CornerRadius="6" Padding="10,8">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#F2F4FA"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#EAF0FF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <DockPanel>
    <Border DockPanel.Dock="Top" Padding="14,12" Background="#FFFFFF"
            BorderBrush="{StaticResource BorderBrush}" BorderThickness="0,0,0,1">
      <StackPanel>
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="守护轮询" VerticalAlignment="Center" Margin="0,0,10,0" Foreground="{StaticResource DarkText}"/>
          <Slider x:Name="IntervalSlider" Grid.Column="1" Minimum="50" Maximum="2000"
                  Value="300" SmallChange="50" LargeChange="100" TickFrequency="50"
                  IsSnapToTickEnabled="True" VerticalAlignment="Center"/>
          <TextBlock x:Name="IntervalLabel" Grid.Column="2" Text="300 ms" Width="70"
                     VerticalAlignment="Center" Margin="10,0,0,0"
                     Foreground="{StaticResource AccentBrush}" FontWeight="SemiBold"/>
          <Button x:Name="PickBtn" Grid.Column="3" Content="瞄准选窗" Margin="10,0,0,0"/>
          <Button x:Name="ViewBtn" Grid.Column="4" Content="切换到网格" Margin="10,0,0,0"/>
          <Button x:Name="ClearBtn" Grid.Column="5" Content="全部取消置顶" Margin="10,0,0,0"
                  Style="{StaticResource GhostButtonStyle}"/>
        </Grid>
        <TextBlock FontSize="11" Foreground="{StaticResource MutedBrush}" Margin="0,8,0,0"
                   Text="单击 ○/● 或双击标题 = 启动/停止置顶；单击标题 = 选中并预览。窗口列表每 1 秒自动刷新。"/>
      </StackPanel>
    </Border>

    <StatusBar DockPanel.Dock="Bottom" Background="{StaticResource PanelBrush}">
      <StatusBarItem>
        <TextBlock x:Name="StatusText" Text="正在扫描窗口…" Foreground="{StaticResource MutedBrush}"/>
      </StatusBarItem>
    </StatusBar>

    <Grid>
      <DockPanel x:Name="ListRoot" LastChildFill="True">
        <Border DockPanel.Dock="Right" Width="280" Background="{StaticResource PanelBrush}"
                BorderBrush="{StaticResource BorderBrush}" BorderThickness="1,0,0,0" Padding="14">
          <DockPanel LastChildFill="True">
            <TextBlock Text="窗口预览" FontWeight="SemiBold" FontSize="13" Foreground="{StaticResource DarkText}" DockPanel.Dock="Top" Margin="0,0,0,10"/>
            <TextBlock x:Name="PreviewText" TextWrapping="Wrap" Foreground="{StaticResource MutedBrush}" DockPanel.Dock="Bottom" Margin="0,10,0,0"/>
            <Border Background="#FFFFFF" BorderBrush="{StaticResource BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="6">
              <Image x:Name="PreviewImage" Stretch="Uniform"/>
            </Border>
          </DockPanel>
        </Border>
        <ScrollViewer VerticalScrollBarVisibility="Auto" Margin="8,8,0,8">
          <ListBox x:Name="WindowList" BorderThickness="0" Background="Transparent"/>
        </ScrollViewer>
      </DockPanel>

      <ScrollViewer x:Name="GridRoot" Margin="8" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
        <WrapPanel x:Name="GridPanel"/>
      </ScrollViewer>
    </Grid>
  </DockPanel>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$window = [System.Windows.Markup.XamlReader]::Load($reader)

$listRoot       = $window.FindName('ListRoot')
$gridRoot       = $window.FindName('GridRoot')
$windowList     = $window.FindName('WindowList')
$gridPanel      = $window.FindName('GridPanel')
$previewImage   = $window.FindName('PreviewImage')
$previewText    = $window.FindName('PreviewText')
$statusText     = $window.FindName('StatusText')
$intervalSlider = $window.FindName('IntervalSlider')
$intervalLabel  = $window.FindName('IntervalLabel')
$pickBtn        = $window.FindName('PickBtn')
$viewBtn        = $window.FindName('ViewBtn')
$clearBtn       = $window.FindName('ClearBtn')

# ---------------------------------------------------------------
# 状态与配置
# ---------------------------------------------------------------
$script:Windows      = @()
$script:Guarded      = @{}          # hwnd(int64) -> $true
$script:Thumbs       = @{}          # hwnd -> BitmapImage 缓存
$script:PreviewDwm   = $null        # DWM 实时缩略图（预览用顶层窗口）
$script:GridDwm      = @{}          # hwnd -> @{ Win; Anchor }（网格用 DWM 顶层窗口）
$script:ListControls = @{}          # hwnd -> @{ Item; Text; Base }
$script:GridControls = @{}          # hwnd -> @{ Tile; Badge; Title; Base }
$script:SelectedTile = $null
$script:SelectedHwnd = 0
$script:CurrentInterval = 300
$script:ViewMode     = 'list'
$script:Picking      = $false
$script:Exiting      = $false
$script:Config       = @{ pollIntervalMs = 300; viewMode = 'list'; pinned = @() }
# 基准目录：兼容打包为 EXE（脚本文件 / EXE 所在目录）
$script:BaseDir = $PSScriptRoot
if (-not $script:BaseDir) { $script:BaseDir = if ($PSCommandPath) { Split-Path -Parent $PSCommandPath } else { $null } }
if (-not $script:BaseDir) { try { $script:BaseDir = [System.IO.Path]::GetDirectoryName([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) } catch { $script:BaseDir = (Get-Location).Path } }
$script:ConfigPath   = Join-Path $script:BaseDir 'windowtopper.config.json'
$script:AccentBrush  = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x00, 0x78, 0xD4))
$script:SelBrush     = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x00, 0x78, 0xD4))
$script:PinBrush     = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x2E, 0x7D, 0x32))
$script:LogPath      = Join-Path $script:BaseDir 'windowtopper.log'
function Write-Log([string]$msg) {
    try { Add-Content -LiteralPath $script:LogPath -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg) -Encoding UTF8 } catch { }
}

# ---------------------------------------------------------------
# 配置读写
# ---------------------------------------------------------------
function Load-Config() {
    $script:Config = @{ pollIntervalMs = 300; viewMode = 'list'; pinned = @() }
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try {
            $raw = Get-Content -Raw -LiteralPath $script:ConfigPath | ConvertFrom-Json
            if ($raw.pollIntervalMs) { $script:Config.pollIntervalMs = [int]$raw.pollIntervalMs }
            if ($raw.viewMode -in @('list', 'grid')) { $script:Config.viewMode = $raw.viewMode }
            if ($raw.pinned) { $script:Config.pinned = @($raw.pinned) }
        } catch { }
    }
}

function Save-Config() {
    try {
        $pinned = @($script:Guarded.Keys | ForEach-Object {
            $w = $script:Windows | Where-Object { [long]$_.Hwnd -eq $_ } | Select-Object -First 1
            if ($w) { [pscustomobject]@{ title = $w.Title; process = $w.ProcessName } }
        } | Where-Object { $_ })
        [pscustomobject]@{
            pollIntervalMs = $script:CurrentInterval
            viewMode       = $script:ViewMode
            pinned         = $pinned
        } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:ConfigPath -Encoding UTF8
    } catch { }
}

# ---------------------------------------------------------------
# 缩略图
# ---------------------------------------------------------------
function Get-Thumbnail([long]$hwnd) {
    if ($script:Thumbs.ContainsKey($hwnd)) { return $script:Thumbs[$hwnd] }
    $bmp = [TopmostNative]::CaptureWindowSmart([IntPtr][long]$hwnd)
    if (-not $bmp) { return $null }
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $ms.Position = 0
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $bi.StreamSource = $ms
    $bi.EndInit()
    $bi.Freeze()
    $ms.Dispose()
    $script:Thumbs[$hwnd] = $bi
    return $bi
}

# ---------------------------------------------------------------
# 置顶开关与状态视觉
# ---------------------------------------------------------------
function Toggle-Pin([long]$hwnd) {
    try {
        if ($script:Guarded.ContainsKey($hwnd)) {
            [void][TopmostNative]::SetTopmost([IntPtr][long]$hwnd, $false)
            $script:Guarded.Remove($hwnd)
        }
        else {
            [void][TopmostNative]::SetTopmost([IntPtr][long]$hwnd, $true)
            $script:Guarded[$hwnd] = $true
        }
        Update-PinVisual $hwnd
        Save-Config
        Update-Status
    }
    catch {
        Write-Log ("Toggle-Pin 异常: " + $_.Exception.ToString())
    }
}

function Update-PinVisual([long]$hwnd) {
    $pinned = $script:Guarded.ContainsKey($hwnd)
    if ($script:ListControls.ContainsKey($hwnd)) {
        $c = $script:ListControls[$hwnd]
        if ($pinned) {
            $c.StatusText.Text = '● 已置顶'
            $c.StatusText.Foreground = $script:PinBrush
            $c.TitleText.FontWeight = [System.Windows.FontWeights]::Bold
        }
        else {
            $c.StatusText.Text = '○ 未置顶'
            $c.StatusText.Foreground = [System.Windows.Media.Brushes]::Gray
            $c.TitleText.FontWeight = [System.Windows.FontWeights]::Normal
        }
    }
    if ($script:GridControls.ContainsKey($hwnd)) {
        $c = $script:GridControls[$hwnd]
        if ($pinned) {
            $c.StatusText.Text = '● 已置顶'
            $c.StatusText.Foreground = $script:PinBrush
            $c.TitleText.FontWeight = [System.Windows.FontWeights]::Bold
        }
        else {
            $c.StatusText.Text = '○ 未置顶'
            $c.StatusText.Foreground = [System.Windows.Media.Brushes]::Gray
            $c.TitleText.FontWeight = [System.Windows.FontWeights]::Normal
        }
    }
}

function Select-Window([long]$hwnd) {
    $script:SelectedHwnd = $hwnd
    if ($script:ViewMode -eq 'list') {
        foreach ($it in $windowList.Items) {
            if ([long]$it.Tag -eq $hwnd) { $windowList.SelectedItem = $it; return }
        }
    }
    else {
        if ($script:SelectedTile) { $script:SelectedTile.BorderBrush = [System.Windows.Media.Brushes]::LightGray; $script:SelectedTile.BorderThickness = New-Object System.Windows.Thickness(1) }
        if ($script:GridControls.ContainsKey($hwnd)) {
            $tile = $script:GridControls[$hwnd].Tile
            $tile.BorderBrush = $script:SelBrush
            $tile.BorderThickness = New-Object System.Windows.Thickness(2)
            $script:SelectedTile = $tile
        }
    }
}

# 计算 WPF 元素在屏幕上的物理像素矩形（用于定位 DWM 顶层缩略图窗口）
# PointToScreen 返回的是物理像素（已含 DPI），无需再乘 DPI 缩放。
# $inset：向内收缩的 DIP 像素（用于忽略 Border 的 padding/border）
function Get-ScreenRect($element, [double]$inset = 0) {
    if (-not $element) { return $null }
    try {
        $tl = $element.PointToScreen([System.Windows.Point]::new($inset, $inset))
        $br = $element.PointToScreen([System.Windows.Point]::new($element.ActualWidth - $inset, $element.ActualHeight - $inset))
        return [pscustomobject]@{
            X = [int][Math]::Round($tl.X)
            Y = [int][Math]::Round($tl.Y)
            W = [int][Math]::Round($br.X - $tl.X)
            H = [int][Math]::Round($br.Y - $tl.Y)
        }
    }
    catch { return $null }
}

function Sync-PreviewDwmPosition() {
    if (-not $script:PreviewDwm) { return }
    # 用父 Border 定位（无 Source 的 Image 尺寸为 0，父 Border 尺寸正常）
    # 父 Border: Padding=6 + BorderThickness=1 → 内容区向内偏移 7
    $r = Get-ScreenRect $previewImage.Parent 7
    if ($r -and $r.W -gt 0 -and $r.H -gt 0) {
        $script:PreviewDwm.SetBounds($r.X, $r.Y, $r.W, $r.H)
    }
}

function Sync-GridDwmPositions() {
    foreach ($hwnd in @($script:GridDwm.Keys)) {
        $d = $script:GridDwm[$hwnd]
        $r = Get-ScreenRect $d.Anchor
        if ($r -and $r.W -gt 0 -and $r.H -gt 0) {
            $d.Win.SetBounds($r.X, $r.Y, $r.W, $r.H)
        }
    }
}

function Sync-AllDwmPositions() {
    Sync-PreviewDwmPosition
    Sync-GridDwmPositions
}

# 刷新所有 DWM 缩略图的缩放比例（源窗口尺寸变化时自动适配）
function Refresh-Thumbnails() {
    if ($script:PreviewDwm) { try { $script:PreviewDwm.RefreshThumbnail() } catch { } }
    foreach ($d in @($script:GridDwm.Values)) { try { $d.Win.RefreshThumbnail() } catch { } }
}

# 把 DWM 顶层缩略图窗口设为 WPF 主窗口的“拥有窗口”，保证层级正确
function Sync-DwmOwners() {
    $h = [IntPtr]::Zero
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($window)
        $h = $helper.Handle
    }
    catch { }
    if ($h -eq [IntPtr]::Zero) { return }
    if ($script:PreviewDwm) { $script:PreviewDwm.SetOwner($h) }
    foreach ($d in @($script:GridDwm.Values)) { $d.Win.SetOwner($h) }
}

function Init-PreviewDwm() {
    if ($script:PreviewDwm) { return }
    try {
        $script:PreviewDwm = New-Object DwmThumbWindow
        $script:PreviewDwm.Show()
        Sync-DwmOwners
        Sync-AllDwmPositions
        # 布局稳定后再次同步（Loaded 时尺寸可能尚未计算）
        $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action]{ Sync-AllDwmPositions }) | Out-Null
        $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Sync-AllDwmPositions }) | Out-Null
    }
    catch { Write-Log ("初始化 DWM 预览异常: " + $_.Exception.ToString()) }
}

function Show-Preview($item) {
    if ($item -eq $null) {
        if ($script:PreviewDwm) { $script:PreviewDwm.SetSource([IntPtr]::Zero) }
        $previewText.Text = '在左侧选择窗口查看缩略图'
        return
    }
    $hwnd = [long]$item.Tag
    if ($script:PreviewDwm) { $script:PreviewDwm.SetSource([IntPtr][long]$hwnd) }
    $w = $script:Windows | Where-Object { [long]$_.Hwnd -eq $hwnd } | Select-Object -First 1
    $previewText.Text = if ($w) { ("{0}    [{1}]" -f $w.Title, $w.ProcessName) } else { '' }
}

# ---------------------------------------------------------------
# 两种视图渲染
# ---------------------------------------------------------------
# 可点击的置顶状态标识：单击切换置顶（点 ○ 启动、点 ● 关闭）
function New-StatusToggle([long]$hwnd) {
    $st = New-Object System.Windows.Controls.TextBlock
    $st.Tag = [long]$hwnd
    $st.FontSize = 12
    $st.Margin = New-Object System.Windows.Thickness(0, 2, 8, 2)
    $st.Cursor = [System.Windows.Input.Cursors]::Hand
    $st.Add_MouseLeftButtonDown({
        param($s, $e)
        try {
            $e.Handled = $true
            Toggle-Pin ([long]$s.Tag)
        }
        catch { Write-Log ("状态点击异常: " + $_.Exception.ToString()) }
    })
    return $st
}

function Build-ListView() {
    $script:ListControls = @{}
    $windowList.Items.Clear()
    foreach ($w in $script:Windows) {
        $hwnd = [long]$w.Hwnd
        $base = ("{0}    [{1}]" -f $w.Title, $w.ProcessName)
        $item = New-Object System.Windows.Controls.ListBoxItem
        $sp = New-Object System.Windows.Controls.StackPanel
        $sp.Orientation = 'Horizontal'

        $st = New-StatusToggle $hwnd
        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = $base
        $titleTb.TextTrimming = 'CharacterEllipsis'
        $titleTb.VerticalAlignment = 'Center'

        $sp.Children.Add($st) | Out-Null
        $sp.Children.Add($titleTb) | Out-Null
        $item.Content = $sp
        $item.Tag = $hwnd

        $script:ListControls[$hwnd] = [pscustomobject]@{ Item = $item; StatusText = $st; TitleText = $titleTb; Base = $base }
        Update-PinVisual $hwnd
        $windowList.Items.Add($item) | Out-Null
    }
}

function Build-GridView() {
    # 清理旧 DWM 窗口
    foreach ($k in @($script:GridDwm.Keys)) { try { $script:GridDwm[$k].Win.Dispose() } catch { } }
    $script:GridDwm = @{}
    $script:GridControls = @{}
    $script:SelectedTile = $null
    $gridPanel.Children.Clear()
    foreach ($w in $script:Windows) {
        $hwnd = [long]$w.Hwnd
        $base = ("{0}    [{1}]" -f $w.Title, $w.ProcessName)

        $tile = New-Object System.Windows.Controls.Border
        $tile.Width = 176; $tile.Height = 160
        $tile.Margin = New-Object System.Windows.Thickness(6)
        $tile.Background = [System.Windows.Media.Brushes]::White
        $tile.BorderBrush = [System.Windows.Media.Brushes]::LightGray
        $tile.BorderThickness = New-Object System.Windows.Thickness(1)
        $tile.CornerRadius = New-Object System.Windows.CornerRadius(4)
        $tile.Tag = $hwnd

        $sp = New-Object System.Windows.Controls.StackPanel

        # 缩略图占位（固定尺寸 Border，作为 DWM 窗口定位锚点）
        $thumbHost = New-Object System.Windows.Controls.Border
        $thumbHost.Width = 168; $thumbHost.Height = 90
        $thumbHost.Background = [System.Windows.Media.Brushes]::White

        # DWM 实时缩略图顶层窗口
        $dwm = New-Object DwmThumbWindow
        $dwm.Show()
        $dwm.SetSource([IntPtr][long]$hwnd)
        $script:GridDwm[$hwnd] = [pscustomobject]@{ Win = $dwm; Anchor = $thumbHost }

        $titleTb = New-Object System.Windows.Controls.TextBlock
        $titleTb.Text = $base
        $titleTb.MaxWidth = 168
        $titleTb.TextTrimming = 'CharacterEllipsis'
        $titleTb.Margin = New-Object System.Windows.Thickness(4, 4, 4, 0)

        $st = New-StatusToggle $hwnd
        $st.Margin = New-Object System.Windows.Thickness(4, 2, 4, 0)

        $sp.Children.Add($thumbHost) | Out-Null
        $sp.Children.Add($titleTb) | Out-Null
        $sp.Children.Add($st) | Out-Null
        $tile.Child = $sp

        $tile.Add_MouseLeftButtonDown({
            param($s, $e)
            try {
                $h = [long]$s.Tag
                if ($e.ClickCount -eq 2) { $e.Handled = $true; Toggle-Pin $h }
                else { Select-Window $h }
            }
            catch { Write-Log ("网格点击异常: " + $_.Exception.ToString()) }
        })

        $script:GridControls[$hwnd] = [pscustomobject]@{ Tile = $tile; StatusText = $st; TitleText = $titleTb; Base = $base }
        Update-PinVisual $hwnd
        $gridPanel.Children.Add($tile) | Out-Null
    }
    # 布局稳定后同步网格 DWM 位置与层级
    Sync-DwmOwners
    $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action]{ Sync-GridDwmPositions }) | Out-Null
    $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Sync-GridDwmPositions }) | Out-Null
}

function Set-View([string]$mode) {
    $script:ListControls = @{}
    $script:GridControls = @{}
    $script:SelectedTile = $null
    $script:ViewMode = $mode
    if ($mode -eq 'list') {
        # 切回列表时销毁网格 DWM 窗口
        foreach ($k in @($script:GridDwm.Keys)) { try { $script:GridDwm[$k].Win.Dispose() } catch { } }
        $script:GridDwm = @{}
        $listRoot.Visibility = 'Visible'
        $gridRoot.Visibility = 'Collapsed'
        Build-ListView
        $viewBtn.Content = '切换到网格'
        # 显示预览 DWM 窗口并同步位置
        if ($script:PreviewDwm) { $script:PreviewDwm.Show(); Sync-PreviewDwmPosition }
    }
    else {
        $listRoot.Visibility = 'Collapsed'
        $gridRoot.Visibility = 'Visible'
        Build-GridView
        $viewBtn.Content = '切换到列表'
        # 隐藏预览 DWM 窗口
        if ($script:PreviewDwm) { $script:PreviewDwm.Hide() }
    }
    if ($script:SelectedHwnd -ne 0) { Select-Window $script:SelectedHwnd }
    Update-Status
}

function Update-Status() {
    $statusText.Text = ("共 {0} 个窗口 · 守护中 {1} 个 · 轮询 {2} ms · {3}视图" -f $script:Windows.Count, $script:Guarded.Count, $script:CurrentInterval, $script:ViewMode)
}

# ---------------------------------------------------------------
# 实时监控窗口集合（1 秒）
# ---------------------------------------------------------------
function Sync-Windows() {
    $new = @([TopmostNative]::ListWindows($PID)) | Sort-Object ProcessName, Title
    $newSet = @($new | ForEach-Object { [long]$_.Hwnd })
    $oldSet = @($script:Windows | ForEach-Object { [long]$_.Hwnd })
    $changed = ($newSet.Count -ne $oldSet.Count) -or (@(Compare-Object $newSet $oldSet).Count -gt 0)
    $pinChanged = $false

    # 已守护窗口消失时（关闭或应用重启导致句柄变化），按“标题+进程名”重新匹配
    $orphans = @($script:Guarded.Keys | Where-Object { $newSet -notcontains $_ })
    foreach ($hwnd in $orphans) {
        $old = $script:Windows | Where-Object { [long]$_.Hwnd -eq $hwnd } | Select-Object -First 1
        $script:Guarded.Remove($hwnd)
        $pinChanged = $true
        if ($old) {
            $match = $new | Where-Object { $_.Title -eq $old.Title -and $_.ProcessName -eq $old.ProcessName } | Select-Object -First 1
            if ($match) {
                $script:Guarded[[long]$match.Hwnd] = $true
                [void][TopmostNative]::SetTopmost([IntPtr][long]$match.Hwnd, $true)
            }
        }
    }

    if ($changed) {
        $script:Windows = $new
        $script:Thumbs = @{}
        Set-View $script:ViewMode
        if ($script:SelectedHwnd -ne 0 -and $newSet -contains $script:SelectedHwnd) { Select-Window $script:SelectedHwnd }
    }
    if ($pinChanged) { Save-Config }
    Update-Status
}

function Restore-Pins() {
    foreach ($p in @($script:Config.pinned)) {
        $w = $script:Windows | Where-Object { $_.Title -eq $p.title -and $_.ProcessName -eq $p.process } | Select-Object -First 1
        if ($w) {
            $hwnd = [long]$w.Hwnd
            [void][TopmostNative]::SetTopmost([IntPtr][long]$hwnd, $true)
            $script:Guarded[$hwnd] = $true
            Update-PinVisual $hwnd
        }
    }
}

# ---------------------------------------------------------------
# 瞄准选窗
# ---------------------------------------------------------------
function Start-Pick() {
    if ($script:Picking) { return }
    $script:Picking = $true
    [WindowPicker]::Begin()
    $script:PickTimer.Start()
    $statusText.Text = '瞄准模式：请在目标窗口上点击一次…'
}

function Ensure-PickedWindow([long]$hwnd) {
    if (@($script:Windows | Where-Object { [long]$_.Hwnd -eq $hwnd }).Count -eq 0) {
        $info = [TopmostNative]::GetWindowInfo([IntPtr][long]$hwnd)
        if ($info.Title -or $info.ProcessName) {
            $script:Windows += $info
            $script:Thumbs = @{}
        }
    }
    $script:SelectedHwnd = $hwnd
    Set-View $script:ViewMode
}

# ---------------------------------------------------------------
# 托盘
# ---------------------------------------------------------------
function Show-MainWindow() {
    $window.Show()
    if ($window.WindowState -eq [System.Windows.WindowState]::Minimized) { $window.WindowState = [System.Windows.WindowState]::Normal }
    $window.Activate()
    if ($script:PreviewDwm) { $script:PreviewDwm.Show() }
    foreach ($d in @($script:GridDwm.Values)) { try { $d.Win.Show() } catch { } }
    Sync-AllDwmPositions
}

function Clear-All() {
    foreach ($hwnd in @($script:Guarded.Keys)) {
        [void][TopmostNative]::SetTopmost([IntPtr][long]$hwnd, $false)
    }
    $script:Guarded = @{}
    foreach ($w in $script:Windows) { Update-PinVisual ([long]$w.Hwnd) }
    Save-Config
    Update-Status
}

function Exit-App() {
    foreach ($hwnd in @($script:Guarded.Keys)) {
        [void][TopmostNative]::SetTopmost([IntPtr][long]$hwnd, $false)
    }
    $script:Guarded = @{}
    $script:Exiting = $true
    if ($script:PreviewDwm) { $script:PreviewDwm.Dispose(); $script:PreviewDwm = $null }
    foreach ($k in @($script:GridDwm.Keys)) { try { $script:GridDwm[$k].Win.Dispose() } catch { } }
    $script:GridDwm = @{}
    $window.Close()
}

# ---------------------------------------------------------------
# 定时器
# ---------------------------------------------------------------
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds($script:CurrentInterval)
$script:Timer.Add_Tick({
    $dead = @()
    foreach ($hwnd in @($script:Guarded.Keys)) {
        $h = [IntPtr][long]$hwnd
        if (-not [TopmostNative]::IsWindow($h)) { $dead += $hwnd; continue }
        if (-not [TopmostNative]::IsTopmost($h)) { [void][TopmostNative]::SetTopmost($h, $true) }
        elseif ([TopmostNative]::IsCoveredByAnotherWindow($h)) { [void][TopmostNative]::SetTopmost($h, $true) }
    }
    foreach ($hwnd in $dead) { $script:Guarded.Remove($hwnd) }
    Update-Status
})

$script:MonitorTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:MonitorTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:MonitorTimer.Add_Tick({ Sync-Windows; Refresh-Thumbnails })

$script:PickTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:PickTimer.Interval = [TimeSpan]::FromMilliseconds(50)
$script:PickTimer.Add_Tick({
    if ([WindowPicker]::IsDone()) {
        $script:PickTimer.Stop()
        $script:Picking = $false
        $hwnd = [WindowPicker]::GetPicked()
        if ($hwnd -ne 0) { Ensure-PickedWindow $hwnd }
        Update-Status
    }
})

# ---------------------------------------------------------------
# 事件绑定
# ---------------------------------------------------------------
$intervalSlider.Add_ValueChanged({
    $script:CurrentInterval = [int]$intervalSlider.Value
    $intervalLabel.Text = ("{0} ms" -f $script:CurrentInterval)
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds($script:CurrentInterval)
    Save-Config
})

$viewBtn.Add_Click({
    if ($script:ViewMode -eq 'list') { Set-View 'grid' } else { Set-View 'list' }
    Save-Config
})

$clearBtn.Add_Click({ Clear-All })
$pickBtn.Add_Click({ Start-Pick })

$windowList.Add_SelectionChanged({
    if ($windowList.SelectedItem) {
        $script:SelectedHwnd = [long]$windowList.SelectedItem.Tag
        Show-Preview $windowList.SelectedItem
    }
})

$windowList.Add_MouseDoubleClick({
    param($s, $e)
    try {
        if ($windowList.SelectedItem) { Toggle-Pin ([long]$windowList.SelectedItem.Tag) }
    }
    catch { Write-Log ("列表双击异常: " + $_.Exception.ToString()) }
})

$window.Add_Closing({
    param($s, $e)
    if (-not $script:Exiting) {
        $e.Cancel = $true
        $s.Hide()
        if ($script:PreviewDwm) { $script:PreviewDwm.Hide() }
        foreach ($d in @($script:GridDwm.Values)) { try { $d.Win.Hide() } catch { } }
    }
})

# 修复：某些启动方式（-WindowStyle Hidden）会让 WPF 窗口以最小化启动，这里强制恢复为正常窗口
$window.Add_Loaded({
    if ($window.WindowState -eq [System.Windows.WindowState]::Minimized) {
        $window.WindowState = [System.Windows.WindowState]::Normal
    }
    $window.Activate()
    Init-PreviewDwm
    # 消息循环建立后再创建托盘图标（由 C# 宿主创建）
    try { [TrayBridge]::SetupFromStored() } catch { Write-Log ("托盘图标创建异常: " + $_.Exception.ToString()) }
})

$window.Add_LocationChanged({ $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Sync-AllDwmPositions }) | Out-Null })
$window.Add_SizeChanged({ $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Sync-AllDwmPositions }) | Out-Null })
$gridRoot.Add_ScrollChanged({ $window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Render, [Action]{ Sync-GridDwmPositions }) | Out-Null })

# ---------------------------------------------------------------
# 窗口图标（从 EXE 内嵌图标加载，真正单文件，不依赖 whale.png）
# ---------------------------------------------------------------
try {
    $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $exeIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($exePath)
    if ($exeIcon) {
        $winIconBmp = $exeIcon.ToBitmap()
        $winIconMs = New-Object System.IO.MemoryStream
        $winIconBmp.Save($winIconMs, [System.Drawing.Imaging.ImageFormat]::Png)
        $winIconMs.Position = 0
        $winIconImage = New-Object System.Windows.Media.Imaging.BitmapImage
        $winIconImage.BeginInit()
        $winIconImage.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $winIconImage.StreamSource = $winIconMs
        $winIconImage.EndInit()
        $winIconImage.Freeze()
        $winIconMs.Dispose()
        $window.Icon = $winIconImage
        $script:WinIconBmp = $winIconBmp
    }
}
catch { }

# 托盘图标由 C# 宿主创建（Host.cs 的 TrayBridge），这里轮询其命令队列
$script:TrayCmdTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:TrayCmdTimer.Interval = [TimeSpan]::FromMilliseconds(200)
$script:TrayCmdTimer.Add_Tick({
    $cmd = [TrayBridge]::TakeCommand()
    if ($cmd -eq 'show') { Show-MainWindow }
    elseif ($cmd -eq 'pick') { Start-Pick }
    elseif ($cmd -eq 'clear') { Clear-All }
    elseif ($cmd -eq 'exit') { Exit-App }
})
$script:TrayCmdTimer.Start()

# ---------------------------------------------------------------
# 启动
# ---------------------------------------------------------------
[System.Windows.Threading.Dispatcher]::CurrentDispatcher.add_UnhandledException({
    param($s, $e)
    Write-Log ("Dispatcher 异常: " + $e.Exception.ToString())
    $e.Handled = $true
})

try {
    Load-Config
    $script:CurrentInterval = $script:Config.pollIntervalMs
    $script:ViewMode = $script:Config.viewMode
    $intervalSlider.Value = $script:CurrentInterval
    $intervalLabel.Text = ("{0} ms" -f $script:CurrentInterval)
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds($script:CurrentInterval)

    Sync-Windows
    Restore-Pins

    $script:Timer.Start()
    $script:MonitorTimer.Start()

    $window.WindowState = [System.Windows.WindowState]::Normal
    $window.ShowDialog() | Out-Null
}
catch {
    Write-Log ("启动异常: " + $_.Exception.ToString())
}

