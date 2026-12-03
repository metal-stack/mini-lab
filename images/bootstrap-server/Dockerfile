FROM docker.io/library/debian:trixie

# systemd as pid 1, so the metal-roles (systemd-docker-service, systemd-networkd) work unmodified
ENV container=docker

RUN apt-get update && \
    apt-get --no-install-recommends install --yes \
        ca-certificates \
        curl \
        docker-cli \
        docker.io \
        gnupg \
        iproute2 \
        iptables \
        iputils-ping \
        openssh-server \
        python3 \
        python3-apt \
        python3-docker \
        systemd \
        systemd-sysv \
        tcpdump \
        udev && \
    rm -rf /var/lib/apt/lists/*

COPY sshd_config /etc/ssh/sshd_config.d/mini-lab.conf
COPY udev-reexec.service /etc/systemd/system/udev-reexec.service
# all services run with host networking; docker must not set the FORWARD policy to DROP,
# this host routes the machines' bootstrap traffic
COPY daemon.json /etc/docker/daemon.json

# the container has no consoles and gets its links from containerlab
RUN systemctl mask getty.target console-getty.service systemd-firstboot.service && \
    systemctl enable ssh.service docker.service udev-reexec.service

# docker-in-docker would otherwise run overlay on top of overlay
VOLUME /var/lib/docker

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
