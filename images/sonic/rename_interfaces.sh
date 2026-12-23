#!/usr/bin/env bash

# Runs inside of the virtual machine before the network is configured.
#
# The kernel names the network cards eth0, eth1, ... in the order in which it detects them. This order can differ from
# the order of the QEMU arguments, because the virtio drivers are loaded in parallel. The lanemap.ini and the script
# mirror_tap_to_front_panel.sh rely on the names, so the network cards are named by their MAC address here.

set -o errexit
set -o nounset
set -o pipefail

# Contains a line "<mac> <name>" for every network card
INTERFACES=/etc/mini-lab-interfaces

find_by_mac() {
    local dir
    for dir in /sys/class/net/eth* /sys/class/net/tmpeth*; do
        if [ -e "$dir/address" ] && [ "$(cat "$dir/address")" = "$1" ]; then
            basename "$dir"
            return
        fi
    done
}

while read -r mac name; do
    for _ in {1..300}; do
        [ -n "$(find_by_mac "$mac")" ] && continue 2
        sleep 0.1
    done
    echo "no network card with mac address $mac found for $name" >&2
    exit 1
done < "$INTERFACES"

# Rename in two steps, because the new name might still be used by another network card.
while read -r mac name; do
    current=$(find_by_mac "$mac")
    if [ "$current" != "$name" ]; then
        echo "rename $current ($mac) to $name"
        ip link set "$current" down
        ip link set "$current" name "tmp$name"
    fi
done < "$INTERFACES"

while read -r mac name; do
    current=$(find_by_mac "$mac")
    if [ "$current" != "$name" ]; then
        ip link set "$current" name "$name"
    fi
done < "$INTERFACES"
