#!/bin/bash
set -e

# Sesuaikan nama interface aktif Anda (misalnya enp0s3, ens33, atau eth0)
IFACE="enp0s3"

echo "=== Konfigurasi IP Address Debian 13 (LKS) ==="
read -p "Masukkan nomor absen / peserta (X): " ABSEN

# Validasi agar input tidak kosong dan berupa angka
if ! [[ "$ABSEN" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

ADDRESS="10.${ABSEN}.20.10/24"
GATEWAY="10.${ABSEN}.20.1"

echo "Interface : ${IFACE}"
echo "IP Address: ${ADDRESS}"
echo "Gateway   : ${GATEWAY}"

# Backup konfigurasi sebelumnya
cp /etc/network/interfaces /etc/network/interfaces.bak.$(date +%F_%H%M%S)

# Tulis konfigurasi IP statis ke /etc/network/interfaces
cat <<EOF > /etc/network/interfaces
source /etc/network/interfaces.d/*

auto lo
iface lo inet loopback

auto ${IFACE}
iface ${IFACE} inet static
    address ${ADDRESS}
    gateway ${GATEWAY}
    dns-nameservers 8.8.8.8
EOF

echo "Menerapkan konfigurasi jaringan..."
systemctl restart networking

echo "Konfigurasi selesai. Status IP saat ini:"
ip -br a show dev "${IFACE}"
