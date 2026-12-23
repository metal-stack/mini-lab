#!/usr/bin/env bash
# Prints information that helps to find out why the integration test failed. A failing command must not hide the output
# of the following ones, so errors are ignored.

export KUBECONFIG=.kubeconfig

group() {
    echo "::group::$1"
    shift
    timeout 30 "$@" 2>&1 || true
    echo "::endgroup::"
}

not_ready_pods() {
    kubectl get pods -A --no-headers | awk '{ split($3, ready, "/"); if ($4 != "Completed" && ready[1] != ready[2]) print $1, $2 }'
}

# shellcheck disable=SC2329 # called by group
resources() {
    echo "$(nproc) cpus, kernel $(uname -r)"
    free -h
    df -h / /var/lib/docker
    sysctl fs.inotify fs.file-max kernel.keys.maxkeys kernel.pid_max
    # The limit of fs.inotify.max_user_instances applies to all containers together, because they run as root.
    if sudo -n true 2> /dev/null; then
        echo "used inotify instances of root: $(sudo -n find /proc/[0-9]*/fd -user root -lname 'anon_inode:inotify' 2> /dev/null | wc -l)"
    fi
}
export -f resources

group "Resources of the runner" bash -c resources
[ "$1" = "resources" ] && exit 0

group "Containers" docker ps -a
group "Requested resources of the node" bash -c "kubectl describe nodes | sed -n '/^Conditions:/,/^Addresses:/p; /^Allocatable:/,/^System Info:/p; /^Allocated resources:/,/^Events:/p'"
group "Warning events" bash -c "kubectl get events -A --field-selector type=Warning --sort-by=.lastTimestamp | tail -n 50"
group "Pods" kubectl get pods -A -o wide

not_ready_pods | head -n 15 | while read -r namespace pod; do
    group "Not ready: $namespace/$pod" bash -c "
        kubectl describe pod -n '$namespace' '$pod' | sed -n '/^Events:/,\$p'
        kubectl logs -n '$namespace' '$pod' --all-containers --prefix --tail=30
        kubectl logs -n '$namespace' '$pod' --all-containers --prefix --tail=30 --previous 2> /dev/null"
done

if [ "$MINI_LAB_FLAVOR" = "gardener" ]; then
    group "Garden" kubectl get garden -o "jsonpath={range .items[*].status.conditions[*]}{.type}={.status} {.reason}: {.message}{'\n'}{end}"
    group "Gardener extensions" kubectl get extensions.operator.gardener.cloud
    group "Managed resources" kubectl get managedresources -A
    group "Logs of the gardenlet" kubectl logs -n garden deployment/gardenlet --tail=100
fi

exit 0
