cat <<'EOF' > /root/openldap.sh
#!/bin/bash
set -e

DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
LDAP_ADMIN_PASS="admin"   # Ubah jika password admin LDAP Anda berbeda
USER_NAME="user"
USER_PASS="user"

echo "=== [4/8] Konfigurasi OpenLDAP & nslcd (NSS/PAM) ==="

# 1. Preseed agar tidak muncul dialog biru interaktif saat instalasi
echo "nslcd nslcd/ldap-uris string ldap://127.0.0.1/" | debconf-set-selections
echo "nslcd nslcd/ldap-base string ${BASE_DN}" | debconf-set-selections
echo "libnss-ldapd libnss-ldapd/nsswitch multiselect passwd, group, shadow" | debconf-set-selections

# 2. Instal paket secara eksplisit termasuk nslcd
DEBIAN_FRONTEND=noninteractive apt update
DEBIAN_FRONTEND=noninteractive apt install -y slapd ldap-utils nslcd libnss-ldapd libpam-ldapd

# 3. Pastikan konfigurasi /etc/nslcd.conf & izin file 640
cat <<NSLCD > /etc/nslcd.conf
uid nslcd
gid nslcd
uri ldap://127.0.0.1/
base ${BASE_DN}
ldap_version 3
NSLCD

chown root:nslcd /etc/nslcd.conf
chmod 640 /etc/nslcd.conf

# 4. Pastikan /etc/nsswitch.conf menggunakan ldap pada passwd, group, shadow
for db in passwd group shadow; do
  if grep -q "^${db}:" /etc/nsswitch.conf; then
    grep -q "^${db}:.*ldap" /etc/nsswitch.conf || sed -i "s/^${db}:.*/& ldap/" /etc/nsswitch.conf
  fi
done

# 5. Aktifkan mkhomedir & restart layanan
pam-auth-update --enable mkhomedir 2>/dev/null || true
systemctl enable --now slapd nslcd
systemctl restart slapd nslcd

echo ""
echo "========================================================="
echo "[OK] OpenLDAP & nslcd selesai dikonfigurasi."
echo "========================================================="
echo ""
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active slapd nslcd"
echo "  getent passwd ${USER_NAME}"
echo "  ldapsearch -x -b '${BASE_DN}' '(uid=${USER_NAME})'"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  journalctl -u slapd -u nslcd -n 25 --no-pager"
echo "  ls -l /etc/nslcd.conf          # harus -rw-r----- root nslcd"
echo "  grep -E '^(passwd|group|shadow):' /etc/nsswitch.conf"
echo "  nslcd -d                       # jalankan mode debug (Ctrl+C untuk keluar)"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  chmod +x /root/mail_server.sh && /root/mail_server.sh"
echo "========================================================="
EOF

chmod +x /root/openldap.sh
