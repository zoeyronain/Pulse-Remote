#!/bin/sh
# Run on the Proxmox host (pve) as root. Creates CT 800 for the relay at
# 192.168.50.80, tagged mcp-managed. Pass your SSH public key file as $1.
set -eu
KEY="${1:?usage: create-container.sh /path/to/id_ed25519.pub}"
pct create 800 local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst \
  --hostname pulse-relay --cores 1 --memory 256 --swap 256 \
  --rootfs local-lvm:2 \
  --net0 name=eth0,bridge=vmbr0,ip=192.168.50.80/24,gw=192.168.50.1,firewall=1 \
  --unprivileged 1 --onboot 1 --tags 'mcp-managed;50.80' \
  --description 'Pulse Remote partner relay (WebSocket on :8080, /ws and /health).' \
  --ssh-public-keys "$KEY"
pct start 800
echo "Container 800 started at 192.168.50.80"
