#!/bin/bash
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

X=2
BIND_DIR="/etc/bind"
BACKUP_DIR="/root/bind-backup-$(date +%F_%H%M%S)"

IP_SRV="10.${X}.20.10"
IP_PUB="172.16.${X}.1"
SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"

REV_ZONE_INT="20.${X}.10.in-addr.arpa"
REV_ZONE_EXT="${X}.16.172.in-addr.arpa"

FWD_FILE_INT="${BIND_DIR}/db.daffamedia.internal"
FWD_FILE_EXT="${BIND_DIR}/db.daffamedia.external"
REV_FILE_INT="${BIND_DIR}/db.10.${X}.20"
REV_FILE_EXT="${BIND_DIR}/db.172.16.${X}"

echo "=== Konfigurasi DNS Server Bind9 (Absen = ${X}) ==="
apt update
DEBIAN_FRONTEND=noninteractive apt install -y bind9 bind9-utils dnsutils

mkdir -p "${BACKUP_DIR}"
cp -a "${BIND_DIR}"/*.conf* "${BIND_DIR}"/db.* "${BACKUP_DIR}/" 2>/dev/null || true

cat <<EOF > "${BIND_DIR}/named.conf"
include "/etc/bind/named.conf.options";
include "/etc/bind/named.conf.local";
EOF

# PERBAIKAN: Tambahkan SUBNET_CLIENT (172.16.2.0/24) ke internal-net
cat <<EOF > "${BIND_DIR}/named.conf.options"
acl "internal-net" {
    127.0.0.0/8;
    ${SUBNET_LAN};
    ${SUBNET_CLIENT};
};

options {
    directory "/var/cache/bind";
    listen-on { any; };
    listen-on-v6 { none; };
    allow-query { any; };
    forwarders {
        8.8.8.8;
        1.1.1.1;
    };
    dnssec-validation auto;
};
EOF

# Zona Forward Internal
cat <<EOF > "${FWD_FILE_INT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              3         ; Serial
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
www     IN      A       ${IP_SRV}

@       IN      TXT     "v=spf1 mx a ip4:${IP_SRV} ip4:${IP_PUB} -all"
_dmarc  IN      TXT     "v=DMARC1; p=none; rua=mailto:admin@daffamedia.id"
EOF

# Zona Forward Eksternal (diarahkan ke IP_SRV agar webmail tidak masuk MikroTik WebFig)
cat <<EOF > "${FWD_FILE_EXT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              3         ; Serial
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
www     IN      A       ${IP_SRV}

@       IN      TXT     "v=spf1 mx a ip4:${IP_SRV} ip4:${IP_PUB} -all"
_dmarc  IN      TXT     "v=DMARC1; p=none; rua=mailto:admin@daffamedia.id"
EOF

# Zona Reverse Internal
cat <<EOF > "${REV_FILE_INT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              3         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
10      IN      PTR     srv.daffamedia.id.
EOF

# Zona Reverse Eksternal
cat <<EOF > "${REV_FILE_EXT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              3         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
1       IN      PTR     srv.daffamedia.id.
EOF

cat <<EOF > "${BIND_DIR}/named.conf.local"
view "internal" {
    match-clients { internal-net; };
    recursion yes;
    allow-recursion { internal-net; };

    zone "daffamedia.id" {
        type master;
        file "${FWD_FILE_INT}";
    };

    zone "${REV_ZONE_INT}" {
        type master;
        file "${REV_FILE_INT}";
    };
};

view "eksternal" {
    match-clients { any; };
    recursion no;

    zone "daffamedia.id" {
        type master;
        file "${FWD_FILE_EXT}";
    };

    zone "${REV_ZONE_EXT}" {
        type master;
        file "${REV_FILE_EXT}";
    };
};
EOF

chown -R root:bind "${BIND_DIR}"
chmod -R 644 "${BIND_DIR}"/db.* "${BIND_DIR}"/named.conf*

if [ -f /etc/default/named ]; then
    sed -i 's/OPTIONS="-u bind"/OPTIONS="-u bind -4"/' /etc/default/named
fi

named-checkconf -z
systemctl enable --now named
systemctl restart named

echo "=== Verifikasi DNS ==="
dig @"${IP_SRV}" webmail.daffamedia.id +short
dig @"${IP_SRV}" -x "${IP_SRV}" +short

echo ""
echo "========================================================="
echo "[OK] Konfigurasi DNS Server (BIND9 Split-Horizon) selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active named"
echo "  nslookup srv.daffamedia.id"
echo "  nslookup mail.daffamedia.id"
echo "  nslookup webmail.daffamedia.id"
echo "  nslookup ldap.daffamedia.id"
echo "  nslookup 10.2.20.10"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  named-checkconf"
echo "  named-checkzone daffamedia.id /etc/bind/db.daffamedia.internal"
echo "  journalctl -u named -n 25 --no-pager"
echo "  lsattr /etc/resolv.conf   # pastikan terkunci (i) jika tertimpa DHCP"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/openldap.sh s.id/openldap"
echo "  chmod +x /etc/openldap.sh && /etc/openldap.sh"
echo "========================================================="
