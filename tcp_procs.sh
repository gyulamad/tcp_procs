#!/bin/bash
# tcp_procs.sh - List all processes listening on TCP ports

if ! command -v ss &>/dev/null && ! command -v netstat &>/dev/null; then
    echo "Error: neither 'ss' nor 'netstat' found. Install iproute2 or net-tools." >&2
    exit 1
fi

# Re-run with sudo if not already root
if [ "$EUID" -ne 0 ]; then
    echo "[Info] Re-running with sudo to resolve all process names..."
    exec sudo "$0" "$@"
fi

# Lookup service name from /etc/services using bash (avoids nested quote hell in awk)
lookup_service() {
    local port=$1
    grep -m1 -w "${port}/tcp" /etc/services 2>/dev/null | awk '{print $1}'
}
export -f lookup_service

printf "%-7s %-7s %-20s %-18s %s\n" "PORT" "PID" "EXECUTABLE" "USER" "SERVICE"
printf "%-7s %-7s %-20s %-18s %s\n" "-------" "-------" "--------------------" "------------------" "-------"

get_rows() {
    if command -v ss &>/dev/null; then
        ss -tlnp 2>/dev/null | awk 'NR>1 {
            n = split($4, addr, ":")
            port = addr[n]

            pid = ""; exe = "?"; user = "?"
            tmp = $6
            if (sub(/.*pid=/, "", tmp)) {
                pid = tmp
                sub(/,.*/, "", pid)
            }

            if (pid != "") {
                cmd = "cat /proc/" pid "/comm 2>/dev/null"
                cmd | getline exe; close(cmd)
                cmd = "stat -c%U /proc/" pid " 2>/dev/null"
                cmd | getline user; close(cmd)
            }

            if (port ~ /^[0-9]+$/ && port+0 > 0)
                printf "%s %s %s %s\n", port, (pid ? pid : "?"), exe, user
        }'
    else
        netstat -tlnp 2>/dev/null | awk 'NR>2 {
            n = split($4, addr, ":")
            port = addr[n]
            split($7, proc, "/")
            pid = proc[1]; exe = proc[2] ? proc[2] : "?"

            user = "?"
            if (pid ~ /^[0-9]+$/) {
                cmd = "stat -c%U /proc/" pid " 2>/dev/null"
                cmd | getline user; close(cmd)
            }

            if (port ~ /^[0-9]+$/ && port+0 > 0)
                printf "%s %s %s %s\n", port, (pid ? pid : "?"), exe, user
        }'
    fi
}

# Deduplicate by port, then enrich with service name via bash
get_rows | sort -k1,1n | awk '!seen[$1]++' | while read -r port pid exe user; do
    svc=$(lookup_service "$port")
    [ -z "$svc" ] && svc="?"
    printf "%-7s %-7s %-20s %-18s %s\n" "$port" "$pid" "$exe" "$user" "$svc"
done