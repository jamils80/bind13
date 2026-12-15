#!/bin/bash
set -e

LDIF_DIR="/root/ldif"
DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
ORG_NAME="Daffamedia"

echo "=== Setup OpenLDAP Server - Daffamedia ==="
read -p "Masukkan password admin LDAP (cn=admin,${BASE_DN}): " ADMIN_PASS
read -p "Masukkan password awal untuk user LDAP (user1): " USER_PASS

if [[ -z "$ADMIN_PASS" || -z "$USER_PASS" ]]; then
    echo "Error: Password admin dan password user tidak boleh kosong."
    exit 1
fi

echo "Menyiapkan konfigurasi awal slapd (non-interaktif)..."
apt update
cat <<EOF | debconf-set-selections
slapd slapd/internal/generated_adminpw password ${ADMIN_PASS}
slapd slapd/internal/adminpw password ${ADMIN_PASS}
slapd slapd/password1 password ${ADMIN_PASS}
slapd slapd/password2 password ${ADMIN_PASS}
slapd slapd/domain string ${DOMAIN}
slapd shared/organization string ${ORG_NAME}
slapd slapd/backend select MDB
slapd slapd/purge_database boolean false
slapd slapd/move_old_database boolean true
slapd slapd/allow_ldap_v2 boolean false
EOF

DEBIAN_FRONTEND=noninteractive apt install -y slapd ldap-utils

# Jika database sudah ada sebelumnya, reconfigure agar domain & admin pw sesuai
DEBIAN_FRONTEND=noninteractive dpkg-reconfigure slapd || true

USER_HASH=$(slappasswd -s "${USER_PASS}")

mkdir -p "${LDIF_DIR}"
cat <<EOF > "${LDIF_DIR}/base.ldif"
dn: ${BASE_DN}
objectClass: top
objectClass: dcObject
objectClass: organization
o: ${ORG_NAME}
dc: daffamedia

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
EOF

echo "Memasukkan data base.ldif dan users.ldif ke OpenLDAP..."
ldapadd -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/base.ldif" || true
ldapadd -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/users.ldif" || true

echo "Verifikasi pencarian entry user1 di LDAP..."
ldapsearch -x -b "${BASE_DN}" "(uid=user1)" dn uid uidNumber homeDirectory

echo "=== Uji Coba LDAP ==="
ldapsearch -x -LLL -b "dc=daffamedia,dc=id" "(uid=user1)" uid homeDirectory loginShell
getent passwd user1
