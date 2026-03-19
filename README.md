# Incident-Auto-diagnosis-tool

# sysmon.sh — Linux System Health Monitor

A single bash script that checks the health of your Linux system and tells you what's wrong — and why. No agents, no dashboards, no extra dependencies. Run it and get a report.

Written by Taniya Verma.

---

## What it does

It monitors the things that actually cause problems: CPU spikes, memory leaks, full disks, dead services, network issues, and suspicious log entries. When something looks off, it doesn't just flag it — it digs in. High CPU? It shows you the top offending processes. Full disk? It lists the biggest directories. Dead service? It pulls the last few journal lines so you know why it crashed.

---

## What it checks

- **CPU** — alerts above 80%, lists top processes by usage
- **Memory** — tracks RAM and swap, detects OOM killer activity in dmesg
- **Disk** — warns at 70%, critical at 85%, shows biggest space consumers per mount
- **Services** — checks sshd, chronyd, firewalld, NetworkManager; dumps journal output on failure
- **Network** — pings 8.8.8.8 and 1.1.1.1, reports latency, checks routes and DNS if unreachable
- **Logs** — scans /var/log for keywords like error, oom, segfault, panic, denied; falls back to journald

---

## Getting started

```bash
# make it executable
chmod +x monitor.sh

# run it
./monitor.sh

# schedule it every 30 minutes via cron
*/30 * * * * /path/to/monitor.sh >> /dev/null 2>&1
```

Logs are written to `./logs/` — a timestamped daily run log and a separate alerts file.

---

## Configuration

Edit the CONFIG block at the top of the script:

```bash
CPU_THRESHOLD=80        # % usage before alert
MEM_THRESHOLD=80        # % usage before alert
DISK_THRESHOLD=85       # % usage before alert

SERVICES=("sshd" "chronyd" "firewalld" "NetworkManager")
NETWORK_HOSTS=("8.8.8.8" "1.1.1.1")
SYSTEM_LOGS=("/var/log/messages" "/var/log/syslog" "/var/log/dmesg")
```

Add your own services, swap in internal hosts for network checks, adjust thresholds to fit your environment.

---

## Output

Each check prints one of three statuses:

```
[OK]    Service sshd is running
[WARN]  Disk /home: 72% used
[CRIT]  CPU Usage: 94.2% (threshold: 80%)
          → Auto-Diagnosis:
            Top CPU-consuming processes:
            PID:1234   CPU:45.2  CMD:python3
```

At the end, a summary tells you how many alerts were generated and where the alert log lives.

---

## Requirements

- Bash 4+
- Standard Linux utilities: `top`, `free`, `df`, `ps`, `ping`, `ip`, `systemctl`, `journalctl`, `dmesg`, `bc`
- Read access to system log files (some checks need root or appropriate permissions)

---

## Log files

| File | Contents |
|---|---|
| `./logs/sysmon_YYYY-MM-DD.log` | Full run log with all check results |
| `./logs/alerts_YYYY-MM-DD.log` | Only warnings and critical alerts |

---

## Extending it

The script is organized into functions — one per check — so it's easy to add your own. Drop a new `check_*` function and call it from `main()` at the bottom. The `log`, `alert`, `status_ok`, `status_warn`, and `status_crit` helpers handle formatting consistently.
