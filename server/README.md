# Pulse relay

Pairs two Pulse Remote apps so one can control the other's toys. It only
forwards messages between the two phones in a pairing and stores nothing.

- `GET /health` → `ok <rooms>`
- `GET /ws` → WebSocket (protocol in `lib/relay.dart`)

## Deploy on Proxmox

1. On the Proxmox host as root: `sh create-container.sh /root/.ssh/your_key.pub`
   (CT 800, Debian 13, 192.168.50.80, tagged `mcp-managed`).
2. From this folder on your PC: `deploy/install.sh root@192.168.50.80`
3. Make it reachable over HTTPS from the internet, e.g. with `deploy/Caddyfile.example`
   on your existing reverse proxy, `deploy/nginx-pulse-relay.conf` for nginx, or a Cloudflare Tunnel.
4. In both apps: Toys → Partner play → relay address `wss://relay.example.com/ws`.

Phones refuse plain `ws://` over the internet in practice (and it would expose
traffic), so use `wss://`. `ws://192.168.50.80:8080/ws` works for testing on your Wi-Fi.

## Develop

    dart test
    dart run bin/relay.dart   # PORT=8080 by default
