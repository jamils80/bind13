#!/bin/bash
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

LDIF_DIR="/root/ldif"
CA_DIR="/etc/ssl/daffamedia-ca"
DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
ORG_NAME="Daffamedia"

ADMIN_PASS="user"
TARGET_USER="user"
USER_PASS="user"

echo "=== Setup OpenLDAP & NSS/PAM (User=${TARGET_USER}, Pass=${USER_PASS}) ==="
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
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure -f noninteractive slapd
systemctl enable --now slapd

if [ -f "${CA_DIR}/srv.crt" ] && [ -f "${CA_DIR}/srv.key" ] && [ -f "${CA_DIR}/ca.crt" ]; then
    echo "[2/5] Mengaktifkan TLS/LDAPS..."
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
olcTLSCACertificateFile: ${CA_DIR}/srv.crt

dn: cn=config
changetype: modify
replace: olcTLSCertificateKeyFile
olcTLSCACertificateKeyFile: ${CA_DIR}/srv.key
EOF
    ldapmodify -Y EXTERNAL -H ldapi:/// -f /tmp/tls.ldif || true
    rm -f /tmp/tls.ldif
    sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldapi:/// ldaps:///"|' /etc/default/slapd
    systemctl restart slapd
fi

echo "[3/5] Membuat LDIF untuk OU, Group, dan ${TARGET_USER}..."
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
memberUid: ${TARGET_USER}
EOF

cat <<EOF > "${LDIF_DIR}/users.ldif"
dn: uid=${TARGET_USER},ou=Users,${BASE_DN}
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: ${TARGET_USER}
sn: User
givenName: User
cn: User
displayName: User
uidNumber: 10001
gidNumber: 10001
userPassword: ${USER_HASH}
loginShell: /bin/bash
homeDirectory: /home/${TARGET_USER}
mail: ${TARGET_USER}@${DOMAIN}
EOF

ldapadd -c -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/base.ldif" || true
ldapadd -c -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/users.ldif" || true

# Hapus user1 lama jika sempat ada di LDAP
ldapdelete -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" "uid=user1,ou=Users,${BASE_DN}" 2>/dev/null || true

# PERBAIKAN: Paket nslcd ditulis secara eksplisit!
echo "[4/5] Menginstal nslcd, libnss-ldapd, libpam-ldapd..."
cat <<EOF | debconf-set-selections
nslcd nslcd/ldap-uris string ldap://127.0.0.1
nslcd nslcd/ldap-base string ${BASE_DN}
libnss-ldapd libnss-ldapd/nsswitch multiselect passwd, group, shadow
EOF
DEBIAN_FRONTEND=noninteractive apt install -y nslcd libnss-ldapd libpam-ldapd nscd

echo "[5/5] Menulis /etc/nslcd.conf..."
cat <<EOF > /etc/nslcd.conf
uid nslcd
gid nslcd
uri ldap://127.0.0.1
base ${BASE_DN}
ssl off
tls_reqcert never
bind_timelimit 5
timelimit 10
EOF
chown root:nslcd /etc/nslcd.conf
chmod 640 /etc/nslcd.conf

pam-auth-update --enable mkhomedir --force || true
if ! grep -q "pam_mkhomedir.so" /etc/pam.d/common-session; then
    echo "session required pam_mkhomedir.so skel=/etc/skel/ umask=0022" >> /etc/pam.d/common-session
fi

systemctl enable --now slapd nslcd
systemctl restart slapd nslcd nscd

echo "=== Verifikasi LDAP & NSS ==="
ldapsearch -x -LLL -b "${BASE_DN}" "(uid=${TARGET_USER})" uid uidNumber homeDirectory mail
getent passwd "${TARGET_USER}"
