# Run on the PC as admin. Strata's server as a SYSTEM scheduled task, started on demand.
# Why: `strata launch --no-tui` started from an SSH session dies when the session ends ("Nothing from
# `strata launch` is running"). The task runs as SYSTEM, so LOCALAPPDATA/USERPROFILE/APPDATA are pointed at
# newte's profile (that is where Strata, its engine and the 66 GB model live). Output goes to C:\ProgramData\strata-serve.log.
# Stop OllamaServe first: both want the 12 GB of VRAM.
$cmd = "`$env:LOCALAPPDATA='C:\Users\newte\AppData\Local'; `$env:USERPROFILE='C:\Users\newte'; `$env:APPDATA='C:\Users\newte\AppData\Roaming'; `$env:HOME='C:\Users\newte'; & cmd /c 'C:\Users\newte\AppData\Local\Strata\terminal\current\bin\strata.cmd' launch --family qwen --model q2_0 --context 32k --vision off --tune skip --access local --port 8080 --yes --no-tui *> C:\ProgramData\strata-serve.log"
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
$act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ("-NoProfile -WindowStyle Hidden -EncodedCommand " + $enc)
$set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
$prin = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
Unregister-ScheduledTask -TaskName StrataServe -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName StrataServe -Action $act -Settings $set -Principal $prin | Out-Null
# Start-ScheduledTask StrataServe   (model loads in ~45 s; log says "Strata is serving.")
# Stop: strata launch --stop  (or schtasks /End /TN StrataServe)
