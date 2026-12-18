#!/bin/bash

# Pastikan dijalankan sebagai root
if [ "$EUID" -ne 0 ]; then
  echo "Harap jalankan script ini sebagai root (sudo)."
  exit 1
fi

read -p "Masukkan nomor absen / peserta (X): " ABSEN
read -sp "Masukkan password database untuk user 'roundcube_user': " DB_PASS
echo ""

echo "=== 1. Memperbarui repositori & memasang Nginx, PHP-FPM, MariaDB ==="
apt update
apt install -y nginx mariadb-server mariadb-client php-fpm php-mysql php-mbstring php-xml php-intl php-zip php-gd php-curl debconf-utils

echo "=== 2. Memasang Roundcube & dbconfig-common ==="
# Pre-seed konfigurasi dbconfig agar tidak error saat paket belum ada
cat <<EOF | debconf-set-selections
roundcube-core roundcube/dbconfig-install boolean true
roundcube-core roundcube/database-type select mysql
roundcube-core roundcube/mysql/app-pass password $DB_PASS
roundcube-core roundcube/app-password-confirm password $DB_PASS
EOF

# Instalasi non-interaktif
DEBIAN_FRONTEND=noninteractive apt install -y roundcube roundcube-mysql

echo "=== 3. Membuat Database & User Manual (Jaga-jaga jika dbconfig terlewati) ==="
mysql -e "CREATE DATABASE IF NOT EXISTS roundcube;"
mysql -e "CREATE USER IF NOT EXISTS 'roundcube_user'@'localhost' IDENTIFIED BY '$DB_PASS';"
mysql -e "GRANT ALL PRIVILEGES ON roundcube.* TO 'roundcube_user'@'localhost';"
mysql -e "FLUSH PRIVILEGES;"

echo "=== 4. Mengaktifkan layanan ==="
systemctl enable --now nginx mariadb
systemctl restart nginx

echo "=== Selesai! ==="
echo "Cek status Nginx dengan: systemctl status nginx"
