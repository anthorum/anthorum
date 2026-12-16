#!/bin/bash
# Take the Studio GPU for the distillation pilot and give it back however this ends.
#   tool/distill/gpu_hold.sh <stopfile>      holds until <stopfile> exists (or 12 h), then reloads Ornith and restarts the Mac jobs
cd "$(dirname "$0")/../.." || exit 1
STOP=${1:?stopfile}
JOBS="enrich transcribe worker screenshots screenshots.schedule retry"
restore() {
  python3 tool/championship/model_bench/studio_load.py ollama/ornith-1.5:35b 262144 && echo "ornith loaded"
  for job in $JOBS; do launchctl bootstrap "gui/$UID" "$HOME/Library/LaunchAgents/org.anthorum.$job.plist" 2>/dev/null; done
  echo "restored: jobs started"; touch "$STOP.restored"
}
trap restore EXIT
trap 'exit 1' INT TERM
rm -f "$STOP" "$STOP.restored"
for job in $JOBS; do
  launchctl bootout "gui/$UID/org.anthorum.$job" 2>/dev/null
  while launchctl print "gui/$UID/org.anthorum.$job" >/dev/null 2>&1; do sleep 1; done
done
python3 tool/distill/studio_unload.py
echo "gpu held"
for _ in $(seq 1 1440); do [ -f "$STOP" ] && exit 0; sleep 30; done
