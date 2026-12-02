# Pulse relay

Pairs two Pulse Remote apps so one can control the other's toys. It only
forwards messages between the two phones in a pairing and stores nothing.

- `GET /health` → `ok <rooms>`
- `GET /ws` → WebSocket (protocol in `lib/relay.dart`)

## Deploy

1. Any small Linux machine works (glibc 2.18+). On Proxmox you can create an LXC container with
   `sh deploy/create-container.sh VMID IP/CIDR GATEWAY /root/.ssh/your_key.pub` on the host.
2. From this folder on your PC: `deploy/install.sh root@RELAY_HOST`
3. Make it reachable over HTTPS from the internet, e.g. with `deploy/Caddyfile.example`
   on your existing reverse proxy, `deploy/nginx-pulse-relay.conf` for nginx, or a Cloudflare Tunnel.
4. In both apps: Toys → Partner play → relay address `wss://relay.example.com/ws`.

Phones refuse plain `ws://` over the internet in practice (and it would expose
traffic), so use `wss://`. `ws://RELAY_HOST:8080/ws` works for testing on your own network.

## Develop

    dart test
    dart run bin/relay.dart   # PORT=8080 by default
