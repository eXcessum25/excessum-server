# Sunshine prep-cmd "do" entry for the Steam Big Picture app: start the focus helper detached and return at once
# (Sunshine waits for prep commands, and the Big Picture window does not exist yet at that point).
Start-Process -FilePath "powershell.exe" -WindowStyle Hidden -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "C:\Users\newte\sunshine-scripts\sunshine-focus-steam.ps1")
