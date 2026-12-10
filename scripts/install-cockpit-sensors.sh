#!/usr/bin/env bash
# Cockpit sensors plugin. Optional.
set -euo pipefail
tmp="$(mktemp -d)"; cd "$tmp"
wget -q https://github.com/ocristopfer/cockpit-sensors/releases/latest/download/cockpit-sensors.tar.xz
tar -xf cockpit-sensors.tar.xz cockpit-sensors/dist
sudo rm -rf /usr/share/cockpit/sensors
sudo mv cockpit-sensors/dist /usr/share/cockpit/sensors
cd /; rm -rf "$tmp"
sudo systemctl restart cockpit
echo "Cockpit -> https://<server>:9090 -> Tools -> Sensors"
