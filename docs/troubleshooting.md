# Troubleshooting log

Real issues met while building this server. Format: symptom, diagnosis, fix.

## USB HDD disconnects: `error -110`
**Symptom**: the external disk appeared and disappeared, mounts failed.
**Diagnosis**: `sudo dmesg -w` showed `device descriptor read/64, error -110`
(timeout). The disk was connected through an unpowered USB hub, and a laptop
USB port cannot supply enough current to a 2.5"/3.5" HDD through it.
**Fix**: connect the disk directly to the laptop (or use a powered hub).
Verified with `lsblk` and a clean `dmesg`.

## Disks swap names between reboots
**Symptom**: after a reboot the external HDD was `sda` and the internal disk `sdb`.
**Diagnosis**: device names depend on detection order, not on the disk.
**Fix**: always mount by `UUID=` (from `sudo blkid` / `lsblk -f`) and add `nofail`
so the server boots without the USB disk.

## Duplicate lines in /etc/fstab
**Symptom**: `findmnt /var/lib/docker` showed the bind mount twice;
`systemctl daemon-reload` warnings.
**Diagnosis**: the bind-mount lines had been appended twice with `tee -a`.
**Fix**: remove duplicates, then `sudo findmnt --verify`, `sudo systemctl daemon-reload`,
`sudo mount -a`, reboot test. Lesson: check with `grep` before appending to fstab.

## `sudo -E` fails on Ubuntu 26.04
**Symptom**: `sudo -E restic ...` returned an error.
**Diagnosis**: Ubuntu 26.04 ships `sudo-rs` as `sudo`, which does not support `-E`.
**Fix**: use `sudo env VAR=value command` or open a root shell with `sudo -i`.

## restic cache warning under systemd
**Symptom**: the backup ran but logged that the cache directory could not be used.
**Diagnosis**: systemd services do not set `HOME`, so restic cannot locate
`~/.cache/restic`.
**Fix**: `Environment=HOME=/root` in the service and `RESTIC_CACHE_DIR` in the script.

## Pi-hole cannot bind port 53
**Symptom**: `docker compose up` failed with `address already in use` on :53.
**Diagnosis**: `sudo ss -lntup 'sport = :53'` showed `systemd-resolved` stub listener.
**Fix**: `DNSStubListener=no` (host/systemd/resolved-pihole.conf) and point
`/etc/resolv.conf` to `/run/systemd/resolve/resolv.conf`.

## Weak and dropping Wi-Fi (RTL8723BE)
**Symptom**: low signal and SSH sessions freezing.
**Diagnosis**: `iw dev wlp2s0 link` showed a weak signal; known driver issue:
wrong antenna selection and aggressive power saving.
**Outcome**: after moving the laptop closer to the router the signal is about -36 dBm and
stable with the default driver settings, so the usual fix
(`options rtl8723be ant_sel=2 fwlps=0 ips=0`, power save off) is documented in
`host/modprobe/rtl8723be.conf` but not applied. Lesson: measure first (`iw dev wlp2s0 link`),
change driver options only if needed.
Signal went to about -36 dBm.

## Laptop suspends when the lid is closed
**Fix**: `HandleLidSwitch=ignore` and `HandleLidSwitchExternalPower=ignore` in `/etc/systemd/logind.conf`.

## Caddyfile one-liner rejected
**Symptom**: Caddy did not start / reload failed with a Caddyfile parse error.
**Diagnosis**: a site was written on one line, e.g.
`kuma.home.arpa { reverse_proxy host.docker.internal:3001 }`. In the Caddyfile
the opening `{` must end the line and every directive sits on its own line.
**Fix**: one directive per line, then
`docker compose exec caddy caddy validate --config /etc/caddy/Caddyfile` before every reload.

## ~30 seconds without DNS when Pi-hole restarts
**Symptom**: every `docker compose up -d` on the Pi-hole stack made all browsing
fail for about half a minute.
**Diagnosis**: Pi-hole is the only DNS server of the clients; while the container
is recreated nothing answers on port 53 (and `*.home.arpa` names disappear too).
**Fix / mitigation**: change Pi-hole at quiet times and check with
`dig @<server> example.com` right after; keep the router's DNS as a manual fallback
on the admin PC. Long-term: a second resolver for redundancy.

## `blkid -L` returns a device, not a UUID
**Symptom**: `sudo blkid -L backup` printed `/dev/sda1`, which is not what fstab needs.
**Diagnosis**: `-L` *looks up a device by label*; it does not print the UUID.
**Fix**: print the UUID of that device instead:
`sudo blkid -s UUID -o value /dev/disk/by-label/backup` or `lsblk -o NAME,LABEL,UUID`.

## Docker bypasses ufw
**Symptom**: a container port (e.g. 8096) was reachable from the LAN even though
`sudo ufw status` had no rule allowing it.
**Diagnosis**: for `ports:` in compose, Docker adds DNAT rules in the `nat` table and
accepts the traffic in its own `DOCKER`/`DOCKER-USER` chains of `FORWARD`. ufw only
manages the `INPUT` chain (and its own forward rules), so published ports never hit
the ufw rules. Check with `sudo iptables -L DOCKER -n` and
`sudo iptables -t nat -L DOCKER -n`.
**Fix / design decision**: ufw is used for host services (SSH, Samba). Containers publish
only what must be reachable (Caddy 80/443, DNS 53, Jellyfin 8096); all other UIs have no
published port and sit behind Caddy on the `proxy` network. No port forwarding on the router,
remote access via Tailscale.
To restrict a container to one interface, publish it on a specific address
(`"127.0.0.1:8080:80"`) or add rules in the `DOCKER-USER` chain.

## Homepage: Jellyfin widget 404 on `/emby/...`
**Symptom**: the Jellyfin card showed an API error; `docker logs homepage` had
`HTTP 404` for URLs starting with `/emby/`.
**Diagnosis**: the widget's default (v1) uses the legacy `/emby` routes, which recent
Jellyfin releases removed. Confirmed with `curl -I http://<server>:8096/emby/System/Info`.
**Fix**: `version: 2` in the widget block of `services.yaml`.

## Homepage: Pi-hole widget 401
**Symptom**: Pi-hole card failed with `401 Unauthorized`.
**Diagnosis**: Pi-hole v6 replaced the old API token with session auth. With an app
password the widget's login was rejected.
**Fix**: `version: 6` and `key` = the Pi-hole web UI password (kept in `.env`).

## `docker compose restart` ignores `.env` changes
**Symptom**: after putting the new API keys in `.env`, widgets still failed.
**Diagnosis**: `restart` restarts the existing container with the environment it was
created with; `.env` is read only when the container is (re)created.
Check with `docker exec homepage env | grep HOMEPAGE_VAR_ | cut -d= -f1`.
**Fix**: `docker compose up -d --force-recreate`.

## Keeping API keys out of shell history and screenshots
**Problem**: `echo "KEY=abc123" >> .env` stores the key in `~/.bash_history`, and
it shows up in terminal output shared for help.
**Fix**: `read -rs KEY` (silent input), write it into `.env`, then `unset KEY`;
`chmod 600 .env`. To check a key is set without printing it:
`grep -c '^HOMEPAGE_VAR_JELLYFIN_KEY=.\+' .env`.

## Uptime Kuma monitors down after unpublishing ports
**Symptom**: after removing `ports:` from the stacks, every Kuma monitor using
`http://<server-ip>:<port>` went red although the services were fine.
**Diagnosis**: those ports no longer exist on the host; the services are only on the
`proxy` network. Kuma is on the same network, so it must use Docker's internal DNS.
**Fix**: monitors by container name and **container** port, e.g. `http://dozzle:8080`
(not 8888), `http://pihole:80/admin/`, `https://portainer:9443` (ignore TLS errors).
Same rule for Homepage `siteMonitor`/widget URLs and the Caddyfile upstreams.

## Warning: network "<stack>_default" ... does not match the compose file
**Symptom**: after adding `networks: default: {name: proxy, external: true}`,
every `docker compose up -d` printed
`network "dozzle_default" carries the compose label "default" but does not match the compose file (using "proxy")`.
**Diagnosis**: harmless: the old per-stack networks created by Compose are no longer
used but compose does not delete them.
**Fix**: check they have no containers (`docker network ls`,
`docker network inspect dozzle_default -f '{{len .Containers}}'`), then
`docker network prune` (removes only unused networks; `proxy` is in use so it stays).

## Uptime Kuma DNS monitor times out
**Symptom**: a Kuma DNS monitor using the server IP as resolver timed out, while
`dig @<server-ip>` from the host and from the LAN worked.
**Diagnosis**: a container that contacts a port published on the *host's own IP* is served
by `docker-proxy` on the host, so the packet goes through the `INPUT` chain, where ufw
drops it (the bypass described above only applies to traffic coming from outside).
`sudo ufw status` had no rule for the Docker subnets; `journalctl -k | grep 'UFW BLOCK'`
showed `SRC=172.x.x.x DPT=53`.
**Fix**: `ufw allow from 172.16.0.0/12 to any port 53 proto udp`.
