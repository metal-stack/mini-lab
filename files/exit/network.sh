#!/bin/sh
set -o errexit -o xtrace

ip link add vrfInternet type vrf table 1000
ip link set dev vrfInternet up
ip link set dev mini_lab_ext master vrfInternet

ip link add name bridge type bridge stp_state 0
ip link set dev bridge type bridge vlan_filtering 1
ip link set dev bridge mtu 9000
ip link set dev bridge up

# Sacrificial VRF and VXLAN interface, like roles/frr-l3vni-sentinel on the leaves (FRRouting/frr#23878).
# When a vlan interface goes up or down before the bridge maps its vlan to a vni, zebra takes the vni of the
# operative VXLAN interface on the bridge with the lowest ifindex. Created before all other interfaces of the
# bridge, that is the sentinel, so vlanBoot does not take over the l3 vni of vrfInternet.
ip link add VrfSentinel type vrf table 4094
ip link set dev VrfSentinel up
ip link add vtep-sentinel type vxlan id 16777214 dstport 4789 nolearning
ip link set dev vtep-sentinel master bridge
bridge vlan add vid 4094 dev vtep-sentinel pvid untagged
bridge vlan del vid 1 dev vtep-sentinel
ip link set up dev vtep-sentinel

ip link add link bridge up name vlanInternet type vlan id 1000
ip link set dev vlanInternet mtu 9000
ip link set dev vlanInternet master vrfInternet
bridge vlan del vid 1 dev bridge self
bridge vlan add vid 1000 dev bridge self
ip link set dev vlanInternet up

ip link add vniInternet type vxlan id 104009 dstport 4789 local 10.0.0.21 nolearning
ip link set dev vniInternet mtu 9000
ip link set dev vniInternet master bridge
bridge vlan del vid 1 dev vniInternet
bridge vlan del vid 1 untagged pvid dev vniInternet
bridge vlan add vid 1000 dev vniInternet
bridge vlan add vid 1000 untagged pvid dev vniInternet
ip link set up dev vniInternet

# Terminate VrfBoot (L3VNI 104000) directly on exit so PXE machines egress straight
# through exit without hairpinning over bootstrap01/bootstrap02.
ip link add VrfBoot type vrf table 1001
ip link set dev VrfBoot up

ip link add link bridge up name vlanBoot type vlan id 4001
ip link set dev vlanBoot mtu 9000
ip link set dev vlanBoot master VrfBoot
bridge vlan add vid 4001 dev bridge self
ip link set dev vlanBoot up

ip link add vniBoot type vxlan id 104000 dstport 4789 local 10.0.0.21 nolearning
ip link set dev vniBoot mtu 9000
ip link set dev vniBoot master bridge
bridge vlan del vid 1 dev vniBoot
bridge vlan del vid 1 untagged pvid dev vniBoot
bridge vlan add vid 4001 dev vniBoot
bridge vlan add vid 4001 untagged pvid dev vniBoot
ip link set up dev vniBoot

eth0_gw=$(ip -4 route show default dev eth0 | awk '{print $3; exit}')
eth0_subnet=$(ip -4 route show proto kernel scope link dev eth0 | awk '{print $1; exit}')
ip route replace "$eth0_subnet" dev eth0 table 1001
ip route replace 172.42.0.42/32 dev eth0 table 1001
ip route replace default via "$eth0_gw" dev eth0 onlink table 1001
ip route replace 10.0.1.0/24 dev VrfBoot
ip route replace 10.0.2.0/24 dev VrfBoot

sysctl -w net.ipv6.conf.all.forwarding=1

# PXE egress return-path NAT and egress filtering. Traffic reaching us over the fabric keeps its
# original source -- machines are 10.0.1.0/24 and bootstrap servers are 10.0.2.0/24 arriving over
# VrfBoot (VNI 104000), while leaves' own traffic is sourced from 10.0.0.0/24 loopbacks.
# The mgmt docker bridge only NATs 172.42.0.0/16, so anything we forward out eth0 must be SNAT'd
# or the replies have no path back. Masquerade the whole interface rather than a single prefix, so
# all fabric egress ranges are covered.
# The frr image ships no iptables; bounded + non-fatal on purpose, since this script runs under
# `set -o errexit` and must never block exit bring-up if the package mirror is unreachable.
for _ in 1 2 3 4 5; do
	if apk add --no-cache iptables; then
		iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE

		iptables -N BOOTSTRAP_IN
		iptables -A BOOTSTRAP_IN -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
		iptables -A BOOTSTRAP_IN -p icmp -j ACCEPT
		iptables -A BOOTSTRAP_IN -j DROP
		iptables -I INPUT 1 -i VrfBoot -j BOOTSTRAP_IN
		iptables -I INPUT 1 -i vlanBoot -j BOOTSTRAP_IN

		iptables -N BOOTSTRAP_FWD
		iptables -A BOOTSTRAP_FWD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 172.42.0.42/32 -j ACCEPT
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 10.0.0.0/8 -j DROP
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 172.16.0.0/12 -j DROP
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 172.42.0.0/16 -j DROP
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 192.168.0.0/16 -j DROP
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -d 169.254.0.0/16 -j DROP
		iptables -A BOOTSTRAP_FWD -i VrfBoot -o eth0 -j ACCEPT
		iptables -A BOOTSTRAP_FWD -j DROP
		iptables -I FORWARD 1 -i VrfBoot -j BOOTSTRAP_FWD
		iptables -I FORWARD 1 -i vlanBoot -j BOOTSTRAP_FWD
		break
	fi
	echo "apk could not reach the mirror (iptables); retrying ..."
	sleep 2
done || true
