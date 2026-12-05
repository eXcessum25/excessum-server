# Gaming PC (Windows) — admin notes

Alan's Windows gaming PC, used for game streaming to the living-room TV (Sunshine → Moonlight) and, since 2026-11-28,
for local-AI experiments. Hermes administers it over SSH from the server. Results of the AI tests are in
[ai-testing.md](ai-testing.md). Scripts are in [scripts/](scripts/).

## The machine
| | |
|---|---|
| Host / user | `eXcessum`, user `newte` (administrator) |
| IP / MAC | `192.168.1.207` / `d8:43:ae:a1:69:06` (wired Ethernet; Wi-Fi is off) |
| Board | MSI B550-A PRO (MS-7C56), BIOS `E7C56AMS.AJ1`; 4 DIMM slots, **max 128 GB**, dual channel DDR4 |
| CPU / RAM | Ryzen 7 5700X (8c/16t); 32 GB = 4 × 8 GB at 2667 MHz (XMP not enabled) |
| GPU | NVIDIA GeForce RTX 4070, 12 GB VRAM (driver 616.56) |
| Disk | one 1 TB Kingston NVMe (C:), ~526 GB free on 2026-11-28 (WizTree agrees; an earlier 299 GB reading was wrong) |
| OS | Windows 11, build 10.0.26300 |

The PC does not answer ping (Windows firewall). Test "awake" with the Sunshine port: `192.168.1.207:47989`.

## Access (SSH, from the server)
- OpenSSH Server on the PC, **key only for Hermes**, firewall rule allows only `192.168.1.211` (the server). Set up once
  with [scripts/pc-ssh-setup.ps1](scripts/pc-ssh-setup.ps1) (admin PowerShell on the PC).
- Hermes's key: `~hermes/.ssh/id_ed25519_gamepc` (mode **600**; it was created 640 and ssh refused it), host alias `gamepc`
  (`User newte`) in `~hermes/.ssh/config`. Test: `ssh gamepc whoami`.
- Because the account is an administrator, the key lives in `C:\ProgramData\ssh\administrators_authorized_keys`, not in
  the user's `.ssh` folder.
- Quoting tip: complex PowerShell through `ssh gamepc "..."` breaks on `$` and quotes. Send it as
  `powershell -NoProfile -EncodedCommand <base64 of UTF-16LE script>`.

## Wake on LAN (works, tested 2026-11-28: Sunshine answered 7 s after the packet)
Needed all three of:
1. **BIOS** (Delete at boot, Advanced mode): Settings → Advanced → *Wake Up Event Setup* → **Resume By PCI-E/Networking
   Device = Enabled** and **Wake Up Event By = OS**; *Power Management Setup* → **ErP Ready = Disabled**.
2. **Windows adapter settings:** Device Manager → Ethernet adapter → Power Management and Advanced ("Wake on Magic
   Packet" enabled). Ticking boxes alone did not arm the card: it must appear in `powercfg /devicequery wake_armed`
   (initially only the mouse and keyboard did). Fix with
   `Set-NetAdapterPowerManagement -Name "Ethernet" -WakeOnMagicPacket Enabled` and
   `powercfg /deviceenablewake "<adapter description>"`.
3. **Sleep, not shutdown** (modern standby is not used: `powercfg /a` showed S3).

Wake from the server: `python3 -I projects/gaming-pc/scripts/wake-pc.py` (sends to `192.168.1.255` ports 9/7 **bound to
the Ethernet interface** — the server also has Wi-Fi — then polls Sunshine). Moonlight on the laptop stores the same
MAC for its own wake button (not tested from the TV yet).

Lessons: several earlier "no wake" tests ran while the PC was not really in sleep (the mouse had stopped waking it too);
check that the PC is genuinely asleep (Sunshine port closed) and wait up to ~3 min before concluding. Sleep it unlocked:
Settings → Accounts → Sign-in options → require sign-in *Never* (Sunshine streams badly to a locked PC).

## Controller dead in Big Picture until you click the PC (fix attempt, 2026-11-29)
Symptom: Moonlight (laptop) wakes the PC and starts "Steam Big Picture"; the picture is fine but the controller does nothing
until someone clicks the Steam window with a mouse on the PC. Cause (matches many Moonlight reports): Steam only reads the pad while
its window is the Windows foreground window, and Sunshine's detached `steam://open/bigpicture` launch does not guarantee that.
Fix: [scripts/sunshine-focus-launcher.ps1](scripts/sunshine-focus-launcher.ps1) is a Sunshine prep-cmd "do" entry on the
*Steam Big Picture* app (apps.json, backup `apps.json.bak-hermes-20261129` next to it); it starts
[scripts/sunshine-focus-steam.ps1](scripts/sunshine-focus-steam.ps1) detached, which waits for the "Steam Big Picture Mode"
window and forces it to the foreground (Alt tap + AttachThreadInput + SetForegroundWindow; stops after success or 5 tries, so it
never fights a game for focus). Files on the PC: `C:\Users\newte\sunshine-scripts\`, log `focus.log` there. The detached helper
is deliberate: Sunshine waits for prep commands (the window does not exist yet) and, if the app command itself lived >5 s, would treat
it as the app and end the stream when it exited. Prep commands run in the user's session (Sunshine runs in session 1), which a
plain SSH session cannot reach: test the helper with a scheduled task using `New-ScheduledTaskPrincipal -LogonType Interactive`.
Sunshine was restarted after editing apps.json (not known whether it re-reads the file by itself). Status: helper verified on the
PC (found and focused the window).

**Result of the real test (2026-11-29 09:57):** Steam closed (`steam.exe -shutdown`, exits cleanly in <40 s), PC put to sleep
(`[System.Windows.Forms.Application]::SetSuspendState('Suspend',$false,$false)`; the `rundll32 powrprof.dll,SetSuspendState`
shortcut hibernates when hibernation is on), woken and Big Picture started from Moonlight on the laptop: **the controller
worked without any click on the PC.** Caveat: `focus.log` shows the helper ran from Sunshine (prep-cmd and the Sunshine restart
work: window found after 3.6 s) but **Big Picture was already the foreground window, so the helper did nothing that time.**
So the click-first failure is intermittent, and this run does not prove the helper fixed it; it is cheap insurance. Next time the
controller fails, read `focus.log`: "focus attempt 1 ... = True" without "already the foreground window" means it took focus
and saved the day; "gave up after 5 attempts" means focus is not the cause.

## Game streaming
Sunshine on the PC (web UI `https://localhost:47990`), ViGEmBus 1.22.0 + Xbox 360 pad (the LizardByte virtual HID driver
is paid and not needed). Moonlight on the laptop (`ubuntu-bootstrap/laptop-install`) is paired; apps: *Desktop*,
*Steam Big Picture*. A full stream session from the laptop has not been tested yet.

## Local AI (see ai-testing.md)
- **Ollama 0.40.19** (winget `Ollama.Ollama`). Models in `C:\ollama\models` (machine env `OLLAMA_MODELS`). The server runs
  as the SYSTEM scheduled task **OllamaServe**, started on demand, API on `127.0.0.1:11434` only
  ([scripts/ollama-serve-task.ps1](scripts/ollama-serve-task.ps1)). `Start-ScheduledTask OllamaServe` /
  `schtasks /End /TN OllamaServe`. A server started from an SSH session dies with the session, and the `ollama` CLI in this
  version launches the tray app (fails with no desktop: "Unable to init instance") — set `OLLAMA_HOST=127.0.0.1:11434`
  and the CLI talks to the running server instead.
- **Strata 0.2.23** (terminal build 0.1.70), installed to `%LOCALAPPDATA%\Strata` for `newte` (no admin). The installer
  script was read before running; it verifies a SHA-256 checksum and a signature. Full path to the CLI:
  `C:\Users\newte\AppData\Local\Strata\terminal\current\bin\strata.cmd` (call it with `cmd /c`; PATH is only updated for
  new interactive sessions). API (OpenAI/Anthropic compatible) on `127.0.0.1:8080`.
- Strata also runs as a SYSTEM scheduled task, **StrataServe** ([scripts/strata-serve-task.ps1](scripts/strata-serve-task.ps1)), because `strata launch --no-tui` from an SSH session dies with the session. Log: `C:\ProgramData\strata-serve.log`; API `127.0.0.1:8080`.
- Only one of Ollama/Strata should hold the GPU at a time (12 GB): stop OllamaServe before launching Strata.

## whisper.cpp transcription server for Storyteller (added 2026-12-05)

Storyteller (container on the server, `docker-compose.mediaserver.yml`) aligns an ebook with its audiobook by transcribing the audio with Whisper. That is hours of work on the server's 4 CPU cores, so transcription is offloaded to this PC's RTX 4070 (12 GB).

- **What runs:** `whisper-server.exe` from the whisper.cpp CUDA 12.4 Windows build, model `ggml-large-v3-turbo.bin` (1.6 GB), private ffmpeg for `--convert`. All under `C:\whisper` (`bin`, `models`, `dl`). Listens on `0.0.0.0:8080`, path `/audio/transcriptions`. Log: `C:\whisper\server.log`.
- **Install:** `scripts/whisper-install.ps1` (idempotent; finds the newest whisper.cpp release that ships `whisper-bin-win-cuda-12.4.0-x64.zip`, downloads the model and ffmpeg). Run it as a scheduled task or foreground `ssh gamepc "powershell -NoProfile -ExecutionPolicy Bypass -File C:\whisper\install.ps1"`; a backgrounded `Start-Process` over ssh produced an empty log and was unreliable.
- **Start at boot:** scheduled task `WhisperServe` (SYSTEM, at startup) runs `C:\whisper\run-server.ps1` (`scripts/whisper-run-server.ps1`). Same pattern as `OllamaServe`.
- **Firewall:** inbound TCP 8080 allowed **only from 192.168.1.211** (rule "Whisper server (excessum only)"). The server has no authentication, so never widen that rule.
- **Verified 2026-12-05:** the server, from 192.168.1.211, got `HTTP 200` and `{"text": ...}` for a test WAV from `http://192.168.1.207:8080/audio/transcriptions`; the CUDA backend loaded on the 4070. A real audiobook has not been transcribed yet.
- **Note:** a python process (Strata?) already listens on `127.0.0.1:8080`; whisper binds `0.0.0.0:8080` alongside it without a clash. Move whisper to another port if one of them starts failing.
- **In Storyteller:** set declaratively in `docker/storyteller.config.json` (engine `whisper-server`, URL `http://192.168.1.207:8080`, no API key). The server runs with `--suppress-nst` (recommended by Storyteller's community guide for alignment). To restart it after editing `run-server.ps1`: `taskkill /im whisper-server.exe /f`, wait a few seconds, then `schtasks /run /tn WhisperServe` (running it while the old instance's task is still 'running' does nothing).
- **GPU contention:** a game streamed over Sunshine and a transcription share the same GPU; the 4070 handles both in practice (GTA IV used 15-16% GPU), but check if a stream stutters while a book is aligning.
