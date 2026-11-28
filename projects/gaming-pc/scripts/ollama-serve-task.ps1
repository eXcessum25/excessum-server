# Run on the PC as admin. Ollama's server as a SYSTEM scheduled task, started on demand (not at boot).
# Why: a server started from an SSH session dies with the session, and the `ollama` CLI in 0.40 starts
# the tray app, which fails without a desktop. The task command must be passed -EncodedCommand: nested
# double quotes in -Command broke it (task exited with result 1).
New-Item -ItemType Directory -Force C:\ollama\models | Out-Null
[Environment]::SetEnvironmentVariable("OLLAMA_MODELS","C:\ollama\models","Machine")
$exe = "C:\Users\newte\AppData\Local\Programs\Ollama\ollama.exe"
$cmd = "`$env:OLLAMA_MODELS='C:\ollama\models'; `$env:OLLAMA_HOST='127.0.0.1:11434'; & '" + $exe + "' serve"
$enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
$act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ("-NoProfile -WindowStyle Hidden -EncodedCommand " + $enc)
$set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
$prin = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
Unregister-ScheduledTask -TaskName OllamaServe -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName OllamaServe -Action $act -Settings $set -Principal $prin | Out-Null
# Start-ScheduledTask OllamaServe   /   schtasks /End /TN OllamaServe
