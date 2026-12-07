# Homelab: self-hosted services on a repurposed laptop

A small, documented home server built from an old laptop (Intel Celeron, 4 GB RAM,
500 GB HDD) running **Ubuntu Server 26.04 LTS**. It provides network-wide DNS
filtering, monitoring, centralized container logs, a media server, a PostgreSQL
database and automated, tested backups, all reachable remotely through Tailscale.

The goal of this project is to practice real system administration: installation,
storage (LVM), networking on difficult hardware, hardening, containers,
monitoring, backup/restore and troubleshooting.

> All hostnames, IP addresses, users, UUIDs and passwords in this repository are
> **placeholders**. Real secrets live only on the server in files ignored by git.

## Architecture

```mermaid
flowchart LR
  subgraph LAN["Home LAN 192.168.10.0/24"]
    PC[Clients: PC, phones, TV]
    R[Router<br/>DHCP reservation]
  end
  TS((Tailscale<br/>tailnet)) -.remote access.-> SRV

  subgraph SRV["telemetry-srv - Ubuntu Server 26.04 (Wi-Fi, 192.168.10.50)"]
    direction TB
    subgraph HOST["Host"]
      SSH[OpenSSH<br/>key-only]
      UFW[ufw]
      PG[(PostgreSQL 18<br/>/srv/postgresql)]
      BK[restic backup<br/>systemd timer 03:15]
    end
    subgraph DOCKER["Docker (data on /srv/docker)"]
      CD[Caddy :80 :443<br/>*.home.arpa]
      subgraph NET["network: proxy (no published ports)"]
        HP[homepage:3000]
        UK[uptime-kuma:3001]
        PT[portainer:9443]
        DZ[dozzle:8080]
        BZ[beszel:8090]
        PHW[pihole:80 web UI]
      end
      PH[Pi-hole DNS :53]
      JF[Jellyfin :8096<br/>VA-API]
      BA[beszel-agent<br/>host network]
    end
    SMB[Samba share media]
  end

  subgraph USB["External USB HDD 1 TB"]
    B[(/mnt/backup<br/>restic repo)]
    M[(/mnt/media<br/>movies, series)]
  end

  PC -- DNS --> PH
  PC -- "HTTPS *.home.arpa" --> CD
  CD --> HP & UK & JF & PHW & PT & DZ & BZ
  PC -- "apps :8096" --> JF
  BA -. metrics .-> BZ
  PC -- SMB --> SMB
  SMB --> M
  R --- SRV
  BK --> B
  JF -. read-only .-> M
  UK -. checks by container name .-> PHW & PT & DZ & BZ & JF
```

| Layer | Choice | Why |
|---|---|---|
| OS | Ubuntu Server 26.04 LTS, headless | LTS support, low RAM footprint |
| Storage | LVM: root LV + 150 GB `data-lv` on `/srv` | Data separated from the OS, resizable |
| Network | Wi-Fi (RTL8723BE), DHCP reservation | Hardware has no usable Ethernet placement; fixed IP managed on the router |
| Reverse proxy | Caddy with its local CA, names under `home.arpa` | HTTPS and readable names instead of IP:port |
| File sharing | Samba (native) | Media share for Windows clients |
| Remote access | Tailscale | No ports opened on the router |
| Containers | Docker Engine + Compose, one folder per stack | Each service is isolated and reproducible |
| Database | PostgreSQL 18 on the host | Shared by future projects (telemetry pipeline) |
| Backup | restic to external HDD, nightly | Encrypted, deduplicated, restore tested |

More detail: [docs/architecture.md](docs/architecture.md).

## Repository layout

```
.
├── host/                 # Host configuration files (copy to the paths in their header)
│   ├── ssh/              # sshd hardening drop-in
│   ├── modprobe/         # optional RTL8723BE Wi-Fi driver fix
│   ├── netplan/          # Wi-Fi netplan example
│   ├── systemd/          # lid switch, resolved stub off for Pi-hole
│   ├── postgresql/       # data directory moved to /srv
│   ├── ufw/              # firewall rules script
│   └── fstab.example     # mounts by UUID, Docker bind mounts
│   ├── samba/            # media share
├── stacks/<service>/     # compose.yaml (+ .env.example) per service, Caddyfile
├── backup/               # restic script, systemd service + timer
├── scripts/verify.sh     # one-shot health check of the whole server
└── docs/                 # setup, backup/restore, troubleshooting
```

## Services

| Service | Port | Purpose |
|---|---|---|
| Pi-hole | 53 (+ web via Caddy) | DNS sinkhole for the LAN |
| Uptime Kuma | via Caddy | Availability monitoring of every service |
| Portainer CE | via Caddy | Docker web UI |
| Dozzle | via Caddy | Real-time container logs (login required) |
| Beszel | via Caddy | CPU/RAM/disk/container metrics and history |
| Jellyfin | 8096 (TV/mobile apps) + Caddy | Media server with Intel Quick Sync (VA-API) transcoding |
| Homepage | via Caddy | Start page (`home.home.arpa`): status dots, Jellyfin/Pi-hole/Portainer widgets, CPU/RAM/disk, weather |
| Caddy | 80, 443 | HTTPS reverse proxy: `telemetry`, `home`, `jellyfin`, `kuma`, `pihole`, `logs`, `beszel`, `portainer` `.home.arpa` |
| Samba | 445 | `\\telemetry-srv\media` share of the media disk |
| PostgreSQL 18 | 5432 (localhost) | Database for upcoming data projects |

Only Caddy (80/443), Pi-hole DNS (53) and Jellyfin (8096, for TV apps) publish ports; every other
UI lives on the internal Docker network `proxy` and is reachable only through Caddy.
The server is not exposed to the Internet (no port forwarding on the router; remote access only via Tailscale).
Note: ports published by Docker bypass ufw, so ufw protects only host services (SSH, Samba); see troubleshooting.

## Quick start

Full step-by-step guide: [docs/setup.md](docs/setup.md). In short:

```bash
# on the server, after Ubuntu Server install, SSH keys and LVM /srv
docker network create proxy                # shared network for all stacks
git clone https://github.com/Eduard-Gologan/homelab.git ~/homelab
sudo cp -r ~/homelab/stacks /srv/
cd /srv/stacks/pihole && cp .env.example .env && chmod 600 .env && nano .env
docker compose up -d
# repeat for each stack, then:
sudo ~/homelab/scripts/verify.sh
```

## Verification

`scripts/verify.sh` checks mounts, SSH hardening, firewall, Tailscale, DNS,
every container and HTTP endpoint, PostgreSQL and the last backup result:

```
== System
  PASS  /srv mounted (LVM data-lv)
  PASS  /var/lib/docker bind-mounted
...
== Backup
  PASS  Backup timer enabled
  PASS  Last backup run succeeded
All checks passed.
```

Useful manual checks:

```bash
lsblk -f && df -h /srv /mnt/backup        # storage
sudo sshd -T | grep -E 'passwordauth|permitroot'
sudo ufw status verbose
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
dig @127.0.0.1 example.com +short          # Pi-hole answers
systemctl list-timers homelab-backup.timer
journalctl -u homelab-backup.service -n 30
```

## Backup and restore

Nightly restic backup of `/etc`, `/srv/stacks` and PostgreSQL dumps (globals + `pg_dump -Fc` per database) to the USB HDD,
with 7 daily / 4 weekly / 6 monthly retention and a full `restic check` after every run.
SQLite-based apps are stopped during the snapshot for consistency; Pi-hole stays up because it is the LAN DNS.
A full restore was tested. Procedure: [docs/backup-restore.md](docs/backup-restore.md).

## Troubleshooting log

Real problems met while building this server, with diagnosis and fix:
[docs/troubleshooting.md](docs/troubleshooting.md). Highlights:

- USB HDD disconnecting with `error -110` behind an unpowered hub
- Duplicate bind-mount lines in `/etc/fstab`
- Disks swapping names (`sda`/`sdb`) between reboots, fixed by mounting via UUID
- `sudo -E` not supported by `sudo-rs` (Ubuntu 26.04 default)
- restic cache warnings under systemd because `HOME` is not set
- Wi-Fi on the RTL8723BE chipset: measure before applying driver fixes
- Invalid one-line Caddyfile blocks
- ~30 s without DNS on the LAN every time Pi-hole restarts
- `blkid -L` returning a device path instead of a UUID
- Docker-published ports bypassing ufw
- Uptime Kuma monitors failing after ports were unpublished (use container names)
- Stale `<stack>_default` network warnings after moving stacks to `proxy`
- Uptime Kuma DNS monitor timing out: ufw blocks containers reaching the host on :53
- Homepage widgets: Jellyfin 404 on `/emby`, Pi-hole v6 401, `.env` changes ignored by `restart`

## Roadmap

- [x] Server Telemetry & Log Analytics (Django/DRF behind Caddy via gunicorn unix socket, `telemetry.home.arpa`): separate repository `server-telemetry-analytics`
- [ ] Off-site copy of the restic repository
- [ ] Pi-hole as DNS for the whole LAN via router DHCP
- [ ] Alerts from Uptime Kuma (Telegram / e-mail)
