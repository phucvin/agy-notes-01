---
name: agy-remote-control-keepalive
description: >-
  Set up a periodic keep-alive/watchdog to run `agy remote-control start` on a
  schedule (default every 20 minutes) on Linux using systemd user timers, cron,
  a lightweight container loop, or Antigravity `/schedule`. Use when the user
  wants `agy remote-control` to stay registered and running automatically,
  including handling machine sleep/wake catch-up.
---

# agy-remote-control-keepalive

Configure a Linux machine or container to periodically run `agy remote-control start` (default: every 20 minutes) so the Antigravity Remote Control daemon stays registered and running.

## 1. Detect the Environment

Run a quick probe before choosing a scheduler:

```bash
AGY_BIN="$(command -v agy)"
echo "agy: ${AGY_BIN:-not found}"
systemctl --user status >/dev/null 2>&1 && echo "systemd-user: yes" || echo "systemd-user: no"
command -v crontab >/dev/null 2>&1 && echo "crontab: yes" || echo "crontab: no"
echo "pid1: $(ps -p 1 -o comm= 2>/dev/null || true)"
```

Always use the **absolute path** (`$AGY_BIN`, e.g. `/home/user/.local/bin/agy`) in scheduled jobs so `PATH` differences in non-interactive shells do not break execution.

If the user passes extra flags for `agy remote-control start` (such as `--name <instance>` or `--session`), include them in the command.

## 2. Choose and Configure a Scheduler

Pick the first option supported by the environment (or the one the user prefers):

### Option A: `systemd` User Timer (Recommended on standard Linux)

Best for laptops, desktops, and systemd-based servers.

1. Create `~/.config/systemd/user/agy-remote-control.service`:

```ini
[Unit]
Description=Ensure agy remote-control daemon is running

[Service]
Type=oneshot
ExecStart=/home/user/.local/bin/agy remote-control start
```

2. Create `~/.config/systemd/user/agy-remote-control.timer`:

```ini
[Unit]
Description=Run agy remote-control start every 20 minutes

[Timer]
OnCalendar=*:0/20
Persistent=true

[Install]
WantedBy=timers.target
```

> **Sleep/wake behavior:** `OnCalendar=*:0/20` with `Persistent=true` coalesces all missed runs during suspend/sleep into **1 single run** immediately on wake-up, then resumes every 20 minutes. If you do not want wake-up catch-up, omit `Persistent=true` or use `OnBootSec=1m` + `OnUnitActiveSec=20m`.

3. Reload and enable the timer:

```bash
systemctl --user daemon-reload
systemctl --user enable --now agy-remote-control.timer
```

4. *(Optional, headless servers)* Allow user timers to run without an active login session:

```bash
sudo loginctl enable-linger "$USER"
```

---

### Option B: `cron` (Standard Linux without systemd user timers)

If `crontab` is not installed on Debian/Ubuntu:

```bash
sudo apt-get update && sudo apt-get install -y cron && sudo service cron start
```

Add the entry idempotently (avoid duplicates):

```bash
CRON_LINE="*/20 * * * * ${AGY_BIN} remote-control start >> /tmp/agy-rc.log 2>&1"
(crontab -l 2>/dev/null | grep -Fv "remote-control start"; echo "$CRON_LINE") | crontab -
```

> **Sleep/wake behavior:** Standard `cron` (Vixie cron / cronie) does **not** burst missed runs after sleep. Because the hour field is `*`, it runs **0 times immediately** on wake-up and waits for the next `:00`, `:20`, or `:40` mark.

---

### Option C: Container / No `systemd` or `cron`

When running in a container (e.g., PID 1 is `kw-init` or similar) without `systemd` or `cron`:

- **Inside Antigravity:** Use `/schedule` to create a standing daemon cron job (`*/20 * * * *`) that runs `agy remote-control start`.
- **Standalone background loop:**

```bash
nohup bash -c 'while true; do /home/user/.local/bin/agy remote-control start; sleep 1200; done' >> /tmp/agy-rc.log 2>&1 &
```

To stop the background loop later:

```bash
pkill -f "agy remote-control start"
```

## 3. Verify

- **systemd:** `systemctl --user list-timers agy-remote-control.timer` and `journalctl --user -u agy-remote-control.service -n 20`
- **cron:** `crontab -l` and `tail -n 20 /tmp/agy-rc.log`
- **Daemon status:** `agy remote-control status`
