#!/bin/bash
set -e

BIND_DIR="/etc/bind"
BACKUP_DIR="/root/bind-backup-$(date +%F_%H%M%S)"

echo "=== Konfigurasi DNS Server Bind9 - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

echo "Menginstal paket bind9, bind9utils, dan dnsutils..."
apt update
DEBIAN_FRONTEND=noninteractive apt install -y bind9 bind9utils dnsutils

IP_SRV="10.${X}.20.10"
SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"
REV_ZONE="${X}.10.in-addr.arpa"
REV_FILE="${BIND_DIR}/db.10.${X}.20"
FWD_FILE="${BIND_DIR}/db.daffamedia.internal"
EXT_FILE="${BIND_DIR}/db.daffamedia.external"

mkdir -p "${BACKUP_DIR}"
cp -a "${BIND_DIR}"/*.conf* "${BIND_DIR}"/db.* "${BACKUP_DIR}/" 2>/dev/null || true
echo "Backup konfigurasi lama disimpan di: ${BACKUP_DIR}"

# 1. /etc/bind/named.conf.options
cat <<EOF > "${BIND_DIR}/named.conf.options"
acl "internal-net" {
    127.0.0.1;
    ${SUBNET_LAN};
    ${SUBNET_CLIENT};
};

options {
    directory "/var/cache/bind";

    listen-on { any; };
    listen-on-v6 { none; };

    allow-query { any; };
    allow-recursion { internal-net; };

    forwarders {
        8.8.8.8;
        1.1.1.1;
    };

    dnssec-validation auto;
};
EOF

# 2. Zona forward internal: /etc/bind/db.daffamedia.internal
cat <<EOF > "${FWD_FILE}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              2         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
@       IN      A       ${IP_SRV}
@       IN      MX 10   mail.daffamedia.id.

srv     IN      A       ${IP_SRV}
ns1     IN      A       ${IP_SRV}
mail    IN      A       ${IP_SRV}
webmail IN      A       ${IP_SRV}
ldap    IN      A       ${IP_SRV}
EOF

# 3. Zona reverse: /etc/bind/db.10.X.20
cat <<EOF > "${REV_FILE}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              2         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
10      IN      PTR     srv.daffamedia.id.
EOF

# 4. Zona eksternal pendukung view "eksternal"
cat <<EOF > "${EXT_FILE}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              2         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
@       IN      A       ${IP_SRV}
srv     IN      A       ${IP_SRV}
EOF

# 5. /etc/bind/named.conf.local (view internal & eksternal)
cat <<EOF > "${BIND_DIR}/named.conf.local"
view "internal" {
    match-clients { internal-net; };
    recursion yes;

    zone "daffamedia.id" {
        type master;
        file "${FWD_FILE}";
    };

    zone "20.${REV_ZONE}" {
        type master;
        file "${REV_FILE}";
    };
};

view "eksternal" {
    match-clients { any; };
    recursion no;

    zone "daffamedia.id" {
        type master;
        file "${EXT_FILE}";
    };
};
EOF

echo "Memvalidasi konfigurasi dan file zona..."
named-checkconf
named-checkzone daffamedia.id "${FWD_FILE}"
named-checkzone "20.${REV_ZONE}" "${REV_FILE}"
named-checkzone daffamedia.id "${EXT_FILE}"

echo "Merestart layanan bind9..."
systemctl restart bind9
systemctl status bind9 --no-pager
