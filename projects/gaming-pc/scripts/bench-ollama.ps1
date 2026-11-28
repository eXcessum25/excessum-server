# Usage (on the PC, after Start-ScheduledTask OllamaServe):  .\bench-ollama.ps1 qwen3:30b
# Three identical generations; run 1 includes model load, so compare runs 2 and 3.
param([string]$Model = "qwen3:8b")
for($i=1;$i -le 3;$i++){
  $body = @{ model=$Model; prompt="Write a short paragraph about the history of the bicycle."; stream=$false; think=$false; options=@{ num_predict=250 } } | ConvertTo-Json
  $r = Invoke-RestMethod -Uri http://127.0.0.1:11434/api/generate -Method Post -Body $body -ContentType "application/json" -TimeoutSec 600
  "RUN$i tokens=$($r.eval_count) tok_per_s=$([math]::Round($r.eval_count/($r.eval_duration/1e9),1)) prompt_tok_per_s=$([math]::Round($r.prompt_eval_count/([math]::Max($r.prompt_eval_duration,1)/1e9),0)) load_s=$([math]::Round($r.load_duration/1e9,1))"
}
$ps = Invoke-RestMethod http://127.0.0.1:11434/api/ps
"PS " + (($ps.models | ForEach-Object { $_.name + " total_gb=" + [math]::Round($_.size/1GB,1) + " in_vram_gb=" + [math]::Round($_.size_vram/1GB,1) }) -join "; ")
