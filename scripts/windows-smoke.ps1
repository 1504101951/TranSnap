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
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);

  [StructLayout(LayoutKind.Sequential)]
  public struct Rect { public int Left, Top, Right, Bottom; }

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

  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(150);
    mouse_event(2, 0, 0, 0, UIntPtr.Zero);
    System.Threading.Thread.Sleep(60);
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

function Assert-That([string] $name, [bool] $passed) {
  Write-Host "$(if ($passed) { 'PASS' } else { 'FAIL' }) $name"
  if (-not $passed) { $script:failures += $name }
}

function Open-FromTray([int] $downs) {
  $main = Get-AppWindows | Where-Object Title -eq 'TranSnap' | Select-Object -First 1
  [Native]::SetCursorPos(400, 300) | Out-Null
  [Native]::PostMessage($main.Handle, 0x8001, [IntPtr]::Zero, [IntPtr]0x400) | Out-Null
  Start-Sleep -Seconds 1
  for ($index = 0; $index -lt $downs; $index++) { [Native]::Press(0x28) }
  Save-Screen "tray-menu-$downs"
  [Native]::Press(0x0D)
}

$script:app = Start-Process -FilePath $Executable -PassThru
$preferences = Join-Path $env:APPDATA 'TranSnap\preferences.json'
Assert-That '启动后写入偏好文件' (Wait-Until { Test-Path $preferences } 30)
Assert-That '启动后进程存活' (-not $script:app.HasExited)
Get-AppWindows | ForEach-Object { Write-Host "window $_" }
Save-Screen '01-started'

Open-FromTray 1
$opened = Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 1 } 15
Assert-That '托盘菜单打开设置窗口' $opened
Start-Sleep -Seconds 3
Save-Screen '02-settings'
Get-AppWindows | ForEach-Object { Write-Host "window $_" }

$settings = Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' } | Select-Object -First 1
foreach ($page in @(@('personal', 143), @('language', 203), @('services', 231), @('shortcuts', 259), @('exclusions', 287))) {
  [Native]::Click($settings.Bounds.Left + 60, $settings.Bounds.Top + $page[1])
  Start-Sleep -Seconds 2
  Save-Screen "02-settings-$($page[0])"
}

Open-FromTray 2
$opened = Wait-Until { @(Get-AppWindows | Where-Object { $_.Visible -and $_.Title -ne 'TranSnap' }).Count -ge 2 } 15
Assert-That '托盘菜单打开翻译历史窗口' $opened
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

Set-ItemProperty $preferences IsReadOnly $true
Open-FromTray 3
$reported = Wait-Until { @([Native]::Windows($script:app.Id, 'TranSnapMessage') | Where-Object Visible).Count -eq 1 } 10
Assert-That '偏好文件只读时提示设置未保存' $reported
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
if ($failures.Count -gt 0) {
  Write-Host "失败：$($failures -join '、')"
  exit 1
}
