#!/usr/bin/env bash
# Health check of the whole homelab. Run on the server: sudo ./scripts/verify.sh
# Prints PASS/FAIL per check and exits non-zero if anything failed.
set -uo pipefail
FAIL=0
check() {  # check "description" command...
  local desc=$1; shift
  if "$@" >/dev/null 2>&1; then printf '  PASS  %s\n' "$desc"
  else printf '  FAIL  %s\n' "$desc"; FAIL=1; fi
}

echo "== System"
check "/srv mounted (LVM data-lv)"        mountpoint -q /srv
check "/var/lib/docker bind-mounted"      mountpoint -q /var/lib/docker
check "/mnt/backup mounted (USB HDD)"     mountpoint -q /mnt/backup
check "/mnt/media mounted (USB HDD)"      mountpoint -q /mnt/media
check "Root FS below 85%"                 bash -c '[ "$(df --output=pcent / | tail -1 | tr -dc 0-9)" -lt 85 ]'
check "No failed systemd units"           bash -c '[ -z "$(systemctl --failed --no-legend)" ]'

echo "== Network & security"
check "Wi-Fi signal better than -60 dBm"   bash -c 's=$(iw dev wlp2s0 link | awk "/signal/{print \$2}"); [ -n "$s" ] && [ "$s" -gt -60 ]'
check "sshd config valid"                 sshd -t
check "SSH password login disabled"       bash -c 'sshd -T | grep -qx "passwordauthentication no"'
check "ufw active"                        bash -c 'ufw status | grep -q "Status: active"'
check "Tailscale up"                      tailscale status
check "Pi-hole resolves DNS"              dig +short +time=2 @127.0.0.1 example.com

echo "== Services"
check "Docker running"                    systemctl is-active --quiet docker
check "PostgreSQL accepting connections"  pg_isready -q
check "PostgreSQL data on /srv"           bash -c 'runuser -u postgres -- psql -tAc "show data_directory" | grep -q ^/srv/'
for c in caddy homepage uptime-kuma pihole portainer dozzle beszel beszel-agent jellyfin; do
  check "container $c running"            bash -c "[ \"\$(docker inspect -f '{{.State.Running}}' $c)\" = true ]"
done
for site in home kuma pihole logs beszel portainer jellyfin; do
  check "Caddy HTTPS $site.home.arpa"     curl -fsSk -o /dev/null --resolve $site.home.arpa:443:127.0.0.1 https://$site.home.arpa
done
check "Jellyfin :8096 (TV apps)"          curl -fsS -o /dev/null http://localhost:8096/health
SERVER_IP=$(hostname -I | awk '{print $1}')
for port in 3001 3002 8080 8090 8888 9443; do
  check "port $port closed (only via Caddy)" bash -c "! curl -sk -m 3 -o /dev/null http://$SERVER_IP:$port"
done
check "all stacks on network proxy"       bash -c '[ "$(docker network inspect proxy -f "{{len .Containers}}")" -ge 8 ]'
check "Pi-hole resolves *.home.arpa"      bash -c '[ -n "$(dig +short @127.0.0.1 kuma.home.arpa)" ]'
check "Samba running"                     systemctl is-active --quiet smbd
check "Samba config valid"                testparm -s
check "VA-API device present"             test -e /dev/dri/renderD128

echo "== Backup"
check "Backup timer enabled"              systemctl is-enabled --quiet homelab-backup.timer
check "Last backup run succeeded"         bash -c '[ "$(systemctl show -p Result --value homelab-backup.service)" = success ]'
check "restic repo readable"              env HOME=/root RESTIC_REPOSITORY=/mnt/backup/restic-homelab \
                                            RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --latest 1

echo
[ "$FAIL" -eq 0 ] && echo "All checks passed." || echo "Some checks FAILED."
exit "$FAIL"
