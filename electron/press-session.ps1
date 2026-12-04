$ErrorActionPreference = "Stop"
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class VendorArbKey {
  [DllImport("user32.dll")]
  public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
  [DllImport("user32.dll")]
  public static extern void mouse_event(int dwFlags, int dx, int dy, int dwData, UIntPtr dwExtraInfo);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern short VkKeyScan(char ch);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, IntPtr processId);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  public static void Down(byte vk, byte scan, bool extended) {
    keybd_event(vk, scan, extended ? 1u : 0u, UIntPtr.Zero);
  }
  public static void Up(byte vk, byte scan, bool extended) {
    keybd_event(vk, scan, extended ? 3u : 2u, UIntPtr.Zero);
  }
  public static void Focus(IntPtr hwnd) {
    if (hwnd == IntPtr.Zero) return;
    if (IsIconic(hwnd)) ShowWindow(hwnd, 9);
    IntPtr foreground = GetForegroundWindow();
    if (foreground == hwnd) return;
    uint foregroundThread = GetWindowThreadProcessId(foreground, IntPtr.Zero);
    uint thisThread = GetCurrentThreadId();
    bool attached = false;
    if (foregroundThread != 0 && foregroundThread != thisThread) {
      attached = AttachThreadInput(thisThread, foregroundThread, true);
    }
    keybd_event(0x12, 0, 0, UIntPtr.Zero);
    keybd_event(0x12, 0, 2, UIntPtr.Zero);
    SetForegroundWindow(hwnd);
    if (attached) AttachThreadInput(thisThread, foregroundThread, false);
  }
}
"@

function Get-WowWindow {
  $proc = Get-Process -Name Wow -ErrorAction SilentlyContinue | Where-Object {
    $_.MainWindowHandle -ne 0 -and (
      -not $_.Path -or (Split-Path -Leaf (Split-Path -Parent $_.Path)) -eq "_forever_"
    )
  } | Select-Object -First 1
  if (-not $proc) { return [IntPtr]::Zero }
  return [IntPtr]$proc.MainWindowHandle
}

function Press-Hold([byte]$vk, [int]$ms, [byte]$scan = 0, [bool]$extended = $false) {
  [VendorArbKey]::Down($vk, $scan, $extended)
  Start-Sleep -Milliseconds $ms
  [VendorArbKey]::Up($vk, $scan, $extended)
  Write-Output "pressed"
}

function Send-GameKey([byte]$vk, [int]$ms, [byte]$scan = 0, [bool]$extended = $false) {
  $hwnd = Get-WowWindow
  if ($hwnd -eq [IntPtr]::Zero) { throw "WoW window was not found" }
  [VendorArbKey]::Focus($hwnd)
  Start-Sleep -Milliseconds 120
  Press-Hold $vk $ms $scan $extended
}

if ($args.Count -gt 0 -and $args[0] -eq "ready-check") {
  Write-Output "ready"
  exit 0
}

Write-Output "ready"
while ($true) {
  $line = [Console]::In.ReadLine()
  if ($null -eq $line) { break }
  if ($line -eq "press") {
    try { Send-GameKey 0xBB 40 } catch { Write-Output ("error " + $_.Exception.Message) }
  } elseif ($line -eq "left") {
    try { Send-GameKey 0x25 300 0x4B $true } catch { Write-Output ("error " + $_.Exception.Message) }
  } elseif ($line -eq "reload") {
    try { Send-GameKey 0xBD 40 0x0C $false } catch { Write-Output ("error " + $_.Exception.Message) }
  } elseif ($line -eq "f1") {
    try { Send-GameKey 0x70 40 0x3B $false } catch { Write-Output ("error " + $_.Exception.Message) }
  } elseif ($line.StartsWith("combo ")) {
    $parts = @($line.Substring(6).Split(" ", [System.StringSplitOptions]::RemoveEmptyEntries))
    $mods = @()
    try {
      if ($parts.Count -lt 1) { throw "no key" }
      $hwnd = Get-WowWindow
      if ($hwnd -eq [IntPtr]::Zero) { throw "WoW window was not found" }
      [VendorArbKey]::Focus($hwnd)
      Start-Sleep -Milliseconds 120
      $key = [byte]$parts[$parts.Count - 1]
      if ($parts.Count -gt 1) {
        foreach ($part in $parts[0..($parts.Count - 2)]) { $mods += [byte]$part }
      }
      foreach ($mod in $mods) { [VendorArbKey]::Down($mod, 0, $false) }
      [VendorArbKey]::Down($key, 0, $false)
      Start-Sleep -Milliseconds 40
      [VendorArbKey]::Up($key, 0, $false)
      Write-Output "pressed"
    } catch {
      Write-Output ("error " + $_.Exception.Message)
    } finally {
      foreach ($mod in $mods) { [VendorArbKey]::Up($mod, 0, $false) }
    }
  } elseif ($line.StartsWith("mouse ")) {
    $which = $line.Substring(6).Trim()
    try {
      $hwnd = Get-WowWindow
      if ($hwnd -eq [IntPtr]::Zero) { throw "WoW window was not found" }
      [VendorArbKey]::Focus($hwnd)
      Start-Sleep -Milliseconds 120
      switch ($which) {
        "left" { [VendorArbKey]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero); [VendorArbKey]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero) }
        "right" { [VendorArbKey]::mouse_event(0x0008, 0, 0, 0, [UIntPtr]::Zero); [VendorArbKey]::mouse_event(0x0010, 0, 0, 0, [UIntPtr]::Zero) }
        "middle" { [VendorArbKey]::mouse_event(0x0020, 0, 0, 0, [UIntPtr]::Zero); [VendorArbKey]::mouse_event(0x0040, 0, 0, 0, [UIntPtr]::Zero) }
        "x1" { [VendorArbKey]::mouse_event(0x0080, 0, 0, 1, [UIntPtr]::Zero); [VendorArbKey]::mouse_event(0x0100, 0, 0, 1, [UIntPtr]::Zero) }
        "x2" { [VendorArbKey]::mouse_event(0x0080, 0, 0, 2, [UIntPtr]::Zero); [VendorArbKey]::mouse_event(0x0100, 0, 0, 2, [UIntPtr]::Zero) }
        "wheelup" { [VendorArbKey]::mouse_event(0x0800, 0, 0, 120, [UIntPtr]::Zero) }
        "wheeldown" { [VendorArbKey]::mouse_event(0x0800, 0, 0, -120, [UIntPtr]::Zero) }
        default { throw "unknown mouse button" }
      }
      Write-Output "pressed"
    } catch {
      Write-Output ("error " + $_.Exception.Message)
    }
  } elseif ($line.StartsWith("slash ")) {
    $text = $line.Substring(6)
    try {
      $hwnd = Get-WowWindow
      if ($hwnd -eq [IntPtr]::Zero) { throw "WoW window was not found" }
      [VendorArbKey]::Focus($hwnd)
      Start-Sleep -Milliseconds 150
      [VendorArbKey]::Down(0x0D, 0, $false)
      Start-Sleep -Milliseconds 30
      [VendorArbKey]::Up(0x0D, 0, $false)
      Start-Sleep -Milliseconds 120
      foreach ($ch in $text.ToCharArray()) {
        $packed = [int][VendorArbKey]::VkKeyScan($ch)
        if ($packed -eq -1) { throw "cannot type $ch" }
        $vk = [byte]($packed -band 255)
        $shift = ($packed -band 256) -ne 0
        if ($shift) { [VendorArbKey]::Down(0x10, 0, $false) }
        [VendorArbKey]::Down($vk, 0, $false)
        Start-Sleep -Milliseconds 18
        [VendorArbKey]::Up($vk, 0, $false)
        if ($shift) { [VendorArbKey]::Up(0x10, 0, $false) }
        Start-Sleep -Milliseconds 12
      }
      Start-Sleep -Milliseconds 40
      [VendorArbKey]::Down(0x0D, 0, $false)
      Start-Sleep -Milliseconds 30
      [VendorArbKey]::Up(0x0D, 0, $false)
      Write-Output "pressed"
    } catch {
      Write-Output ("error " + $_.Exception.Message)
    }
  } elseif ($line -eq "quit") {
    break
  }
}
