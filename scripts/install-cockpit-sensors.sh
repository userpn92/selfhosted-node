#!/usr/bin/env bash
# Cockpit sensors plugin. Optional. Installs a release only when you pin both its version and
# the sha256 of the archive, so a changed upstream file is never installed unseen:
#
#   COCKPIT_SENSORS_VERSION=<tag> COCKPIT_SENSORS_SHA256=<hash> ./scripts/install-cockpit-sensors.sh
#
# Get the hash by downloading the release once and reading it with `sha256sum`, after you have
# looked at what is in it. Without both variables this script does nothing.
set -euo pipefail
: "${COCKPIT_SENSORS_VERSION:?set COCKPIT_SENSORS_VERSION (a release tag) to install the sensors plugin}"
: "${COCKPIT_SENSORS_SHA256:?set COCKPIT_SENSORS_SHA256 (sha256 of cockpit-sensors.tar.xz)}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; cd "$tmp"
wget -q "https://github.com/ocristopfer/cockpit-sensors/releases/download/${COCKPIT_SENSORS_VERSION}/cockpit-sensors.tar.xz"
echo "${COCKPIT_SENSORS_SHA256}  cockpit-sensors.tar.xz" | sha256sum -c -
tar -xf cockpit-sensors.tar.xz cockpit-sensors/dist
sudo rm -rf /usr/share/cockpit/sensors
sudo mv cockpit-sensors/dist /usr/share/cockpit/sensors
sudo systemctl restart cockpit
echo "Cockpit -> https://<server>:9090 -> Tools -> Sensors"
