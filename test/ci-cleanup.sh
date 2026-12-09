#!/usr/bin/env bash
set -e

echo "Cleanup artifacts of previous runs"

# containerlab will figure out previous run locations from the docker containers
running_containers=$(docker ps -aq)

if [ -n "$running_containers" ]; then
    previous_topos=$(docker ps -a --filter label=clab-topo-file --format '{{ .Label "clab-topo-file" }}' | sort -u)  
    for topo in $previous_topos; do  
        previous_lab_dir=$(dirname "$topo")  
        mkdir -p "${previous_lab_dir}/clab-mini-lab" || echo "failed to create ${previous_lab_dir}/clab-mini-lab, continuing"  
    done
fi

make cleanup || true

echo "Remove cloud-controller-manager-kind loadbalancer containers"
kindccm_containers=$(docker ps -aq --filter name=kindccm-)
if [ -n "$kindccm_containers" ]; then
    docker rm -f $kindccm_containers
fi

echo "Remove containers from previous runs"
previous_mini_lab_containers=$(docker container list --all --filter label=containerlab=mini-lab --quiet)
if [ -n "$previous_mini_lab_containers" ]; then
    docker container rm --force $previous_mini_lab_containers
fi

echo "Remove any remaining containers attached to mini-lab networks"
for net in mini_lab_ext mini_lab_internal; do
    attached_containers=$(docker ps -aq --filter "network=${net}")
    if [ -n "$attached_containers" ]; then
        docker rm -f $attached_containers
    fi
    docker network rm --force "$net"
done
