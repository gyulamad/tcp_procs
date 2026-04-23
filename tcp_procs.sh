#!/bin/bash
# tcp_procs.sh - List all processes listening on TCP ports
#                Pass a PID as argument to inspect a specific process

if ! command -v ss &>/dev/null && ! command -v netstat &>/dev/null; then
    echo "Error: neither 'ss' nor 'netstat' found. Install iproute2 or net-tools." >&2
    exit 1
fi

# Re-run with sudo if not already root
if [ "$EUID" -ne 0 ]; then
    echo "[Info] Re-running with sudo to resolve all process names..."
    exec sudo "$0" "$@"
fi

# ─── PID DETAIL MODE ────────────────────────────────────────────────────────
if [ -n "$1" ]; then
    PID=$1

    if [ ! -d "/proc/$PID" ]; then
        echo "Error: No process found with PID $PID" >&2
        exit 1
    fi

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "  Process details for PID: $PID"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # Executable name
    exe_name=$(cat /proc/$PID/comm 2>/dev/null || echo "?")
    printf "  %-18s %s\n" "Name:"        "$exe_name"

    # Full executable path
    exe_path=$(readlink /proc/$PID/exe 2>/dev/null || echo "?")
    printf "  %-18s %s\n" "Executable:"  "$exe_path"

    # Full command line
    cmdline=$(cat /proc/$PID/cmdline 2>/dev/null | tr '\0' ' ' | sed 's/ $//')
    printf "  %-18s %s\n" "Command:"     "${cmdline:-?}"

    # Working directory
    cwd=$(readlink /proc/$PID/cwd 2>/dev/null || echo "?")
    printf "  %-18s %s\n" "Working dir:" "$cwd"

    # Owner
    owner=$(stat -c%U /proc/$PID 2>/dev/null || echo "?")
    printf "  %-18s %s\n" "User:"        "$owner"

    # Start time (approximate via /proc/PID/stat field 22 + system boot)
    if [ -f /proc/$PID/stat ]; then
        btime=$(grep btime /proc/stat | awk '{print $2}')
        startclk=$(awk '{print $22}' /proc/$PID/stat)
        clk_tck=$(getconf CLK_TCK 2>/dev/null || echo 100)
        start_epoch=$(( btime + startclk / clk_tck ))
        start_time=$(date -d "@$start_epoch" "+%Y-%m-%d %H:%M:%S" 2>/dev/null || echo "?")
        printf "  %-18s %s\n" "Started:"     "$start_time"
    fi

    # TCP ports this PID holds
    echo ""
    echo "  TCP ports:"
    ss -tlnp 2>/dev/null | grep "pid=$PID," | awk -v pid="$PID" '{
        n = split($4, addr, ":")
        port = addr[n]
        printf "    %-6s\n", port
    }' | sort -n | while read -r port; do
        svc=$(grep -m1 -w "${port}/tcp" /etc/services 2>/dev/null | awk '{print $1}')
        [ -z "$svc" ] && svc="unknown"
        printf "    %-6s  (%s)\n" "$port" "$svc"
    done

    # Open files / sockets summary
    echo ""
    echo "  Open file descriptors:"
    total=$(ls /proc/$PID/fd 2>/dev/null | wc -l)
    sockets=$(ls -la /proc/$PID/fd 2>/dev/null | grep -c socket)
    printf "    Total: %s  (sockets: %s)\n" "$total" "$sockets"

    # Environment hints — app/project name clues
    echo ""
    echo "  Environment hints:"
    cat /proc/$PID/environ 2>/dev/null | tr '\0' '\n' \
        | grep -E "^(PORT|APP|NAME|NODE_ENV|npm_package_name|VIRTUAL_ENV|PWD|SERVICE|RAILS_ENV|RACK_ENV|DJANGO)" \
        | sed 's/^/    /'

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    exit 0
fi

# ─── LIST MODE ───────────────────────────────────────────────────────────────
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

get_rows | sort -k1,1n | awk '!seen[$1]++' | while read -r port pid exe user; do
    svc=$(lookup_service "$port")
    [ -z "$svc" ] && svc="?"
    printf "%-7s %-7s %-20s %-18s %s\n" "$port" "$pid" "$exe" "$user" "$svc"
done

# ================ Help ==================

# Get the directory where THIS script is located (handles symlinks)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="${BASH_SOURCE[0]}"

echo "[Info] To see more details use: $SCRIPT_NAME <PID>"
