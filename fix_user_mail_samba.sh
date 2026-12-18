#!/bin/bash
set -e

echo "=================================================="
echo "  Perbaikan Login Webmail, Maildir & User Samba"
echo "=================================================="

# Wajib dijalankan sebagai root
if [ "$EUID" -ne 0 ]; then
  echo "[!] Jalankan skrip ini sebagai root atau dengan sudo:"
  echo "    sudo bash $0"
  exit 1
fi

# 1. Input manual nama user & password
read -rp "Masukkan nama user aktif (default: user): " TARGET_USER
TARGET_USER=${TARGET_USER:-user}

read -rsp "Masukkan password untuk '$TARGET_USER' (contoh: 123): " TARGET_PASS
echo ""
if [ -z "$TARGET_PASS" ]; then
  echo "[!] Password tidak boleh kosong."
  exit 1
fi

TARGET_GROUP=$(id -gn "$TARGET_USER" 2>/dev/null || echo "users")

# 2. Kosongkan username_domain di Roundcube agar tidak jadi user@daffamedia.id
echo ""
echo "[*] Memperbaiki username_domain di Roundcube..."
if [ -f /etc/roundcube/config.inc.php ]; then
  sed -i "s|\$config\['username_domain'\].*|\$config['username_domain'] = '';|" /etc/roundcube/config.inc.php
  echo "    [OK] Baris saat ini:"
  grep -n "username_domain" /etc/roundcube/config.inc.php || true
else
  echo "    [SKIP] File /etc/roundcube/config.inc.php tidak ditemukan."
fi

# 3. Reload PHP-FPM dan Nginx
echo ""
echo "[*] Memuat ulang PHP-FPM dan Nginx..."
if systemctl list-unit-files | grep -q "php8.4-fpm.service"; then
  systemctl reload php8.4-fpm
fi
systemctl reload nginx
echo "    [OK] Layanan web berhasil dimuat ulang."

# 4. Pastikan folder Maildir & hak aksesnya benar
echo ""
echo "[*] Memastikan folder Maildir untuk '$TARGET_USER:$TARGET_GROUP'..."
mkdir -p "/home/${TARGET_USER}/Maildir"/{cur,new,tmp}
chown -R "${TARGET_USER}:${TARGET_GROUP}" "/home/${TARGET_USER}/Maildir"
chmod -R 700 "/home/${TARGET_USER}/Maildir"
ls -ld "/home/${TARGET_USER}/Maildir"

# 5. Pastikan user & password Samba terdaftar dan aktif
echo ""
echo "[*] Mendaftarkan & mengaktifkan '$TARGET_USER' di Samba..."
if [ -d /srv/samba/private ]; then
  chown -R "${TARGET_USER}:${TARGET_GROUP}" /srv/samba/private
  chmod 0770 /srv/samba/private
fi
(echo "$TARGET_PASS"; echo "$TARGET_PASS") | smbpasswd -s -a "$TARGET_USER"
smbpasswd -e "$TARGET_USER"
echo "    [OK] Verifikasi daftar user Samba:"
pdbedit -L | grep "^${TARGET_USER}:"

# 6. Uji autentikasi Dovecot
echo ""
echo "[*] Menguji autentikasi Dovecot untuk '$TARGET_USER'..."
doveadm auth test "$TARGET_USER" "$TARGET_PASS"

echo ""
echo "[SELESAI] Semua perbaikan login Webmail, Maildir, dan Samba untuk '$TARGET_USER' sudah diterapkan."
