#!/bin/sh
# Run from server/ on your PC: builds the relay and installs it on the
# server over SSH. Usage: deploy/install.sh root@RELAY_HOST
set -eu
HOST="${1:?usage: deploy/install.sh root@RELAY_HOST}"
cd "$(dirname "$0")/.."
mkdir -p build
dart compile exe bin/relay.dart -o build/pulse-relay
ssh "$HOST" 'mkdir -p /opt/pulse-relay'
scp build/pulse-relay "$HOST":/opt/pulse-relay/pulse-relay.new
scp deploy/pulse-relay.service "$HOST":/etc/systemd/system/pulse-relay.service
ssh "$HOST" 'chmod 755 /opt/pulse-relay/pulse-relay.new &&
  mv /opt/pulse-relay/pulse-relay.new /opt/pulse-relay/pulse-relay &&
  systemctl daemon-reload && systemctl enable --now pulse-relay && systemctl restart pulse-relay &&
  sleep 1 && wget -qO- http://127.0.0.1:8080/health && echo'
echo "Relay running on $HOST port 8080"
