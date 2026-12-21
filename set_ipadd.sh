#!/bin/bash
set -e

IFACE="enp1s0"
ABSEN=2

ADDRESS="10.${ABSEN}.20.10/24"
GATEWAY="10.${ABSEN}.20.1"

echo "=== Konfigurasi IP Address Debian 13 (Absen = ${ABSEN}) ==="
echo "Interface : ${IFACE}"
echo "IP Address: ${ADDRESS}"
echo "Gateway   : ${GATEWAY}"

cp /etc/network/interfaces /etc/network/interfaces.bak.$(date +%F_%H%M%S) 2>/dev/null || true

cat <<EOF > /etc/network/interfaces
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto ${IFACE}
iface ${IFACE} inet static
    address ${ADDRESS}
    gateway ${GATEWAY}
    dns-nameservers 127.0.0.1 8.8.8.8
EOF

# Pastikan /etc/hosts memuat FQDN server
grep -q "srv.daffamedia.id" /etc/hosts || echo "10.${ABSEN}.20.10 srv.daffamedia.id srv" >> /etc/hosts

systemctl restart networking
ip -br a show dev "${IFACE}"
