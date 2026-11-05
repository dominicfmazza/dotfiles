# An emulated remote dev host for the shpool tests: RHEL 9 with systemd as
# PID 1, sshd, and a user manager with linger, like the real host.
#
# Build and run through install/test/shpool/remote.sh.

ARG BASE=registry.access.redhat.com/ubi9/ubi-init:latest
FROM ${BASE}

# The README host requirements, plus sshd, python3 for the key probe, and
# procps for the checks. ubi-init masks logind, but linger needs it.
RUN set -eux; \
    dnf -q -y install ca-certificates clang git gzip tar unzip xz zsh \
    glibc-langpack-en shadow-utils findutils openssh-server python3 procps-ng; \
    dnf -q clean all; \
    systemctl unmask systemd-logind.service; \
    systemctl enable sshd.service

COPY install/test/ca/ /etc/pki/ca-trust/source/anchors/
RUN update-ca-trust

# bash is the login shell, as on the real host. The bootstrap adds a block
# to ~/.bash_profile that starts zsh. Linger keeps the user manager up
# with no login, so shpool.socket outlives each ssh session.
RUN useradd -m -s /bin/bash tester; \
    mkdir -p /var/lib/systemd/linger; touch /var/lib/systemd/linger/tester; \
    mkdir -p /home/tester/.ssh; chmod 700 /home/tester/.ssh; \
    chown -R tester:tester /home/tester/.ssh; \
    printf '%s\n' 'PasswordAuthentication no' 'PermitRootLogin no' \
      'AcceptEnv LANG LC_*' >/etc/ssh/sshd_config.d/50-test.conf

COPY install/test/shpool/kbd-probe /usr/local/bin/kbd-probe
RUN chmod 755 /usr/local/bin/kbd-probe

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
