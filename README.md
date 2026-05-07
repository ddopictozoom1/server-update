# server-update

A single Bash script that keeps your **Ubuntu server** and **PHP / Laravel / Filament** web applications fully up-to-date, with structured logging and a post-update outdated-packages report for every project.

---

## Features

| Area | What the script does |
|---|---|
| **System (apt)** | `apt-get update` → `upgrade` → `dist-upgrade` → `autoremove` → `autoclean` |
| **PHP** | Detects and logs the active PHP version |
| **Composer binary** | Runs `composer self-update` so the tool itself stays current |
| **Laravel projects** | Auto-discovers every project under a configurable root path (looks for `artisan` + `composer.json`), then runs `composer update` followed by all relevant Artisan commands |
| **Filament** | Detects Filament and runs `filament:assets` + `filament:upgrade` |
| **Logging** | Timestamped log at `/var/log/server-update/update.log` |
| **Outdated report** | Per-project `composer outdated` snapshot saved to `/var/log/server-update/` |

---

## Requirements

- Ubuntu 20.04 LTS or later (any Debian-based distro works)
- Bash 4+
- `composer` on `$PATH` for the PHP/Laravel steps
- Run as **root** (or via `sudo`) for the system-update steps

---

## Quick start

```bash
# Clone / copy the script to your server
git clone https://github.com/ddopictozoom1/server-update.git
cd server-update

# Make it executable
chmod +x update.sh

# Run a full update (system + all Laravel projects under /var/www)
sudo ./update.sh

# System updates only (skip Composer/Laravel)
sudo ./update.sh --system-only

# Composer/Laravel updates only (skip apt)
sudo ./update.sh --composer-only

# Target a custom Laravel root directory
sudo ./update.sh --dir /home/deploy/apps

# Custom log file location
sudo ./update.sh --log /tmp/my-update.log
```

---

## Options

| Flag | Default | Description |
|---|---|---|
| `-d, --dir <path>` | `/var/www` | Root directory scanned for Laravel projects |
| `-l, --log <path>` | `/var/log/server-update/update.log` | Path for the log file |
| `-s, --system-only` | — | Run only `apt` updates; skip Composer/Laravel |
| `-c, --composer-only` | — | Run only Composer/Laravel updates; skip `apt` |
| `-h, --help` | — | Print usage information |

---

## Automated scheduling (cron)

Add an entry to `/etc/cron.d/server-update` to run the script automatically:

```cron
# Full server update every Sunday at 02:00
0 2 * * 0 root /path/to/server-update/update.sh >> /var/log/server-update/cron.log 2>&1
```

Or use a systemd timer — see the example in the [`systemd/`](systemd/) directory.

---

## Logs

All output is written to both **stdout** and the log file simultaneously (`tee`).

```
/var/log/server-update/
├── update.log                       # full run log
├── outdated-myapp-20260507.txt      # composer outdated report for "myapp"
└── outdated-admin-panel-20260507.txt
```

---

## Laravel / Filament steps (per project)

1. `composer update --prefer-dist --optimize-autoloader`
2. `php artisan down` (maintenance mode on)
3. `php artisan migrate --force`
4. `php artisan optimize:clear`
5. `php artisan config:cache`
6. `php artisan route:cache`
7. `php artisan view:cache`
8. `php artisan event:cache`
9. *(Filament only)* `php artisan filament:assets` + `php artisan filament:upgrade`
10. `php artisan up` (maintenance mode off)
11. `composer outdated` report saved to log directory

---

## Systemd timer (optional)

See [`systemd/`](systemd/) for a ready-made `server-update.service` +
`server-update.timer` pair you can drop into `/etc/systemd/system/`.

---

## License

MIT
