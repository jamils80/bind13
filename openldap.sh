#!/bin/bash
set -e

# 1. Pastikan PATH menyertakan sbin agar slappasswd, slapd, dan dpkg-reconfigure terbaca
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

LDIF_DIR="/root/ldif"
CA_DIR="/etc/ssl/daffamedia-ca"
DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
ORG_NAME="Daffamedia"

echo "=== Setup OpenLDAP Server & PAM/NSS - Daffamedia ==="
read -p "Masukkan password admin LDAP (cn=admin,${BASE_DN}): " ADMIN_PASS
read -p "Masukkan password awal untuk user LDAP (user1): " USER_PASS

if [[ -z "$ADMIN_PASS" || -z "$USER_PASS" ]]; then
    echo "Error: Password admin dan password user tidak boleh kosong."
    exit 1
fi

echo "[1/5] Menyiapkan konfigurasi awal slapd (non-interaktif)..."
apt update
cat <<EOF | debconf-set-selections
slapd slapd/internal/generated_adminpw password ${ADMIN_PASS}
slapd slapd/internal/adminpw password ${ADMIN_PASS}
slapd slapd/password1 password ${ADMIN_PASS}
slapd slapd/password2 password ${ADMIN_PASS}
slapd slapd/domain string ${DOMAIN}
slapd shared/organization string ${ORG_NAME}
slapd slapd/backend select MDB
slapd slapd/purge_database boolean true
slapd slapd/move_old_database boolean true
slapd slapd/allow_ldap_v2 boolean false
slapd slapd/no_configuration boolean false
EOF

DEBIAN_FRONTEND=noninteractive apt install -y slapd ldap-utils

# Jika slapd sudah terinstal sebelumnya, paksa baca ulang debconf agar domain & password admin sesuai
cat <<EOF | debconf-set-selections
slapd slapd/internal/generated_adminpw password ${ADMIN_PASS}
slapd slapd/internal/adminpw password ${ADMIN_PASS}
slapd slapd/password1 password ${ADMIN_PASS}
slapd slapd/password2 password ${ADMIN_PASS}
slapd slapd/domain string ${DOMAIN}
slapd shared/organization string ${ORG_NAME}
slapd slapd/backend select MDB
slapd slapd/purge_database boolean true
slapd slapd/move_old_database boolean true
slapd slapd/allow_ldap_v2 boolean false
slapd slapd/no_configuration boolean false
EOF
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive slapd

# Pastikan layanan slapd menyala sebelum modifikasi
systemctl enable --now slapd

# 2. Aktifkan TLS / LDAPS jika sertifikat CA dari sertifikat_ca.sh tersedia
if [ -f "${CA_DIR}/srv.crt" ] && [ -f "${CA_DIR}/srv.key" ] && [ -f "${CA_DIR}/ca.crt" ]; then
    echo "[2/5] Mengaktifkan TLS/LDAPS menggunakan sertifikat Daffamedia..."
    usermod -aG ssl-cert openldap
    chown -R root:ssl-cert "${CA_DIR}"
    chmod 750 "${CA_DIR}"
    chmod 640 "${CA_DIR}/srv.key"

    cat <<EOF > /tmp/tls.ldif
dn: cn=config
changetype: modify
replace: olcTLSCACertificateFile
olcTLSCACertificateFile: ${CA_DIR}/ca.crt

dn: cn=config
changetype: modify
replace: olcTLSCertificateFile
olcTLSCertificateFile: ${CA_DIR}/srv.crt

dn: cn=config
changetype: modify
replace: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: ${CA_DIR}/srv.key
EOF
    ldapmodify -Y EXTERNAL -H ldapi:/// -f /tmp/tls.ldif
    rm -f /tmp/tls.ldif

    sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldapi:/// ldaps:///"|' /etc/default/slapd
    systemctl restart slapd
else
    echo "[2/5] Sertifikat di ${CA_DIR} belum ditemukan, melewati konfigurasi LDAPS."
fi

# 3. Buat LDIF Struktur OU, Group, dan User (tanpa mengulang dn: dc=daffamedia,dc=id)
echo "[3/5] Membuat file LDIF untuk OU, Group, dan User (user1)..."
USER_HASH=$(slappasswd -s "${USER_PASS}")

mkdir -p "${LDIF_DIR}"
cat <<EOF > "${LDIF_DIR}/base.ldif"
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
memberUid: user1
EOF

cat <<EOF > "${LDIF_DIR}/users.ldif"
dn: uid=user1,ou=Users,${BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: user1
sn: User1
givenName: User
cn: User 1
displayName: User 1
uidNumber: 10001
gidNumber: 10001
userPassword: ${USER_HASH}
loginShell: /bin/bash
homeDirectory: /home/user1
mail: user1@${DOMAIN}
EOF

echo "[4/5] Memasukkan data base.ldif dan users.ldif ke OpenLDAP..."
ldapadd -c -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/base.ldif"
ldapadd -c -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/users.ldif"

# 4. Instal & Konfigurasi PAM/NSS agar getent passwd & login Linux berfungsi
echo "[5/5] Menginstal dan mengonfigurasi PAM & NSS (libnss-ldapd, libpam-ldapd)..."
cat <<EOF | debconf-set-selections
nslcd nslcd/ldap-uris string ldap://127.0.0.1/
nslcd nslcd/ldap-base string ${BASE_DN}
libnss-ldapd libnss-ldapd/nsswitch multiselect passwd, group, shadow
EOF
DEBIAN_FRONTEND=noninteractive apt install -y libnss-ldapd libpam-ldapd nscd

# Pastikan nslcd.conf selalu memakai URI dan Base DN yang benar meskipun paket sudah terinstal sebelumnya
sed -i "s|^uri .*|uri ldap://127.0.0.1/|" /etc/nslcd.conf
sed -i "s|^base .*|base ${BASE_DN}|" /etc/nslcd.conf

# Aktifkan pembuatan direktori /home/user1 otomatis saat pertama kali login
pam-auth-update --enable mkhomedir --force || true
if ! grep -q "pam_mkhomedir.so" /etc/pam.d/common-session; then
    echo "session required pam_mkhomedir.so skel=/etc/skel/ umask=0022" >> /etc/pam.d/common-session
fi

systemctl enable --now slapd nslcd
systemctl restart slapd nslcd nscd

echo ""
echo "=== Uji Coba LDAP & NSS ==="
ldapsearch -x -LLL -b "${BASE_DN}" "(uid=user1)" uid uidNumber homeDirectory loginShell mail
getent passwd user1
