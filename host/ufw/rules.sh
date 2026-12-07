#!/usr/bin/env bash
# Firewall for services running on the HOST: deny incoming by default.
# WARNING: ports published by Docker (ports: in compose.yaml) are NOT filtered by
# these rules: Docker inserts its own iptables rules before ufw's chains.
# That is why web UIs publish no port at all and are reachable only through Caddy.
# See docs/troubleshooting.md "Docker bypasses ufw". LAN subnet is an example.
set -euo pipefail
LAN=192.168.10.0/24

ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow from "$LAN" to any app Samba        # 137-139, 445 (native smbd)
# Containers querying Pi-hole on the host IP (e.g. Uptime Kuma DNS monitor) go through
# docker-proxy on the host, so this traffic DOES hit ufw's INPUT chain.
ufw allow from 172.16.0.0/12 to any port 53 proto udp comment 'DNS from Docker containers'
ufw --force enable
ufw status verbose
