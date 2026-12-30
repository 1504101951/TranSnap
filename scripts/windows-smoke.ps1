param(
  [Parameter(Mandatory)] [string] $Executable,
  [Parameter(Mandatory)] [string] $Output
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Output | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class Native {
  public delegate bool EnumProc(IntPtr window, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr data);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder text, int count);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int count);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
  [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr window, ref Point point);
  [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr window);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr window, out Rect rect);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr count, StringBuilder text);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);

  [StructLayout(LayoutKind.Sequential)]
  public struct Rect { public int Left, Top, Right, Bottom; }

  [StructLayout(LayoutKind.Sequential)]
  struct Point { public int X, Y; }

  public sealed class Window {
    public IntPtr Handle;
    public string Title;
    public bool Visible;
    public Rect Bounds;
    public override string ToString() {
      return Title + " visible=" + Visible + " " + Bounds.Left + "," + Bounds.Top + " "
        + (Bounds.Right - Bounds.Left) + "x" + (Bounds.Bottom - Bounds.Top);
    }
  }

  public static List<Window> Windows(int process, string className) {
    var found = new List<Window>();
    EnumWindows((window, data) => {
      uint owner;
      GetWindowThreadProcessId(window, out owner);
      var name = new StringBuilder(256);
      GetClassName(window, name, 256);
      if (owner == process && name.ToString() == className) {
        var title = new StringBuilder(256);
        GetWindowText(window, title, 256);
        Rect bounds;
        GetWindowRect(window, out bounds);
        found.Add(new Window { Handle = window, Title = title.ToString(), Visible = IsWindowVisible(window), Bounds = bounds });
      }
      return true;
    }, IntPtr.Zero);
    return found;
  }

  public static string EditText(IntPtr window) {
    var text = new StringBuilder(4096);
    SendMessage(FindWindowEx(window, IntPtr.Zero, "Edit", null), 0x0D, (IntPtr)text.Capacity, text);
    return text.ToString();
  }

  public static bool SettingsSize(IntPtr window) {
    Rect area;
    double scale = GetDpiForWindow(window) / 96.0;
    return GetClientRect(window, out area) &&
           area.Right == Math.Round(760 * scale) && area.Bottom == Math.Round(640 * scale);
  }

  public static void ClickClient(IntPtr window, int x, int y) {
    double scale = GetDpiForWindow(window) / 96.0;
    var point = new Point { X = (int)Math.Round(x * scale), Y = (int)Math.Round(y * scale) };
    if (!ClientToScreen(window, ref point)) throw new InvalidOperationException("无法取得设置窗口的内容坐标");
    Click(point.X, point.Y);
  }

  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(150);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero);
    System.Threading.Thread.Sleep(60);
    mouse_event(4, 0, 0, 0, UIntPtr.Zero);
  }

  public static void Drag(int fromX, int fromY, int toX, int toY) {
    SetCursorPos(fromX, fromY);
    System.Threading.Thread.Sleep(150);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero);
    for (int step = 1; step <= 20; step++) {
      SetCursorPos(fromX + (toX - fromX) * step / 20, fromY + (toY - fromY) * step / 20);
      System.Threading.Thread.Sleep(20);
    }
    mouse_event(4, 0, 0, 0, UIntPtr.Zero);
  }

  public static void Key(byte key, bool up) {
    keybd_event(key, (byte)MapVirtualKey(key, 0), up ? 2u : 0u, UIntPtr.Zero);
    System.Threading.Thread.Sleep(60);
  }

  public static void Press(params byte[] keys) {
    foreach (var key in keys) Key(key, false);
    Array.Reverse(keys);
    foreach (var key in keys) Key(key, true);
  }
}
'@

$windowClass = 'FLUTTER_RUNNER_WIN32_WINDOW'
$failures = @()
$scriptStart = Get-Date
$diagnosed = $false

function Save-Screen([string] $name) {
  $bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bitmap = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
  $bitmap.Save((Join-Path $Output "$name.png"))
  $graphics.Dispose()
  $bitmap.Dispose()
}

function Get-AppWindows {
  [Native]::Windows($script:app.Id, $windowClass)
}

function Wait-Until([scriptblock] $condition, [int] $seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    if (& $condition) { return $true }
    Start-Sleep -Milliseconds 250
  }
  return $false
}

function Write-ProcessDiagnostics {
  if ($script:diagnosed) { return }
  $script:diagnosed = $true
  $exited = $script:app.HasExited
  Write-Host "进程已退出：$exited$(if ($exited) { '，退出码 0x{0:X8}' -f $script:app.ExitCode })"
  Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $scriptStart } -ErrorAction SilentlyContinue |
    Where-Object { $_.Message -match 'TranSnap' } |
    Select-Object -First 5 |
    ForEach-Object { Write-Host "事件 $($_.ProviderName) $($_.Id)：$($_.Message)" }
}

function Assert-That([string] $name, [bool] $passed) {
  Write-Host "$(if ($passed) { 'PASS' } else { 'FAIL' }) $name"
  if (-not $passed) {
    $script:failures += $name
    Write-ProcessDiagnostics
  }
}

function Click-Settings([int] $x, [int] $y, [switch] $WaitForState) {
  [Native]::ClickClient($settings.Handle, $x, $y)
  if (-not $WaitForState) { Start-Sleep -Seconds 2 }
}

function Open-SettingsPage([string] $title, [int] $y) {
  Click-Settings 60 $y
  $opened = Wait-Until {
    Get-AppWindows | Where-Object { $_.Handle -eq $settings.Handle -and $_.Visible -and $_.Title -eq $title }
  } 5
  Assert-That "设置切换到$title" $opened
}

function Get-Preferences {
  Get-Content $preferences -Raw -Encoding utf8 | ConvertFrom-Json
}

function Close-AppWindows {
  Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' } | ForEach-Object { [Native]::PostMessage($_.Handle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
  Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -eq 0 } 10 | Out-Null
}

function Test-LoginItem {
  (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name TranSnap -ErrorAction SilentlyContinue).TranSnap -like '*--launched-at-login'
}

function Get-BrowserTitle {
  (Get-Process msedge -ErrorAction SilentlyContinue | Where-Object MainWindowTitle | Select-Object -First 1).MainWindowTitle
}

function Open-Browser([string] $name, [string] $body) {
  $page = Join-Path $env:TEMP "$name.html"
  Set-Content -Path $page -Encoding utf8 -Value "<!doctype html><meta charset=utf-8><title>$name</title><body style='margin:40px;font:24px sans-serif'>$body</body>"
  $arguments = @('--no-first-run', '--no-default-browser-check', "--user-data-dir=$env:TEMP\smoke-edge", '--window-position=0,0', '--window-size=1000,600', '--new-window', ([Uri] $page).AbsoluteUri)
  Start-Process msedge.exe -ArgumentList $arguments
  Wait-Until { (Get-BrowserTitle) -like "$name*" } 30 | Out-Null
  Start-Sleep -Seconds 3
}

function Close-Browser {
  Get-Process msedge -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Wait-Until { -not (Get-BrowserTitle) } 5 | Out-Null
}

function Test-Trigger {
  @(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible }).Count -eq 1
}

function Open-FromTray([int] $ups, [int] $child = 0) {
  $main = Get-AppWindows | Where-Object Title -eq 'TranSnap' | Select-Object -First 1
  [Native]::SetCursorPos(400, 300) | Out-Null
  [Native]::PostMessage($main.Handle, 0x8001, [IntPtr]::Zero, [IntPtr]0x400) | Out-Null
  Start-Sleep -Seconds 1
  for ($index = 0; $index -lt $ups; $index++) { [Native]::Press(0x26) }
  if ($child -gt 0) {
    [Native]::Press(0x27)
    for ($index = 1; $index -lt $child; $index++) { [Native]::Press(0x28) }
  }
  Save-Screen "tray-menu-$ups"
  [Native]::Press(0x0D)
}

$script:app = Start-Process -FilePath $Executable -PassThru
$preferences = Join-Path $env:APPDATA 'TranSnap\preferences.json'
Assert-That '启动后写入偏好文件' (Wait-Until { Test-Path $preferences } 30)
Assert-That '启动后进程存活' (-not $script:app.HasExited)
Assert-That '手动启动打开设置窗口' (Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -eq 1 } 20)
Start-Sleep -Seconds 2
Get-AppWindows | ForEach-Object { Write-Host "window $_" }
Save-Screen '01-started'
& (Join-Path $PSScriptRoot 'windows-mcp-smoke.ps1') -Executable $Executable -Running
Close-AppWindows
$second = Start-Process -FilePath $Executable -PassThru
Assert-That '再次启动的实例退出' ($second.WaitForExit(10000))
Assert-That '再次启动由已有实例打开设置窗口' (Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -eq 1 } 15)
Close-AppWindows
$login = Start-Process -FilePath $Executable -ArgumentList '--launched-at-login' -PassThru
Assert-That '登录启动遇到已有实例时退出且不打开窗口' ($login.WaitForExit(10000) -and -not (Wait-Until { @(Get-AppWindows | Where-Object Visible).Count -gt 0 } 4))

Open-FromTray 3
$opened = Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 1 } 15
Assert-That '托盘菜单打开设置窗口' $opened
Start-Sleep -Seconds 3
Save-Screen '02-settings'
Get-AppWindows | ForEach-Object { Write-Host "window $_" }

$settings = Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' } | Select-Object -First 1
Assert-That '设置窗口内容为 760×640' ([Native]::SettingsSize($settings.Handle))
foreach ($page in @(
  @('personal', '个性化', 412),
  @('language', '语言与服务', 84),
  @('save', '保存与录制', 156),
  @('toolbar', '操作与工具栏', 184),
  @('captions', '识别与字幕', 284),
  @('speech', '录音', 312),
  @('services', '服务列表', 440),
  @('shortcuts', '快捷键', 384)
)) {
  Open-SettingsPage $page[1] $page[2]
  Save-Screen "02-settings-$($page[0])"
}

Assert-That '首次启动写入登录启动项' (Test-LoginItem)
Open-SettingsPage '关于' 496
Save-Screen '02-settings-about'
Click-Settings 480 392
Save-Screen '02-settings-developer'
Click-Settings 702 151 -WaitForState
Assert-That '关闭登录时启动移除启动项' (Wait-Until { -not (Test-LoginItem) } 5)
Click-Settings 702 151 -WaitForState
Assert-That '打开登录时启动写入启动项' (Wait-Until { Test-LoginItem } 5)

Open-SettingsPage '个性化' 412
Click-Settings 684 128
Assert-That '深色外观写入偏好' (Wait-Until { (Get-Preferences).glassAppearance -eq 'dark' } 5)
Save-Screen '02-settings-dark'
Click-Settings 516 128

Open-SettingsPage '快捷键' 384
Click-Settings 584 106
Save-Screen '02-settings-recording'
[Native]::Press(0x11, 0x41)
Start-Sleep -Seconds 2
Save-Screen '02-settings-reserved'
Assert-That '保留的组合键不写入偏好' ($null -eq (Get-Preferences).shortcut)
Click-Settings 584 106
[Native]::Press(0x11, 0x12, 0x47)
Assert-That '录制全局翻译快捷键' (Wait-Until { (Get-Preferences).shortcut.key -eq 'KeyG' } 5)
Click-Settings 584 151
[Native]::Press(0x11, 0x12, 0x49)
Assert-That '录制输入翻译快捷键' (Wait-Until { (Get-Preferences).inputShortcut.key -eq 'KeyI' } 5)
Start-Sleep -Seconds 1
Save-Screen '02-settings-recorded'

Open-FromTray 4
$opened = Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 2 } 15
Assert-That '托盘菜单打开历史记录窗口' $opened
Start-Sleep -Seconds 3
Save-Screen '03-history'
Get-AppWindows | ForEach-Object { Write-Host "window $_" }
Get-AppWindows | Where-Object { $_.Visible } | ForEach-Object { [Native]::PostMessage($_.Handle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null }
$closed = Wait-Until { @(Get-AppWindows | Where-Object Visible).Count -eq 0 } 10
Assert-That '窗口关闭后进程仍在托盘' ($closed -and -not $script:app.HasExited)

$document = Join-Path $env:TEMP 'smoke.txt'
Set-Content -Path $document -Value '今天天气很好，我们去公园散步。' -Encoding utf8
$notepad = Start-Process notepad.exe -ArgumentList $document -PassThru
Start-Sleep -Seconds 5
Save-Screen '04-notepad'
[Native]::Press(0x11, 0x41)
$triggered = Wait-Until { @(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible }).Count -eq 1 } 10
Assert-That '记事本全选后出现触发按钮' $triggered
Start-Sleep -Seconds 1
Save-Screen '05-trigger'
Get-AppWindows | ForEach-Object { Write-Host "window $_" }
if ($triggered) {
  $foreground = [Native]::GetForegroundWindow()
  $overlay = Get-AppWindows | Where-Object Title -eq 'TranSnap' | Select-Object -First 1
  $width = $overlay.Bounds.Right - $overlay.Bounds.Left
  [Native]::Click([int](($overlay.Bounds.Left + $overlay.Bounds.Right) / 2), [int](($overlay.Bounds.Top + $overlay.Bounds.Bottom) / 2))
  $expanded = Wait-Until { $current = Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible } | Select-Object -First 1; $current -and ($current.Bounds.Right - $current.Bounds.Left) -gt $width } 10
  Assert-That '点击触发按钮展开翻译卡片' $expanded
  Assert-That '点击触发按钮不抢走前台' ([Native]::GetForegroundWindow() -eq $foreground)
  Start-Sleep -Seconds 6
  Save-Screen '06-card'
  $card = Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible } | Select-Object -First 1
  [Native]::SetCursorPos($card.Bounds.Right - 24, $card.Bounds.Top + 22) | Out-Null
  Assert-That '悬停关闭按钮出现原生提示' (Wait-Until { @([Native]::Windows($script:app.Id, 'TranSnapOverlayTooltip') | Where-Object Visible).Count -eq 1 } 5)
  Save-Screen '07-tooltip'
  [Native]::Press(0x1B)
  Assert-That 'Esc 关闭翻译卡片' (Wait-Until { @(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible }).Count -eq 0 } 5)
}

[Native]::SetForegroundWindow($notepad.MainWindowHandle) | Out-Null
Start-Sleep -Seconds 1
[Native]::Press(0x11, 0x41)
Start-Sleep -Seconds 2
[Native]::Press(0x11, 0x12, 0x47)
Assert-That '全局翻译快捷键打开翻译卡片' (Wait-Until { @(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible -and ($_.Bounds.Right - $_.Bounds.Left) -gt 300 }).Count -eq 1 } 10)
Start-Sleep -Seconds 4
Save-Screen '09-shortcut-card'
[Native]::Press(0x1B)
Start-Sleep -Seconds 1
Set-Clipboard '剪贴板原文'
[Native]::Press(0x11, 0x12, 0x49)
Start-Sleep -Milliseconds 400
Save-Screen '10-input-progress'
$replaced = Wait-Until { [Native]::EditText($notepad.MainWindowHandle) -match 'weather' } 15
Assert-That '输入翻译替换记事本文字' $replaced
Write-Host "window notepad $([Native]::EditText($notepad.MainWindowHandle))"
Start-Sleep -Seconds 1
Save-Screen '11-input-replaced'
Assert-That '输入翻译后还原剪贴板' (Wait-Until { (Get-Clipboard -Raw) -eq '剪贴板原文' } 5)
[Native]::Press(0x11, 0x41)
[Native]::Press(0x2E)
[Native]::Press(0x11, 0x12, 0x49)
Start-Sleep -Seconds 1
Save-Screen '12-input-empty'
Start-Sleep -Seconds 4

Open-Browser 'paragraph' '<p>The quick brown fox jumps over the lazy dog.</p>'
Save-Screen '12-browser'
[Native]::Drag(60, 180, 500, 182)
Assert-That '浏览器拖选出现触发按钮' (Wait-Until { Test-Trigger } 10)
Start-Sleep -Seconds 1
Save-Screen '12-browser-trigger'
[Native]::Press(0x11, 0x12, 0x47)
Assert-That '浏览器选区用快捷键打开卡片' (Wait-Until { @(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible -and ($_.Bounds.Right - $_.Bounds.Left) -gt 300 }).Count -eq 1 } 10)
Start-Sleep -Seconds 4
Save-Screen '12-browser-card'
[Native]::Press(0x1B)
Close-Browser

Open-Browser 'textarea' '<textarea autofocus rows=6 cols=40 oninput="document.title=this.value">今天天气很好，我们去公园散步。</textarea>'
[Native]::Press(0x11, 0x12, 0x49)
Assert-That '浏览器文本框输入翻译替换' (Wait-Until { (Get-BrowserTitle) -match 'weather' } 20)
Write-Host "window browser $(Get-BrowserTitle)"
Start-Sleep -Seconds 1
Save-Screen '12-browser-input'
Close-Browser

Open-Browser 'password' '<input type=password autofocus value="smoke-value" oninput="document.title=this.value">'
[Native]::Press(0x11, 0x12, 0x49)
Start-Sleep -Seconds 1
Save-Screen '12-browser-password'
Start-Sleep -Seconds 4
Assert-That '密码框不做输入翻译' ((Get-BrowserTitle) -like 'password*')
Close-Browser

Open-FromTray 3
Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 1 } 15 | Out-Null
Start-Sleep -Seconds 3
$settings = Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' } | Select-Object -First 1
Open-SettingsPage '快捷键' 384
Click-Settings 688 106
Assert-That '清除全局翻译快捷键' (Wait-Until { $null -eq (Get-Preferences).shortcut } 5)
Save-Screen '13-cleared'
Click-Settings 688 151
Assert-That '清除输入翻译快捷键' (Wait-Until {
  $current = Get-Preferences
  $null -eq $current.shortcut -and $null -eq $current.inputShortcut
} 5)
Save-Screen '13-both-cleared'
[Native]::PostMessage($settings.Handle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null
Start-Sleep -Seconds 2

Open-FromTray 4
Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 1 } 15 | Out-Null
Start-Sleep -Seconds 3
Save-Screen '14-history'
Close-AppWindows
Start-Sleep -Seconds 2

[Native]::SetForegroundWindow($notepad.MainWindowHandle) | Out-Null
Start-Sleep -Seconds 1
Set-Clipboard 'A quiet morning by the lake.'
[Native]::Press(0x11, 0x56)
[Native]::Press(0x11, 0x41)
Start-Sleep -Seconds 2
[Native]::Press(0x11, 0x12, 0x47)
[Native]::Press(0x11, 0x12, 0x49)
Start-Sleep -Seconds 4
Save-Screen '15-cleared-shortcuts'
Assert-That '清除后组合键不打开卡片' (@(Get-AppWindows | Where-Object { $_.Title -eq 'TranSnap' -and $_.Visible -and ($_.Bounds.Right - $_.Bounds.Left) -gt 300 }).Count -eq 0)
Assert-That '清除后组合键不替换文字' ([Native]::EditText($notepad.MainWindowHandle) -match 'quiet morning')
[Native]::Press(0x1B)
Start-Sleep -Seconds 1

Set-ItemProperty $preferences IsReadOnly $true
Open-FromTray 5 2
$reported = Wait-Until { @([Native]::Windows($script:app.Id, 'TranSnapMessage') | Where-Object Visible).Count -eq 1 } 10
Assert-That '偏好文件只读时修改录音来源提示未保存' $reported
Start-Sleep -Seconds 1
Save-Screen '08-message'
if ($reported) {
  [Native]::Press(0x0D)
  Assert-That '回车关闭提示窗' (Wait-Until { @([Native]::Windows($script:app.Id, 'TranSnapMessage') | Where-Object Visible).Count -eq 0 } 5)
}
Set-ItemProperty $preferences IsReadOnly $false

Assert-That '全程进程存活' (-not $script:app.HasExited)
Stop-Process -Id $notepad.Id -Force -ErrorAction SilentlyContinue
Stop-Process -Id $script:app.Id -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
$script:app = Start-Process -FilePath $Executable -ArgumentList '--launched-at-login' -PassThru
$appeared = Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -gt 0 } 12
Assert-That '登录启动不打开窗口' (-not $appeared -and -not $script:app.HasExited)
Save-Screen '16-login'
Stop-Process -Id $script:app.Id -Force -ErrorAction SilentlyContinue
Assert-That '登录启动检查结束后进程退出' ($script:app.WaitForExit(10000))
if ($failures.Count -gt 0) {
  Write-Host "失败：$($failures -join '、')"
  exit 1
}
