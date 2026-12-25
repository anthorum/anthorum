#!/bin/bash
# Mac side: run one point on the Studio and wait (cap 90 min). Prints the METRICS line, never note text.
#   tool/distill/curve.sh <model> <n> <epochs> <tag> [extra train_eval args]
HOST=${STUDIO_SSH:?set STUDIO_SSH to user@host of the Studio}
S="ssh -i $HOME/.ssh/techlab -o ConnectTimeout=20 -o ServerAliveInterval=30 $HOST"
M=$1; N=$2; E=$3; T=$4; shift 4
scp -i ~/.ssh/techlab -q "$(dirname "$0")"/{common.py,train_eval.py,run_point.ps1} $HOST:distill/ || exit 1
$S "powershell -NoProfile -ExecutionPolicy Bypass -File distill\\run_point.ps1 -Model $M -N $N -Epochs $E -Tag $T -Extra \"$*\"" || exit 1
for _ in $(seq 1 ${CAP:-180}); do   # 180 x 30 s = 90 min
  sleep 30
  alive=0; $S "powershell -NoProfile -Command \"if (Get-CimInstance Win32_Process -Filter \\\"name='python.exe'\\\" | Where-Object CommandLine -match 'train_eval') { exit 0 } else { exit 1 }\"" && alive=1
  $S "type distill\\runs\\$T\\metrics.json" 2>/dev/null | grep -q '"n"' && { $S "type distill\\runs\\$T\\metrics.json" | tr -d '\n '; echo; exit 0; }
  [ $alive = 1 ] || { echo "train_eval gone, no metrics"; $S "findstr /v Warn distill\\logs\\$T.err" | tail -15; exit 2; }
done
echo "over 90 min"; exit 3
