# Copies the top-left of the Wow client window and prints one line of cell
# digits (0-7). The Node side decodes that into the status payload.
param(
  [int]$Cell = 4,
  [int]$Cols = 200,
  [int]$Rows = 12,
  [int]$IntervalMs = 400,
  [string]$ProcessName = "Wow",
  [string]$ClientFolder = "_forever_"
)

$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class VendorArbCapture {
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
}
"@
[void][VendorArbCapture]::SetProcessDPIAware()

function Emit([string]$line) {
  [Console]::Out.WriteLine($line)
  [Console]::Out.Flush()
}

$proc = $null
$width = $Cols * $Cell
$height = $Rows * $Cell
while ($true) {
  if (-not $proc -or $proc.HasExited) {
    $proc = Get-Process $ProcessName -ErrorAction SilentlyContinue | Where-Object {
      $_.MainWindowHandle -ne 0 -and (
        -not $ClientFolder -or -not $_.Path -or (Split-Path -Leaf (Split-Path -Parent $_.Path)) -eq $ClientFolder
      )
    } | Select-Object -First 1
    if (-not $proc) {
      Emit "info waiting for the game window"
      Start-Sleep -Seconds 2
      continue
    }
    Emit "info watching the game window"
  }
  $hwnd = $proc.MainWindowHandle
  if ([VendorArbCapture]::IsIconic($hwnd)) {
    Emit "info game window is minimized"
    Start-Sleep -Seconds 1
    continue
  }
  $pt = New-Object VendorArbCapture+POINT
  [void][VendorArbCapture]::ClientToScreen($hwnd, [ref]$pt)
  $bmp = New-Object System.Drawing.Bitmap $width, $height
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $ok = $true
  try { $g.CopyFromScreen($pt.X, $pt.Y, 0, 0, $bmp.Size) } catch { $ok = $false }
  $g.Dispose()
  if ($ok) {
    $chars = New-Object System.Text.StringBuilder ($Cols * $Rows)
    for ($i = 0; $i -lt ($Cols * $Rows); $i++) {
      $c = $i % $Cols
      $r = [int][Math]::Floor($i / $Cols)
      $px = $bmp.GetPixel($c * $Cell + [int]($Cell / 2), $r * $Cell + [int]($Cell / 2))
      $v = 0
      if ($px.R -ge 128) { $v += 4 }
      if ($px.G -ge 128) { $v += 2 }
      if ($px.B -ge 128) { $v += 1 }
      [void]$chars.Append([string]$v)
    }
    Emit ("cells " + $chars.ToString())
  }
  $bmp.Dispose()
  Start-Sleep -Milliseconds $IntervalMs
}
