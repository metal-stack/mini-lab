#!/usr/bin/env bash
# Migrates a running mini-lab from the isc-dhcp-server to kea and checks that the active leases are kept.
# Requires a mini-lab that was started with MINI_LAB_DHCP_SERVER=isc and at least one machine with a lease.
set -euo pipefail

cd "$(dirname "$0")/.."

on_leaf01() {
    ssh -q -F files/ssh/config leaf01 "$@"
}

fail() {
    echo "FAILED: $*" >&2
    exit 1
}

# prints "<ip> <mac>" of the active leases that have not expired yet
isc_leases() {
    on_leaf01 cat "$1" | awk -v now="$(date -u '+%Y/%m/%d %H:%M:%S')" '
        /^lease /              { ip = $2; mac = ""; state = ""; ends = "" }
        /^  ends/              { ends = $3 " " $4 }
        /^  binding state/     { state = $3 }
        /^  hardware ethernet/ { mac = $3 }
        /^}/ && ip             { leases[ip] = (state == "active;" && mac && ends > now) ? mac : ""; ip = "" }
        END                    { for (ip in leases) if (leases[ip]) { sub(";", "", leases[ip]); print ip, leases[ip] } }' | sort
}

kea_leases() {
    # the lease file cleanup of kea moves leases to files next to the lease file
    on_leaf01 'cd /var/lib/kea && cat $(ls kea-leases4.csv.2 kea-leases4.csv.1 kea-leases4.csv 2>/dev/null)' | awk -F, '
        $1 != "address" { leases[$1] = ($4 > 0 && $10 == 0) ? $2 : "" }
        END             { for (ip in leases) if (leases[ip]) print ip, leases[ip] }' | sort
}

on_leaf01 systemctl is-active --quiet isc-dhcp-server || fail "isc-dhcp-server is not running on leaf01"
[ -n "$(isc_leases /var/lib/dhcp/dhcpd.leases)" ] || fail "there are no active leases to migrate"

echo "Migrating to kea"
${MIGRATE_COMMAND:-make partition MINI_LAB_DHCP_SERVER=kea}

on_leaf01 systemctl is-active --quiet kea || fail "kea is not running"
! on_leaf01 systemctl is-active --quiet isc-dhcp-server || fail "isc-dhcp-server is still running"
on_leaf01 test ! -e /var/lib/dhcp/dhcpd.leases || fail "the old lease file still exists"

# the backup contains the leases at the time of the migration, leases that expired meanwhile are not checked
expected=$(isc_leases /var/lib/dhcp/dhcpd.leases.bak)
missing=$(comm -23 <(echo "$expected") <(kea_leases))
[ -z "$missing" ] || fail "leases are missing in kea: $missing"
echo "Leases known to kea:"
kea_leases

echo "Waiting for metal-bmc to read the leases of kea"
for _ in $(seq 1 24); do
    logs=$(on_leaf01 'docker logs --since 5m metal-bmc.service 2>&1' || true)
    if grep -q '"msg":"reading leases".*"format":"kea"' <<< "$logs"; then
        echo "Successfully migrated to kea"
        exit 0
    fi
    sleep 5
done
fail "metal-bmc did not read the leases of kea"
