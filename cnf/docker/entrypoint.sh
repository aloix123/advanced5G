#!/bin/sh
# For the UPF: create the TUN device for the UE pool and NAT towards N6.
set -e
case "$1" in
  open5gs-upfd)
    ip tuntap add name ogstun mode tun 2>/dev/null || true
    ip addr add 10.45.0.1/16 dev ogstun 2>/dev/null || true
    ip link set ogstun up
    iptables -t nat -C POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE 2>/dev/null \
      || iptables -t nat -A POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE
    ;;
esac
exec "$@"
