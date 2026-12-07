# Architecture

## Hardware

| Component | Detail |
|---|---|
| Machine | Asus E402SA laptop (used with lid closed, on AC) |
| CPU | Intel Celeron N3050 class, 2 cores, Intel HD Graphics (Quick Sync) |
| RAM | 4 GB (≈3.2 GB usable, shared with the iGPU) |
| Internal disk | HDD 500 GB, single SATA port |
| Network | Realtek RTL8723BE Wi-Fi, 2.4 GHz only |
| External | USB HDD 1 TB: `backup` (ext4) + `media` (ext4) partitions |

## Storage layout

```
HDD 500 GB
└─ LVM VG ubuntu-vg
   ├─ ubuntu-lv  ~100 GB  /        OS, packages, logs
   ├─ data-lv     150 GB  /srv     everything that is "data"
   │    ├─ /srv/docker        -> bind mount on /var/lib/docker
   │    ├─ /srv/containerd    -> bind mount on /var/lib/containerd
   │    ├─ /srv/stacks/<svc>  compose files + app data
   │    └─ /srv/postgresql/18/main
   └─ free       ~250 GB  room to grow either LV (lvextend -r)

USB HDD 1 TB (mounted by UUID, nofail)
├─ backup  /mnt/backup   restic repository
└─ media   /mnt/media    Jellyfin library (mounted read-only in the container)
```

Design choices:

- **OS and data separated**: a reinstall of the OS does not touch `/srv`.
- **Bind mounts instead of `data-root`**: Docker and containerd keep default paths,
  so documentation and tools work unchanged, but bytes live on `data-lv`.
- **`nofail` on USB disks**: the server boots even if the external disk is missing;
  the backup script refuses to run if `/mnt/backup` is not a mountpoint.

## Resource budget (4 GB RAM)

Measured idle usage with all stacks running: about 1 GB RAM. Choices made to stay light:
SQLite-based apps, PostgreSQL with default settings (small databases),
no desktop environment, Jellyfin transcoding offloaded to the iGPU (VA-API).
Heavier services (Nextcloud) were evaluated and postponed.

## Network and access

- Fixed IP through a **DHCP reservation** on the router (no static config on the host).
- **Pi-hole** listens on port 53 after disabling the `systemd-resolved` stub listener.
- **ufw**: deny incoming by default; SSH allowed, Samba only from the LAN, DNS (53/udp) from Docker subnets.
  Docker-published ports are not filtered by ufw (Docker writes its own iptables rules):
  the protection for them is that the router forwards no ports from the Internet.
- **Homepage** (`home.home.arpa`) is the entry point: links grouped by Media, Monitoring,
  Network & management.
- **Single entry point**: every stack joins the external Docker network `proxy`
  (`networks: default: {name: proxy, external: true}`). Only Caddy (80/443),
  Pi-hole DNS (53) and Jellyfin (8096, needed by TV/mobile apps) publish ports.
  Web UIs (Homepage, Uptime Kuma, Dozzle, Beszel, Portainer, Pi-hole admin) have no
  published port: they are reachable only through Caddy, which resolves them by
  container name via Docker's embedded DNS. This shrinks the attack surface and
  makes up for Docker bypassing ufw. `beszel-agent` stays on the host network to read host metrics.

```mermaid
flowchart LR
  C[LAN client] -->|443| CD[Caddy]
  C -->|53| PH[Pi-hole DNS]
  C -->|8096 TV apps| JF[Jellyfin]
  subgraph proxy["Docker network: proxy"]
    CD --> HP[homepage:3000] & UK[uptime-kuma:3001] & DZ[dozzle:8080] & BZ[beszel:8090] & PT[portainer:9443] & PW[pihole:80] & JF
  end
  C -. "3001 3002 8080 8090 8888 9443: closed" .-x proxy
```

- **Telemetry app**: the Django/DRF app of `server-telemetry-analytics` runs with gunicorn on the
  host and listens on a unix socket in `/srv/telemetry/run`, mounted read-only in Caddy.
  Caddy serves it as `telemetry.home.arpa` and on an internal `:8081` HTTP entry (not
  published) that Homepage uses for its `customapi` widget.
- **Caddy** terminates HTTPS for every web UI. Pi-hole answers every `*.home.arpa`
  name (`address=/home.arpa/<server>` dnsmasq line) with the server IP; Caddy routes by
  hostname to `container:port` on the `proxy` network. `home.arpa` is the name reserved for home
  networks (RFC 8375), so it never collides with a real domain. Certificates are issued by
  Caddy's internal CA, whose root certificate is installed on the clients.
- **Samba** runs natively and shares `/mnt/media` on the LAN (port 445 allowed only from the LAN).
- **Tailscale** runs on the host (not in Docker) so SSH stays reachable even if Docker is down.
- **SSH**: public key only, no root login, `AllowUsers` restricted to the admin user.
