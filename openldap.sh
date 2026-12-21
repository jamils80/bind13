#!/bin/bash
set -e

DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
LDAP_ADMIN_PASS="admin"   # Ubah jika password admin LDAP Anda berbeda

# Akun aktif utama & akun tujuan webmail
USER1_NAME="user"
USER1_PASS="user"

USER2_NAME="user1"
USER2_PASS="user1"        # Ubah sesuai password yang Anda inginkan untuk user1

echo "=== [4/8] Konfigurasi OpenLDAP & nslcd (NSS/PAM) ==="

# 1. Preseed agar tidak muncul dialog biru interaktif saat instalasi
echo "slapd slapd/internal/generated_adminpw password ${LDAP_ADMIN_PASS}" | debconf-set-selections
echo "slapd slapd/internal/adminpw password ${LDAP_ADMIN_PASS}" | debconf-set-selections
echo "slapd slapd/password1 password ${LDAP_ADMIN_PASS}" | debconf-set-selections
echo "slapd slapd/password2 password ${LDAP_ADMIN_PASS}" | debconf-set-selections
echo "slapd slapd/domain string ${DOMAIN}" | debconf-set-selections
echo "slapd shared/organization string ${DOMAIN}" | debconf-set-selections
echo "slapd slapd/backend string MDB" | debconf-set-selections
echo "slapd slapd/purge_database boolean true" | debconf-set-selections
echo "slapd slapd/move_old_database boolean true" | debconf-set-selections
echo "slapd slapd/no_configuration boolean false" | debconf-set-selections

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

# 6. Buat & impor struktur dasar OU dan grup (base.ldif)
cat <<EOF > /tmp/base.ldif
dn: ou=Users,${BASE_DN}
objectClass: organizationalUnit
ou: Users

dn: ou=Groups,${BASE_DN}
objectClass: organizationalUnit
ou: Groups

dn: cn=users,ou=Groups,${BASE_DN}
objectClass: posixGroup
cn: users
gidNumber: 10001
EOF

ldapadd -x -D "cn=admin,${BASE_DN}" -w "${LDAP_ADMIN_PASS}" -c -f /tmp/base.ldif || true

# 7. Buat & impor akun LDAP: 'user' dan 'user1' (tujuan webmail)
cat <<EOF > /tmp/users.ldif
dn: uid=${USER1_NAME},ou=Users,${BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
cn: ${USER1_NAME}
sn: ${USER1_NAME}
uid: ${USER1_NAME}
uidNumber: 10001
gidNumber: 10001
homeDirectory: /home/${USER1_NAME}
loginShell: /bin/bash
mail: ${USER1_NAME}@${DOMAIN}
userPassword: ${USER1_PASS}

dn: uid=${USER2_NAME},ou=Users,${BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
cn: User Webmail
sn: ${USER2_NAME}
uid: ${USER2_NAME}
uidNumber: 10002
gidNumber: 10001
homeDirectory: /home/${USER2_NAME}
loginShell: /bin/bash
mail: ${USER2_NAME}@${DOMAIN}
userPassword: ${USER2_PASS}
EOF

ldapadd -x -D "cn=admin,${BASE_DN}" -w "${LDAP_ADMIN_PASS}" -c -f /tmp/users.ldif || true
rm -f /tmp/base.ldif /tmp/users.ldif

# 8. Siapkan folder Maildir untuk 'user' dan 'user1' agar siap dipakai Roundcube
for u in "${USER1_NAME}" "${USER2_NAME}"; do
  mkdir -p "/home/${u}/Maildir/"{cur,new,tmp}
  chown -R "${u}:${u}" "/home/${u}/Maildir" 2>/dev/null || chown -R 10001:10001 "/home/${u}/Maildir"
  chmod -R 700 "/home/${u}/Maildir"
done

echo ""
echo "========================================================="
echo "[OK] OpenLDAP & nslcd selesai dikonfigurasi."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active slapd nslcd"
echo "  getent passwd ${USER1_NAME} ${USER2_NAME}"
echo "  ldapsearch -x -b '${BASE_DN}' '(uid=${USER1_NAME})'"
echo "  ldapsearch -x -b '${BASE_DN}' '(uid=${USER2_NAME})'"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  journalctl -u slapd -u nslcd -n 25 --no-pager"
echo "  ls -l /etc/nslcd.conf          # harus -rw-r----- root nslcd"
echo "  grep -E '^(passwd|group|shadow):' /etc/nsswitch.conf"
echo "  nslcd -d                       # mode debug (Ctrl+C untuk keluar)"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  wget -O /etc/mail_server.sh s.id/mail_server"
echo "  chmod +x /etc/mail_server.sh && /etc/mail_server.sh"
echo "========================================================="
