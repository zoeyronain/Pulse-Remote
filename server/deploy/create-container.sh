#!/bin/sh
# Run on a Proxmox host as root to create an LXC container for the relay.
#   create-container.sh VMID IP/CIDR GATEWAY SSH_PUBLIC_KEY_FILE
# Optional environment: TEMPLATE, STORAGE (default local-lvm), BRIDGE
# (default vmbr0), TAGS.
set -eu
VMID="${1:?usage: create-container.sh VMID IP/CIDR GATEWAY KEY.pub}"
IP="${2:?missing IP/CIDR, e.g. 10.0.0.20/24}"
GW="${3:?missing gateway}"
KEY="${4:?missing SSH public key file}"
TEMPLATE="${TEMPLATE:-local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"

pct create "$VMID" "$TEMPLATE" \
  --hostname pulse-relay --cores 1 --memory 256 --swap 256 \
  --rootfs "$STORAGE:2" \
  --net0 "name=eth0,bridge=$BRIDGE,ip=$IP,gw=$GW,firewall=1" \
  --unprivileged 1 --onboot 1 --features nesting=1 ${TAGS:+--tags "$TAGS"} \
  --description 'Pulse Remote partner relay (WebSocket on :8080, /ws and /health).' \
  --ssh-public-keys "$KEY"
pct start "$VMID"
echo "Container $VMID started at ${IP%/*}"
