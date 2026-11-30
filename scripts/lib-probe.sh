#!/usr/bin/env bash
# Background probe: calls the load balancer every 0.5 s and records timestamp, status, latency.
PROBE_FILE=""
PROBE_PID=""

start_probe() {
  PROBE_FILE=$(mktemp /tmp/fleet-probe.XXXXXX)
  (
    while true; do
      out=$(curl -s -o /dev/null -m 3 -w '%{http_code} %{time_total}' "$1/health" 2>/dev/null) || true
      [[ -n "$out" ]] || out="000 3.000"
      printf '%s %s\n' "$(date +%s)" "$out" >> "$PROBE_FILE"
      sleep 0.5
    done
  ) &
  PROBE_PID=$!
  disown "$PROBE_PID" 2>/dev/null || true
}

stop_probe() {
  if [[ -n "$PROBE_PID" ]]; then kill "$PROBE_PID" 2>/dev/null || true; PROBE_PID=""; fi
}

probe_pct() {  # probe_pct 0.95
  awk '{print $3}' "$PROBE_FILE" | sort -n | awk -v p="$1" '
    {a[NR]=$1}
    END{ if(NR==0){printf "0.000"; exit}
         i=int(NR*p); if(i<NR*p) i++; if(i<1) i=1; printf "%.3f", a[i] }'
}

probe_stats() {  # prints: requests availability non200 mean p50 p95 max outage_window
  local n bad first last avail mean mx window=0
  n=$(wc -l < "$PROBE_FILE" | tr -d ' ')
  bad=$(awk '$2!=200{c++} END{print c+0}' "$PROBE_FILE")
  first=$(awk '$2!=200{print $1; exit}' "$PROBE_FILE")
  last=$(awk '$2!=200{l=$1} END{print l}' "$PROBE_FILE")
  avail=$(awk -v n="$n" -v b="$bad" 'BEGIN{ if(n==0) print "0.00"; else printf "%.2f", (n-b)*100/n }')
  mean=$(awk '{s+=$3} END{ if(NR==0) printf "0.000"; else printf "%.3f", s/NR }' "$PROBE_FILE")
  mx=$(awk '{ if($3>m) m=$3 } END{printf "%.3f", m}' "$PROBE_FILE")
  if [[ -n "$first" ]]; then window=$((last - first + 1)); fi
  PS_REQ=$n; PS_AVAIL=$avail; PS_BAD=$bad; PS_MEAN=$mean; PS_MAX=$mx; PS_WINDOW=$window
  PS_P50=$(probe_pct 0.50); PS_P95=$(probe_pct 0.95)
}

probe_summary() {
  probe_stats
  echo "client impact (whole run): requests=$PS_REQ availability=$PS_AVAIL non200=$PS_BAD mean=$PS_MEAN p50=$PS_P50 p95=$PS_P95 max=$PS_MAX outage_window=$PS_WINDOW"
}
