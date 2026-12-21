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

echo ""
echo "========================================================="
echo "[OK] Konfigurasi IP Address, Hostname & Hosts selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  hostnamectl --static"
echo "  ip -br a"
echo "  ip route"
echo "  ping -c 3 8.8.8.8"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  cat /etc/network/interfaces"
echo "  grep -rn 'gateway' /etc/network/interfaces /etc/network/interfaces.d/"
echo "  systemctl status networking --no-pager"
echo "  cat /etc/hosts"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/sertifikat_ca.sh s.id/sertifikatca"
echo "  chmod +x /etc/sertifikat_ca.sh && /etc/sertifikat_ca.sh"
echo "========================================================="
