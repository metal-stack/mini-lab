#!/usr/bin/python3
# Runs inside of the virtual machine before the network is configured.
#
# The kernel names the network cards eth0, eth1, ... in the order in which it detects them. This order can differ from
# the order of the QEMU arguments, because the virtio drivers are loaded in parallel. The lanemap.ini and the script
# mirror_tap_to_front_panel.sh rely on the names, so the network cards are named by their MAC address here.
import glob
import os
import subprocess
import sys
import time

# Contains a line "<mac> <name>" for every network card
INTERFACES = '/etc/mini-lab-interfaces'
TIMEOUT_SECONDS = 30


def main():
    with open(INTERFACES, 'r') as f:
        names = dict(line.split() for line in f)

    current = wait_for_network_cards(names)
    renames = {current[mac]: name for mac, name in names.items() if current[mac] != name}

    # Rename in two steps, because the new name might still be used by another network card.
    for old, new in renames.items():
        print(f'rename {old} to {new}')
        ip_link_set(old, 'down')
        ip_link_set(old, 'name', f'tmp{new}')
    for new in renames.values():
        ip_link_set(f'tmp{new}', 'name', new)


# Returns the current names of the network cards by their MAC address.
def wait_for_network_cards(names: dict[str, str]) -> dict[str, str]:
    deadline = time.monotonic() + TIMEOUT_SECONDS
    while True:
        current = get_network_cards()
        missing = names.keys() - current.keys()
        if not missing:
            return current
        if time.monotonic() > deadline:
            sys.exit(f'no network cards found with the MAC addresses {", ".join(sorted(missing))}')
        time.sleep(0.1)


def get_network_cards() -> dict[str, str]:
    cards = {}
    for path in glob.glob('/sys/class/net/eth*'):
        with open(f'{path}/address', 'r') as f:
            cards[f.read().strip()] = os.path.basename(path)
    return cards


def ip_link_set(iface: str, *args: str) -> None:
    subprocess.run(['ip', 'link', 'set', iface, *args], check=True)


if __name__ == '__main__':
    main()
