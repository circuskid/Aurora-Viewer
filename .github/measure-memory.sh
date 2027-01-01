#!/usr/bin/env bash
# Writes the state of the machine every 5 seconds and sends it out every 15
# (into a check run), so that the last lines are kept when the machine is lost.
# measure-memory.sh <name of the check run>; needs GH_TOKEN, REPO, SHA
set -u
LOG=${LOG:-/tmp/memory.log}; API=https://api.github.com/repos/$REPO/check-runs
call() { # method url body-file
  curl -sS -m 12 -X "$1" -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" "$2" --data-binary @"$3"; }
body() { tail -c 60000 "$LOG" | jq -Rs --arg n "$1" --arg s "$SHA" --arg t "$(tail -n 1 "$LOG" | cut -c1-200)" \
  '{name:$n,head_sha:$s,status:"in_progress",output:{title:"Memory log",summary:$t,text:("```\n"+.+"\n```")}}' > "$LOG.json"; }
avg() { awk -v k="$1" '$1==k { sub("avg10=","",$2); print $2 }' "/proc/pressure/$2"; }
echo "time  avail_MB swap_used_MB disk_free_MB load1 mem_some mem_full io_full | largest processes (MB) | rustc count" > "$LOG"
body "$1"; id=$(call POST "$API" "$LOG.json" | jq -r .id); echo "check run $id"
i=0; seen=0
while sleep 5; do
  m=$(awk '/^MemAvailable/{a=$2} /^SwapTotal/{t=$2} /^SwapFree/{f=$2} END{printf "%d %d", a/1024, (t-f)/1024}' /proc/meminfo)
  top=$(ps -eo rss=,comm=,args= --sort=-rss | head -n 3 | awk '{ n=$2; for(j=3;j<NF;j++) if($j=="--crate-name") n=$2":"$(j+1); printf "%d %s, ", $1/1024, n }')
  echo "$(date +%T) $m $(df --output=avail -m / | tail -n 1 | tr -d ' ') $(cut -d' ' -f1 /proc/loadavg) $(avg some memory) $(avg full memory) $(avg full io) | $top| $(pgrep -xc rustc)" >> "$LOG"
  k=$(dmesg 2>/dev/null | grep -Ei 'out of memory|oom-kill|killed process|hung task|blocked for more' | tail -n +$((seen + 1)))
  if [ -n "$k" ]; then echo "$k" | cut -c1-240 | sed 's/^/KERNEL /' >> "$LOG"; seen=$((seen + $(echo "$k" | wc -l))); fi
  i=$((i + 1)); if [ $((i % 3)) = 0 ]; then body "$1"; call PATCH "$API/$id" "$LOG.json" > /dev/null 2>> "$LOG" || echo "$(date +%T) could not send" >> "$LOG"; fi
done
