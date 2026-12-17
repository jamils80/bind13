#!/bin/bash
set -e

echo "=========================================="
echo "  Pengaturan User Aktif LKS (Mail & Samba)"
echo "=========================================="

# Wajib dijalankan sebagai root
if [ "$EUID" -ne 0 ]; then
  echo "[!] Jalankan skrip ini sebagai root atau dengan sudo:"
  echo "    sudo bash $0"
  exit 1
fi

# 1. Input manual nama user aktif
read -rp "Masukkan nama user aktif (contoh: user): " TARGET_USER
if [ -z "$TARGET_USER" ]; then
  echo "[!] Nama user tidak boleh kosong."
  exit 1
fi

# 2. Input manual nama user lama yang tertulis di dalam skrip .sh (default: user1)
read -rp "Nama user lama di skrip .sh yang akan diganti [default: user1]: " OLD_USER
OLD_USER=${OLD_USER:-user1}

# 3. Cek apakah user sudah ada di /etc/passwd (lokal)
echo ""
echo "[*] Mengecek keberadaan '$TARGET_USER' di /etc/passwd..."
if grep -q "^${TARGET_USER}:" /etc/passwd; then
  echo "[i] '$TARGET_USER' SUDAH ADA sebagai user lokal di /etc/passwd."
  echo "    Jangan buat duplikat 'uid=$TARGET_USER' di openldap.sh!"
  IS_LOCAL=true
else
  echo "[i] '$TARGET_USER' belum ada di /etc/passwd (aman dibuat di OpenLDAP)."
  IS_LOCAL=false
fi

# 4. Ganti nama user di dalam file openldap.sh, mail_server.sh, dan samba.sh jika ada
echo ""
echo "[*] Mengganti '$OLD_USER' -> '$TARGET_USER' pada skrip .sh..."
SCRIPTS=("openldap.sh" "mail_server.sh" "samba.sh")
for s in "${SCRIPTS[@]}"; do
  if [ -f "$s" ]; then
    sed -i "s/${OLD_USER}/${TARGET_USER}/g" "$s"
    echo "    [OK] $s diperbarui."
  else
    echo "    [SKIP] File $s tidak ditemukan di folder ini."
  fi
done

# 5. Opsional: jalankan ketiga skrip secara berurutan
echo ""
read -rp "Apakah ingin langsung menjalankan openldap.sh, mail_server.sh, dan samba.sh sekarang? (y/n): " RUN_NOW
if [[ "$RUN_NOW" =~ ^[Yy]$ ]]; then
  for s in "${SCRIPTS[@]}"; do
    if [ -f "$s" ]; then
      if [ "$s" = "openldap.sh" ] && [ "$IS_LOCAL" = true ]; then
        echo "[SKIP] Melewati openldap.sh karena '$TARGET_USER' sudah user lokal."
        continue
      fi
      echo "[*] Menjalankan $s..."
      bash "$s"
    fi
  done
fi

# 6. Opsional: pastikan folder Maildir & /srv/samba/private ada & berizin benar
echo ""
read -rp "Apakah ingin memastikan folder Maildir & /srv/samba/private milik '$TARGET_USER'? (y/n): " FIX_DIR
if [[ "$FIX_DIR" =~ ^[Yy]$ ]]; then
  TARGET_GROUP=$(id -gn "$TARGET_USER" 2>/dev/null || echo "users")
  mkdir -p "/home/${TARGET_USER}/Maildir"/{cur,new,tmp}
  chown -R "${TARGET_USER}:${TARGET_GROUP}" "/home/${TARGET_USER}/Maildir"
  chmod -R 700 "/home/${TARGET_USER}/Maildir"

  if [ -d "/srv/samba/private" ]; then
    chown -R "${TARGET_USER}:${TARGET_GROUP}" /srv/samba/private
    chmod 0770 /srv/samba/private
  fi
  echo "[OK] Izin folder untuk '$TARGET_USER:$TARGET_GROUP' selesai diatur."
fi

# 7. Verifikasi akhir (Maildir, Samba, dan autentikasi Dovecot)
echo ""
echo "[*] Verifikasi akhir untuk '$TARGET_USER':"
ls -ld "/home/${TARGET_USER}/Maildir" /srv/samba/private 2>/dev/null || true

echo ""
echo "[*] Daftar Samba user:"
pdbedit -L | grep "^${TARGET_USER}:" || echo "    [!] '$TARGET_USER' belum terdaftar di Samba."

echo ""
read -rsp "Masukkan password '$TARGET_USER' untuk tes doveadm (Enter untuk lewati): " TARGET_PASS
echo ""
if [ -n "$TARGET_PASS" ]; then
  doveadm auth test "$TARGET_USER" "$TARGET_PASS"
fi

echo ""
echo "[SELESAI]"
