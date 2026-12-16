#!/bin/bash
set -e

# Pastikan PATH menyertakan sbin agar named-checkconf dan named-checkzone selalu terbaca
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

BIND_DIR="/etc/bind"
BACKUP_DIR="/root/bind-backup-$(date +%F_%H%M%S)"

echo "=== Konfigurasi DNS Server Bind9 - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

echo "Menginstal paket bind9, bind9-utils, dan dnsutils..."
apt update
DEBIAN_FRONTEND=noninteractive apt install -y bind9 bind9-utils dnsutils

IP_SRV="10.${X}.20.10"
IP_PUB="172.16.${X}.1"
SUBNET_LAN="10.${X}.20.0/24"

REV_ZONE_INT="20.${X}.10.in-addr.arpa"
REV_ZONE_EXT="${X}.16.172.in-addr.arpa"

FWD_FILE_INT="${BIND_DIR}/db.daffamedia.internal"
FWD_FILE_EXT="${BIND_DIR}/db.daffamedia.external"
REV_FILE_INT="${BIND_DIR}/db.10.${X}.20"
REV_FILE_EXT="${BIND_DIR}/db.172.16.${X}"

mkdir -p "${BACKUP_DIR}"
cp -a "${BIND_DIR}"/*.conf* "${BIND_DIR}"/db.* "${BACKUP_DIR}/" 2>/dev/null || true
echo "Backup konfigurasi lama disimpan di: ${BACKUP_DIR}"

# 1. /etc/bind/named.conf (Hanya memuat options dan local agar tidak ada zona di luar view)
cat <<EOF > "${BIND_DIR}/named.conf"
include "/etc/bind/named.conf.options";
include "/etc/bind/named.conf.local";
EOF

# 2. /etc/bind/named.conf.options (Tanpa allow-recursion global agar tidak konflik dengan view)
cat <<EOF > "${BIND_DIR}/named.conf.options"
acl "internal-net" {
    127.0.0.1;
    ${SUBNET_LAN};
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

# 3. Zona Forward Internal: /etc/bind/db.daffamedia.internal (IP Lokal Server 10.X.20.10)
cat <<EOF > "${FWD_FILE_INT}"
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
www     IN      A       ${IP_SRV}

; Record TXT untuk Keamanan Email (SPF, DMARC, DKIM)
@       IN      TXT     "v=spf1 mx a ip4:${IP_SRV} ip4:${IP_PUB} -all"
_dmarc  IN      TXT     "v=DMARC1; p=none; rua=mailto:admin@daffamedia.id"
default._domainkey IN TXT "v=DKIM1; k=rsa; p=ISI_PUBLIC_KEY_OPENDKIM"
EOF

# 4. Zona Forward Eksternal: /etc/bind/db.daffamedia.external (IP Publik Mikrotik 172.16.X.1)
cat <<EOF > "${FWD_FILE_EXT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              2         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
@       IN      A       ${IP_PUB}
@       IN      MX 10   mail.daffamedia.id.

srv     IN      A       ${IP_PUB}
ns1     IN      A       ${IP_PUB}
mail    IN      A       ${IP_PUB}
webmail IN      A       ${IP_PUB}
www     IN      A       ${IP_PUB}

; Record TXT untuk Keamanan Email (SPF, DMARC, DKIM)
@       IN      TXT     "v=spf1 mx a ip4:${IP_SRV} ip4:${IP_PUB} -all"
_dmarc  IN      TXT     "v=DMARC1; p=none; rua=mailto:admin@daffamedia.id"
default._domainkey IN TXT "v=DKIM1; k=rsa; p=ISI_PUBLIC_KEY_OPENDKIM"
EOF

# 5. Zona Reverse Internal: /etc/bind/db.10.X.20
cat <<EOF > "${REV_FILE_INT}"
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
10      IN      PTR     mail.daffamedia.id.
10      IN      PTR     webmail.daffamedia.id.
10      IN      PTR     daffamedia.id.
EOF

# 6. Zona Reverse Eksternal: /etc/bind/db.172.16.X
cat <<EOF > "${REV_FILE_EXT}"
\$TTL    604800
@       IN      SOA     srv.daffamedia.id. admin.daffamedia.id. (
                              2         ; Serial
                         604800         ; Refresh
                          86400         ; Retry
                        2419200         ; Expire
                         604800 )       ; Negative Cache TTL
;
@       IN      NS      srv.daffamedia.id.
1       IN      PTR     srv.daffamedia.id.
1       IN      PTR     mail.daffamedia.id.
1       IN      PTR     webmail.daffamedia.id.
1       IN      PTR     daffamedia.id.
EOF

# 7. /etc/bind/named.conf.local (Split DNS View Internal & Eksternal)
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

# Pastikan kepemilikan folder /etc/bind sesuai untuk user bind
chown -R root:bind "${BIND_DIR}"
chmod -R 644 "${BIND_DIR}"/db.* "${BIND_DIR}"/named.conf*

# Paksa daemon BIND berjalan pada IPv4 saja agar log bersih dari error IPv6
if [ -f /etc/default/named ]; then
    sed -i 's/OPTIONS="-u bind"/OPTIONS="-u bind -4"/' /etc/default/named
fi

echo "Memvalidasi konfigurasi dan file zona..."
named-checkconf -z
named-checkzone daffamedia.id "${FWD_FILE_INT}"
named-checkzone daffamedia.id "${FWD_FILE_EXT}"
named-checkzone "${REV_ZONE_INT}" "${REV_FILE_INT}"
named-checkzone "${REV_ZONE_EXT}" "${REV_FILE_EXT}"

echo "Mengaktifkan dan merestart layanan named..."
systemctl enable named
systemctl restart named
systemctl status named --no-pager

echo ""
echo "=== Pengujian Cepat Internal (Split DNS & PTR) ==="
dig @"${IP_SRV}" daffamedia.id +short
dig @"${IP_SRV}" -x "${IP_SRV}" +short
