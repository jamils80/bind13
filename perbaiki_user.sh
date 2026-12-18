#!/bin/bash
set -e

echo "========================================================"
echo "  Setup & Perbaikan User Aktif (LDAP, Mail & Samba)"
echo "========================================================"

# Wajib dijalankan sebagai root
if [ "$EUID" -ne 0 ]; then
  echo "[!] Jalankan skrip ini sebagai root atau dengan sudo:"
  echo "    sudo bash $0"
  exit 1
fi

# 1. Input manual nama user aktif, user lama, dan password
read -rp "Masukkan nama user aktif (default: user): " TARGET_USER
TARGET_USER=${TARGET_USER:-user}

read -rp "Nama user lama di skrip .sh yang akan diganti (default: user1): " OLD_USER
OLD_USER=${OLD_USER:-user1}

read -rsp "Masukkan password untuk '$TARGET_USER' (Enter jika ingin lewati tes & Samba): " TARGET_PASS
echo ""

# 2. Cek apakah user sudah ada di /etc/passwd (lokal)
echo ""
echo "[1/6] Mengecek keberadaan '$TARGET_USER' di /etc/passwd..."
if grep -q "^${TARGET_USER}:" /etc/passwd; then
  echo "    [i] '$TARGET_USER' SUDAH ADA sebagai user lokal di /etc/passwd."
  echo "        Skrip openldap.sh akan dilewati jika dijalankan agar tidak bentrok UID."
  IS_LOCAL=true
else
  echo "    [i] '$TARGET_USER' belum ada di /etc/passwd (aman dibuat di OpenLDAP)."
  IS_LOCAL=false
fi

# 3. Ganti nama user di dalam file openldap.sh, mail_server.sh, dan samba.sh jika ada
echo ""
echo "[2/6] Mengganti '$OLD_USER' -> '$TARGET_USER' pada skrip .sh..."
SCRIPTS=("openldap.sh" "mail_server.sh" "samba.sh")
for s in "${SCRIPTS[@]}"; do
  if [ -f "$s" ]; then
    sed -i "s/${OLD_USER}/${TARGET_USER}/g" "$s"
    echo "    [OK] $s diperbarui."
  else
    echo "    [SKIP] File $s tidak ditemukan di folder ini."
  fi
done

# 4. Opsional: jalankan ketiga skrip secara berurutan
echo ""
read -rp "Jalankan openldap.sh, mail_server.sh, dan samba.sh sekarang? (y/n): " RUN_NOW
if [[ "$RUN_NOW" =~ ^[Yy]$ ]]; then
  for s in "${SCRIPTS[@]}"; do
    if [ -f "$s" ]; then
      if [ "$s" = "openldap.sh" ] && [ "$IS_LOCAL" = true ]; then
        echo "    [SKIP] Melewati openldap.sh karena '$TARGET_USER' sudah user lokal."
        continue
      fi
      echo "    [*] Menjalankan $s..."
      bash "$s"
    fi
  done
fi

# 5. Perbaiki username_domain di Roundcube & reload PHP-FPM/Nginx
echo ""
echo "[3/6] Memperbaiki username_domain di Roundcube..."
if [ -f /etc/roundcube/config.inc.php ]; then
  sed -i "s|\$config\['username_domain'\].*|\$config['username_domain'] = '';|" /etc/roundcube/config.inc.php
  echo "    [OK] Baris username_domain saat ini:"
  grep -n "username_domain" /etc/roundcube/config.inc.php || true

  if systemctl list-unit-files | grep -q "php8.4-fpm.service"; then
    systemctl reload php8.4-fpm || true
  fi
  if systemctl is-active --quiet nginx; then
    systemctl reload nginx || true
  fi
  echo "    [OK] Layanan web dimuat ulang."
else
  echo "    [SKIP] File /etc/roundcube/config.inc.php tidak ditemukan."
fi

# 6. Pastikan folder Maildir & /srv/samba/private milik user aktif
echo ""
echo "[4/6] Mengatur kepemilikan folder Maildir & /srv/samba/private..."
TARGET_GROUP=$(id -gn "$TARGET_USER" 2>/dev/null || echo "users")
mkdir -p "/home/${TARGET_USER}/Maildir"/{cur,new,tmp}
chown -R "${TARGET_USER}:${TARGET_GROUP}" "/home/${TARGET_USER}/Maildir"
chmod -R 700 "/home/${TARGET_USER}/Maildir"
ls -ld "/home/${TARGET_USER}/Maildir"

if [ -d /srv/samba/private ]; then
  chown -R "${TARGET_USER}:${TARGET_GROUP}" /srv/samba/private
  chmod 0770 /srv/samba/private
  ls -ld /srv/samba/private
fi

# 7. Daftarkan & aktifkan user Samba (jika password diisi)
echo ""
echo "[5/6] Pendaftaran & verifikasi user Samba..."
if [ -n "$TARGET_PASS" ] && command -v smbpasswd >/dev/null 2>&1; then
  (echo "$TARGET_PASS"; echo "$TARGET_PASS") | smbpasswd -s -a "$TARGET_USER"
  smbpasswd -e "$TARGET_USER"
  echo "    [OK] Daftar Samba user:"
  pdbedit -L | grep "^${TARGET_USER}:" || true
else
  echo "    [SKIP] Password kosong atau Samba belum terinstal."
fi

# 8. Uji autentikasi Dovecot (jika password diisi)
echo ""
echo "[6/6] Uji autentikasi Dovecot..."
if [ -n "$TARGET_PASS" ] && command -v doveadm >/dev/null 2>&1; then
  doveadm auth test "$TARGET_USER" "$TARGET_PASS"
else
  echo "    [SKIP] Password kosong atau Dovecot belum terinstal."
fi

echo ""
echo "========================================================"
echo "  [SELESAI] Setup & perbaikan untuk '$TARGET_USER' beres."
echo "========================================================"
