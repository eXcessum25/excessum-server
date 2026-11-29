# Sunshine "Steam Big Picture" helper: give the Big Picture window foreground focus once it exists.
# Why: Steam reads the controller only while its window is foreground. After Sunshine launches Big Picture
# (e.g. right after Wake-on-LAN) the window often is not, so the controller does nothing until someone clicks
# it with a mouse. Runs in the interactive session (started detached by sunshine-focus-launcher.ps1).
# Never keeps re-stealing focus: it stops as soon as Big Picture is foreground, or after a few tries.
param([int]$WaitSeconds = 90)
$log = "C:\Users\newte\sunshine-scripts\focus.log"
function Log($m) { Add-Content -Path $log -Value ("{0} {1}" -f (Get-Date -Format s), $m) }
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class SW {
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool f);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
"@
function Find-Bpm {
  $h = [SW]::FindWindow($null, "Steam Big Picture Mode")
  if ($h -ne [IntPtr]::Zero) { return $h }
  foreach ($p in Get-Process steamwebhelper, steam -ErrorAction SilentlyContinue) {
    if ($p.MainWindowTitle -like "*Big Picture*" -and $p.MainWindowHandle -ne [IntPtr]::Zero) { return $p.MainWindowHandle }
  }
  return [IntPtr]::Zero
}
function Focus($h) {
  $fg = [SW]::GetForegroundWindow()
  if ($fg -eq $h) { Log "Big Picture was already the foreground window"; return $true }
  $pid0 = 0; $fgThread = [SW]::GetWindowThreadProcessId($fg, [ref]$pid0); $me = [SW]::GetCurrentThreadId()
  [SW]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero); [SW]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)   # tap Alt: lifts the foreground lock
  [SW]::AttachThreadInput($me, $fgThread, $true) | Out-Null
  [SW]::ShowWindow($h, 9) | Out-Null; [SW]::BringWindowToTop($h) | Out-Null; [SW]::SetForegroundWindow($h) | Out-Null
  [SW]::AttachThreadInput($me, $fgThread, $false) | Out-Null
  return ([SW]::GetForegroundWindow() -eq $h)
}
Log "waiting up to $WaitSeconds s for the Big Picture window"
$t0 = Get-Date; $h = [IntPtr]::Zero
while (((Get-Date) - $t0).TotalSeconds -lt $WaitSeconds) { $h = Find-Bpm; if ($h -ne [IntPtr]::Zero) { break }; Start-Sleep -Milliseconds 500 }
if ($h -eq [IntPtr]::Zero) { Log "no Big Picture window found, giving up"; exit 0 }
Log ("window found after {0:N1} s" -f ((Get-Date) - $t0).TotalSeconds)
Start-Sleep -Seconds 2        # let Steam finish drawing before taking focus
for ($i = 1; $i -le 5; $i++) {
  $ok = Focus $h
  Log "focus attempt $i : Big Picture is foreground = $ok"
  if ($ok) { exit 0 }
  Start-Sleep -Seconds 2
  $h = Find-Bpm; if ($h -eq [IntPtr]::Zero) { Log "window gone"; exit 0 }
}
Log "gave up after 5 attempts"
