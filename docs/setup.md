# Setup guide

Placeholder values used below: host `telemetry-srv`, admin user `opsadmin`,
LAN `192.168.10.0/24`, server `192.168.10.50`, Wi-Fi interface `wlp2s0`.
Replace them with yours.

## 1. Install Ubuntu Server 26.04 LTS
- Guided install with LVM, OpenSSH server enabled, no extra snaps.
- After first boot: `sudo apt update && sudo apt full-upgrade -y`, set timezone
  `sudo timedatectl set-timezone Europe/Rome`.

## 2. Laptop as a server
```bash
# set the two lines of host/systemd/logind-lid.conf in /etc/systemd/logind.conf
sudo nano /etc/systemd/logind.conf
sudo systemctl restart systemd-logind
```

## 3. Wi-Fi and fixed IP
```bash
# the installer writes /etc/netplan/00-installer-config.yaml (see the .example)
sudo chmod 600 /etc/netplan/00-installer-config.yaml
sudo netplan try
```
On the router, create a DHCP reservation for the server MAC address, then reboot
and confirm the IP with `ip -4 addr show wlp2s0`. Check signal with
`iw dev wlp2s0 link` (aim for better than -60 dBm). If the link is weak or drops,
apply the optional driver fix in `host/modprobe/rtl8723be.conf`.

## 4. SSH hardening
From the client (Windows PowerShell): `ssh-keygen -t ed25519`, then copy
`id_ed25519.pub` into `~/.ssh/authorized_keys` on the server.
**Test key login in a second session before disabling passwords.**
```bash
sudo cp host/ssh/10-hardening.conf /etc/ssh/sshd_config.d/
sudo sshd -t && sudo systemctl reload ssh
```

## 5. Data volume and Docker
```bash
sudo lvcreate -L 150G -n data-lv ubuntu-vg
sudo mkfs.ext4 -L data /dev/ubuntu-vg/data-lv
sudo mkdir -p /srv && echo '/dev/mapper/ubuntu--vg-data--lv /srv ext4 defaults 0 2' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload && sudo mount -a
sudo mkdir -p /srv/{docker,containerd,stacks} /var/lib/{docker,containerd}
# add the two bind lines from host/fstab.example (once!), then:
sudo systemctl daemon-reload && sudo mount -a && findmnt /var/lib/docker
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker opsadmin   # log out and back in
docker run --rm hello-world
```

## 6. Firewall and Tailscale
```bash
sudo ./host/ufw/rules.sh
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

## 7. PostgreSQL 18 on /srv
```bash
sudo apt install -y postgresql
sudo systemctl stop postgresql
sudo rsync -a /var/lib/postgresql/18/main/ /srv/postgresql/18/main/
sudo chown -R postgres:postgres /srv/postgresql
sudo sed -i "s|^data_directory = .*|data_directory = '/srv/postgresql/18/main'|" /etc/postgresql/18/main/postgresql.conf
sudo systemctl start postgresql
sudo -u postgres psql -c 'show data_directory;'
```

## 8. Stacks
```bash
sudo cp host/systemd/resolved-pihole.conf /etc/systemd/resolved.conf.d/pihole.conf
sudo ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
sudo systemctl restart systemd-resolved

# one shared network for every stack (declared "external" in each compose.yaml)
docker network create proxy

# beszel-agent: create it from the hub ("Add system"), copy KEY and TOKEN into its .env
sudo cp -r stacks/* /srv/stacks/ && sudo chown -R opsadmin: /srv/stacks
for s in pihole uptime-kuma portainer dozzle beszel beszel-agent jellyfin caddy homepage; do
  (cd /srv/stacks/$s && [ -f .env.example ] && [ ! -f .env ] && cp .env.example .env && chmod 600 .env)
done
# edit every .env, create dozzle/data/users.yml (see users.yml.example), then:
for s in pihole uptime-kuma portainer dozzle beszel beszel-agent jellyfin homepage caddy; do
  docker compose -f /srv/stacks/$s/compose.yaml up -d
done
```
Jellyfin: `getent group render` gives the GID to put in `group_add`. In the
Jellyfin dashboard enable *Hardware acceleration: VA-API*, device `/dev/dri/renderD128`.

## 8b. Local names and HTTPS (Pi-hole + Caddy)
Set `SERVER_IP` in `pihole/.env` (target of every `*.home.arpa` name) and recreate Pi-hole.
Caddy and Homepage reach the other containers by name, so they need no IP.
In Uptime Kuma, create monitors with container names (`http://jellyfin:8096`, `http://pihole:80/admin/` ...).
```bash
# Homepage: fill the API keys in .env without leaving them in shell history
cd /srv/stacks/homepage
read -rs KEY && sed -i "s|^HOMEPAGE_VAR_JELLYFIN_KEY=.*|HOMEPAGE_VAR_JELLYFIN_KEY=$KEY|" .env && unset KEY
# same for HOMEPAGE_VAR_PIHOLE_KEY and HOMEPAGE_VAR_PORTAINER_KEY
docker compose up -d --force-recreate
cd /srv/stacks/caddy && docker compose up -d --force-recreate
docker compose exec caddy caddy validate --config /etc/caddy/Caddyfile
dig +short @127.0.0.1 kuma.home.arpa        # -> server IP
```

## 8c. Trust Caddy's root CA on Windows
```bash
# on the server
docker compose -f /srv/stacks/caddy/compose.yaml cp \
  caddy:/data/caddy/pki/authorities/local/root.crt ~/caddy-root.crt
```
```powershell
# on the Windows client, PowerShell as Administrator
scp opsadmin@192.168.10.50:caddy-root.crt .
certutil -addstore -f Root .\caddy-root.crt
```
Restart the browser and open `https://home.home.arpa`: no certificate warning.
The client must use Pi-hole as DNS.

## 8d. Samba share
```bash
sudo apt install -y samba
sudo sh -c 'cat host/samba/smb.conf.example >> /etc/samba/smb.conf'
sudo smbpasswd -a opsadmin
sudo testparm && sudo systemctl restart smbd
```
From Windows: `\\192.168.10.50\media`.

## 9. External HDD and backup
See [backup-restore.md](backup-restore.md).

## 10. Verify
```bash
sudo ./scripts/verify.sh
```
