# whisper.cpp HTTP server for Storyteller's "whisper-server" transcription engine (CUDA build, RTX 4070).
# Started at boot by the WhisperServe scheduled task (SYSTEM). Reachable only from the excessum server (firewall rule
# "Whisper server (excessum only)"). The server has NO authentication, so keep that rule's remote address restricted.
# --convert needs ffmpeg on PATH (private copy in C:\whisper\bin). Log: C:\whisper\server.log
$env:PATH = 'C:\whisper\bin;' + $env:PATH
Set-Location C:\whisper\bin
& .\whisper-server.exe -m C:\whisper\models\ggml-large-v3-turbo.bin --host 0.0.0.0 --port 8080 --inference-path /audio/transcriptions --suppress-nst --convert *> C:\whisper\server.log
