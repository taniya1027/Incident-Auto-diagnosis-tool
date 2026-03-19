#!/bin/bash
# ============================================================
#  Linux System Health Monitor + Incident Auto-Diagnosis Tool
#  Author: Taniya Verma
#  Description: Monitors CPU, memory, disk, services, logs,
#               and network. Auto-diagnoses incidents and logs
#               findings with severity levels.
# ============================================================

# ---------- CONFIG ----------
LOG_DIR="./logs"
LOG_FILE="$LOG_DIR/sysmon_$(date +%F).log"
ALERT_FILE="$LOG_DIR/alerts_$(date +%F).log"

CPU_THRESHOLD=80       # % usage
MEM_THRESHOLD=80       # % usage
DISK_THRESHOLD=85      # % usage

# Services to monitor (space-separated)
SERVICES=("sshd" "chronyd" "firewalld" "NetworkManager")

# Hosts to check for network connectivity
NETWORK_HOSTS=("8.8.8.8" "1.1.1.1")

# Log files to scan for errors
SYSTEM_LOGS=("/var/log/messages" "/var/log/syslog" "/var/log/dmesg")

# Keywords to look for in logs
LOG_KEYWORDS=("error" "failed" "critical" "oom" "segfault" "panic" "denied")

# Colors
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# ---------- SETUP ----------
mkdir -p "$LOG_DIR"

# ---------- HELPERS ----------
timestamp() {
    date '+%Y-%m-%d %H:%M:%S'
}

log() {
    local level="$1"
    local msg="$2"
    echo "[$(timestamp)] [$level] $msg" >> "$LOG_FILE"
}

alert() {
    local level="$1"
    local msg="$2"
    echo "[$(timestamp)] [$level] $msg" >> "$ALERT_FILE"
    echo "[$(timestamp)] [$level] $msg" >> "$LOG_FILE"
}

print_header() {
    echo -e "\n${BOLD}${CYAN}============================================${NC}"
    echo -e "${BOLD}${CYAN}  Linux System Health Monitor              ${NC}"
    echo -e "${BOLD}${CYAN}  $(timestamp)                  ${NC}"
    echo -e "${BOLD}${CYAN}============================================${NC}"
}

print_section() {
    echo -e "\n${BOLD}── $1 ──${NC}"
    log "INFO" "=== Checking: $1 ==="
}

status_ok()   { echo -e "  ${GREEN}[OK]${NC}    $1"; }
status_warn() { echo -e "  ${YELLOW}[WARN]${NC}  $1"; }
status_crit() { echo -e "  ${RED}[CRIT]${NC}  $1"; }

# ---------- 1. CPU CHECK ----------
check_cpu() {
    print_section "CPU Usage"

    # Get CPU idle % and calculate usage
    local cpu_idle
    cpu_idle=$(top -bn1 | grep "Cpu(s)" | awk '{print $8}' | tr -d '%,')
    # Fallback if top format differs
    if [[ -z "$cpu_idle" ]]; then
        cpu_idle=$(vmstat 1 1 | awk 'NR==3{print $15}')
    fi

    local cpu_usage
    cpu_usage=$(echo "100 - $cpu_idle" | bc 2>/dev/null || echo "N/A")

    if [[ "$cpu_usage" == "N/A" ]]; then
        status_warn "Could not determine CPU usage"
        log "WARN" "CPU usage check failed"
        return
    fi

    local cpu_int=${cpu_usage%.*}
    log "INFO" "CPU Usage: ${cpu_usage}%"

    if (( cpu_int >= CPU_THRESHOLD )); then
        status_crit "CPU Usage: ${cpu_usage}% (threshold: ${CPU_THRESHOLD}%)"
        alert "CRITICAL" "High CPU usage: ${cpu_usage}%"

        # Auto-diagnosis
        echo -e "  ${RED}  → Auto-Diagnosis:${NC}"
        echo    "    Top CPU-consuming processes:"
        ps aux --sort=-%cpu | awk 'NR<=6 && NR>1 {printf "    PID:%-6s CPU:%-6s CMD:%s\n", $2, $3, $11}'
        log "INFO" "Auto-diagnosed high CPU - listed top processes"
    else
        status_ok "CPU Usage: ${cpu_usage}%"
    fi
}

# ---------- 2. MEMORY CHECK ----------
check_memory() {
    print_section "Memory Usage"

    local mem_total mem_used mem_pct
    mem_total=$(free -m | awk '/^Mem:/{print $2}')
    mem_used=$(free -m | awk '/^Mem:/{print $3}')
    mem_pct=$(awk "BEGIN {printf \"%.1f\", ($mem_used/$mem_total)*100}")

    local mem_int=${mem_pct%.*}
    log "INFO" "Memory Usage: ${mem_pct}% (${mem_used}MB / ${mem_total}MB)"

    if (( mem_int >= MEM_THRESHOLD )); then
        status_crit "Memory: ${mem_pct}% used (${mem_used}MB / ${mem_total}MB)"
        alert "CRITICAL" "High memory usage: ${mem_pct}% (${mem_used}/${mem_total}MB)"

        # Auto-diagnosis
        echo -e "  ${RED}  → Auto-Diagnosis:${NC}"
        echo    "    Top memory-consuming processes:"
        ps aux --sort=-%mem | awk 'NR<=6 && NR>1 {printf "    PID:%-6s MEM:%-6s CMD:%s\n", $2, $4, $11}'

        # Check for OOM killer activity
        if dmesg | grep -qi "oom"; then
            echo -e "  ${RED}    ⚠ OOM Killer has been triggered recently!${NC}"
            alert "CRITICAL" "OOM Killer detected in dmesg"
        fi
    else
        status_ok "Memory: ${mem_pct}% used (${mem_used}MB / ${mem_total}MB)"
    fi

    # Swap check
    local swap_total swap_used
    swap_total=$(free -m | awk '/^Swap:/{print $2}')
    swap_used=$(free -m | awk '/^Swap:/{print $3}')

    if (( swap_total > 0 )); then
        local swap_pct
        swap_pct=$(awk "BEGIN {printf \"%.1f\", ($swap_used/$swap_total)*100}")
        log "INFO" "Swap Usage: ${swap_pct}% (${swap_used}MB / ${swap_total}MB)"
        if (( ${swap_pct%.*} >= 50 )); then
            status_warn "Swap: ${swap_pct}% used (${swap_used}MB / ${swap_total}MB)"
            alert "WARNING" "High swap usage: ${swap_pct}%"
        else
            status_ok "Swap: ${swap_pct}% used (${swap_used}MB / ${swap_total}MB)"
        fi
    fi
}

# ---------- 3. DISK CHECK ----------
check_disk() {
    print_section "Disk Usage"

    local issues=0
    while IFS= read -r line; do
        local pct mount fs
        pct=$(echo "$line" | awk '{print $5}' | tr -d '%')
        mount=$(echo "$line" | awk '{print $6}')
        fs=$(echo "$line" | awk '{print $1}')

        log "INFO" "Disk $mount: ${pct}% used"

        if (( pct >= DISK_THRESHOLD )); then
            status_crit "Disk $mount: ${pct}% used"
            alert "CRITICAL" "Disk $mount at ${pct}% — filesystem: $fs"

            # Auto-diagnosis: find largest directories
            echo -e "  ${RED}  → Auto-Diagnosis: Top space consumers in $mount${NC}"
            du -sh "$mount"/* 2>/dev/null | sort -rh | head -5 | awk '{printf "    %s\t%s\n", $1, $2}'
            issues=$((issues+1))
        elif (( pct >= 70 )); then
            status_warn "Disk $mount: ${pct}% used"
            alert "WARNING" "Disk $mount at ${pct}%"
        else
            status_ok "Disk $mount: ${pct}% used"
        fi
    done < <(df -h --output=source,size,used,avail,pcent,target | grep -v "tmpfs\|devtmpfs\|efivarfs\|Filesystem" | grep -v "^$")
}

# ---------- 4. SERVICE CHECK ----------
check_services() {
    print_section "Service Status"

    for svc in "${SERVICES[@]}"; do
        if systemctl is-active --quiet "$svc" 2>/dev/null; then
            status_ok "Service $svc is running"
            log "INFO" "Service $svc: active"
        else
            # Check if service exists
            if systemctl list-units --all | grep -q "$svc"; then
                status_crit "Service $svc is DOWN"
                alert "CRITICAL" "Service $svc is not running"

                # Auto-diagnosis
                echo -e "  ${RED}  → Auto-Diagnosis:${NC}"
                echo    "    Last 5 journal lines for $svc:"
                journalctl -u "$svc" -n 5 --no-pager 2>/dev/null | awk '{print "    "$0}'
            else
                status_warn "Service $svc not found on this system (skipping)"
                log "WARN" "Service $svc not found"
            fi
        fi
    done
}

# ---------- 5. NETWORK CHECK ----------
check_network() {
    print_section "Network Connectivity"

    for host in "${NETWORK_HOSTS[@]}"; do
        if ping -c 1 -W 2 "$host" &>/dev/null; then
            local latency
            latency=$(ping -c 1 "$host" | grep "time=" | awk -F'time=' '{print $2}' | awk '{print $1}')
            status_ok "Reachable: $host (latency: ${latency}ms)"
            log "INFO" "Network $host: reachable, latency ${latency}ms"
        else
            status_crit "Unreachable: $host"
            alert "CRITICAL" "Cannot reach $host"

            # Auto-diagnosis
            echo -e "  ${RED}  → Auto-Diagnosis:${NC}"
            echo    "    Checking default route..."
            ip route show default 2>/dev/null | awk '{print "    "$0}' || echo "    No default route found"
            echo    "    Checking DNS..."
            cat /etc/resolv.conf 2>/dev/null | grep nameserver | awk '{print "    "$0}'
        fi
    done

    # Check interface status
    echo ""
    echo "  Network Interfaces:"
    ip -brief addr show | awk '{
        state=$2; color="";
        if (state=="UP") color="\033[0;32m";
        else color="\033[0;31m";
        printf "    %-12s %s%-6s\033[0m  %s\n", $1, color, $2, $3
    }'
    log "INFO" "Network interfaces checked"
}

# ---------- 6. LOG ANALYSIS ----------
check_logs() {
    print_section "System Log Analysis (last 100 lines)"

    local found_log=0

    for logfile in "${SYSTEM_LOGS[@]}"; do
        if [[ -f "$logfile" && -r "$logfile" ]]; then
            found_log=1
            echo "  Scanning: $logfile"
            log "INFO" "Scanning log file: $logfile"

            for keyword in "${LOG_KEYWORDS[@]}"; do
                local count
                count=$(tail -100 "$logfile" | grep -ic "$keyword" 2>/dev/null || echo 0)
                if (( count > 0 )); then
                    status_warn "Found $count '$keyword' occurrence(s) in $logfile"
                    alert "WARNING" "Log keyword '$keyword' found $count times in $logfile"

                    # Show last occurrence
                    echo    "    Last occurrence:"
                    tail -100 "$logfile" | grep -i "$keyword" | tail -1 | awk '{print "    "$0}'
                fi
            done
        fi
    done

    # Also check journald if no log files found
    if [[ $found_log -eq 0 ]]; then
        echo "  Scanning: journald (last 100 entries)"
        log "INFO" "Scanning journald"
        for keyword in "${LOG_KEYWORDS[@]}"; do
            local count
            count=$(journalctl -n 100 --no-pager 2>/dev/null | grep -ic "$keyword" || echo 0)
            if (( count > 0 )); then
                status_warn "Found $count '$keyword' occurrence(s) in journal"
                alert "WARNING" "Journal keyword '$keyword' found $count times"
                journalctl -n 100 --no-pager 2>/dev/null | grep -i "$keyword" | tail -1 | awk '{print "    Last: "$0}'
            fi
        done
    fi
}

# ---------- 7. SUMMARY ----------
print_summary() {
    echo -e "\n${BOLD}${CYAN}============================================${NC}"
    echo -e "${BOLD}  Summary${NC}"
    echo -e "${BOLD}${CYAN}============================================${NC}"

    local alert_count
    alert_count=$(wc -l < "$ALERT_FILE" 2>/dev/null || echo 0)

    if (( alert_count > 0 )); then
        echo -e "  ${RED}${BOLD}⚠  $alert_count alert(s) detected!${NC}"
        echo -e "  ${RED}   See: $ALERT_FILE${NC}"
    else
        echo -e "  ${GREEN}${BOLD}✓  All systems healthy. No alerts.${NC}"
    fi

    echo -e "  Full log: $LOG_FILE"
    echo -e "${BOLD}${CYAN}============================================${NC}\n"

    log "INFO" "Run complete. $alert_count alert(s) generated."
}

# ---------- MAIN ----------
main() {
    print_header
    log "INFO" "===== SysMon run started ====="

    check_cpu
    check_memory
    check_disk
    check_services
    check_network
    check_logs
    print_summary
}

main
