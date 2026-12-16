#!/bin/bash
set -E

export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

DOMAIN="daffamedia.id"
BASE_DN="dc=daffamedia,dc=id"
ORG_NAME="Daffamedia"
SRV_HOST="srv.${DOMAIN}"
MAIL_HOST="mail.${DOMAIN}"
WEBMAIL_HOST="webmail.${DOMAIN}"
LDAP_HOST="ldap.${DOMAIN}"
SSL_DIR="/etc/ssl/daffamedia-ca"
LDIF_DIR="/root/ldif"

CURRENT_STEP="Inisialisasi"
LAST_ERR_HANDLED=0

show_troubleshoot() {
    local exit_code=$?
    local cmd="${BASH_COMMAND}"
    local line_no="${BASH_LINENO[0]}"

    echo ""
    echo "=================================================================="
    echo "[ERROR] Bagian : ${CURRENT_STEP}"
    echo "        Baris  : ${line_no} | Exit Code: ${exit_code}"
    echo "        Perintah: ${cmd}"
    echo "=================================================================="

    case "${CURRENT_STEP}" in
        *"Bagian 2"*|*"CA"*|*"TLS"*)
            echo "Kemungkinan penyebab : OpenSSL gagal membuat CA/sertifikat atau direktori ${SSL_DIR} bermasalah."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Pastikan paket openssl terpasang: apt install -y openssl"
            echo "  2. Cek isi folder sertifikat: ls -la ${SSL_DIR}"
            echo "  3. Hapus file sertifikat yang setengah jadi lalu jalankan ulang Bagian 2."
            ;;
        *"Bagian 3"*|*"DNS"*|*"Bind9"*)
            echo "Kemungkinan penyebab : Bentrok 'recursion' / 'allow-recursion', zona di luar 'view', atau dpkg bind9 tertahan."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Cek detail error sintaks: named-checkconf -z"
            echo "  2. Hapus 'allow-recursion' di /etc/bind/named.conf.options jika memakai 'recursion no;' di view."
            echo "  3. Selesaikan paket tertahan: dpkg --configure -a && apt install -f -y"
            ;;
        *"Bagian 4"*|*"LDAP"*|*"NSS"*|*"PAM"*)
            echo "Kemungkinan penyebab : Service slapd/nslcd belum aktif, password admin salah, atau DN/LDIF sudah ada."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Cek status layanan: systemctl status slapd nslcd --no-pager"
            echo "  2. Cek log: journalctl -u slapd -u nslcd -n 30 --no-pager"
            echo "  3. Cek entry yang sudah ada: ldapsearch -x -b '${BASE_DN}' '(uid=user1)'"
            ;;
        *"Bagian 5"*|*"Mail"*)
            echo "Kemungkinan penyebab : Sertifikat TLS belum ada, konfigurasi Postfix/Dovecot error, atau izin /etc/opendkim salah."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Validasi konfigurasi: postfix check && doveconf -n >/dev/null"
            echo "  2. Perbaiki kepemilikan OpenDKIM: chown -R opendkim:opendkim /etc/opendkim"
            echo "  3. Cek log email: journalctl -u postfix -u dovecot -u opendkim -n 30 --no-pager"
            ;;
        *"Bagian 6"*|*"Roundcube"*|*"Nginx"*)
            echo "Kemungkinan penyebab : Sintaks Nginx salah, socket PHP-FPM belum aktif, atau kredensial database MariaDB salah."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Uji konfigurasi Nginx: nginx -t"
            echo "  2. Cek socket PHP-FPM: ls -la /run/php/"
            echo "  3. Cek log Nginx: tail -n 30 /var/log/nginx/roundcube_error.log /var/log/nginx/error.log"
            ;;
        *"Bagian 7"*|*"Samba"*)
            echo "Kemungkinan penyebab : Sintaks /etc/samba/smb.conf salah, user belum terdaftar di sistem/LDAP, atau smbpasswd gagal."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Validasi konfigurasi Samba: testparm -s"
            echo "  2. Cek user di sistem: id ${SMB_USER:-user1} || getent passwd ${SMB_USER:-user1}"
            echo "  3. Cek log Samba: tail -n 30 /var/log/samba/log.smbd"
            ;;
        *"Bagian 8"*|*"SSH"*|*"nftables"*)
            echo "Kemungkinan penyebab : Kesalahan sintaks pada sshd_config atau /etc/nftables.conf."
            echo "Solusi yang bisa dicoba:"
            echo "  1. Uji sintaks: sshd -t && nft -c -f /etc/nftables.conf"
            echo "  2. Cek ruleset aktif: nft list ruleset"
            echo "  3. Kembalikan backup jika perlu di /root/sec-backup-*/"
            ;;
        *)
            echo "Solusi umum yang bisa dicoba:"
            echo "  1. Perbarui daftar paket: apt update"
            echo "  2. Lihat log sistem: journalctl -xe -n 30 --no-pager"
            ;;
    esac
    echo "=================================================================="
}

trap 'show_troubleshoot' ERR

require_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        echo "Error: Jalankan skrip ini sebagai root (gunakan sudo atau login root)."
        exit 1
    fi
}

collect_inputs() {
    if [[ -z "${X:-}" ]]; then
        read -p "Masukkan nomor absen / peserta (X): " X
        if ! [[ "$X" =~ ^[0-9]+$ ]]; then
            echo "Error: Nomor absen harus berupa angka positif."
            exit 1
        fi
    fi

    IP_SRV="10.${X}.20.10"
    SUBNET_LAN="10.${X}.20.0/24"
    PREFIX_LAN="10.${X}.20."
    SUBNET_CLIENT="172.16.${X}.0/24"
    PREFIX_CLIENT="172.16.${X}."
    REV_ZONE="20.${X}.10.in-addr.arpa"
    REV_FILE="/etc/bind/db.10.${X}.20"
}

# =====================================================================
# BAGIAN 2: CA & Sertifikat TLS
# =====================================================================
part2_ca_tls() {
    CURRENT_STEP="Bagian 2: CA & Sertifikat TLS"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    apt update -qq
    DEBIAN_FRONTEND=noninteractive apt install -y -qq openssl ca-certificates

    mkdir -p "${SSL_DIR}"
    cd "${SSL_DIR}"

    if [[ ! -f "ca.key" || ! -f "ca.crt" ]]; then
        openssl genrsa -out ca.key 4096
        openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 \
            -subj "/C=ID/ST=Jawa Timur/L=Jombang/O=${ORG_NAME}/OU=IT/CN=Daffamedia Root CA" \
            -out ca.crt
    fi

    cat <<EOF > san.cnf
[req]
default_bits = 2048
prompt = no
default_md = sha256
req_extensions = req_ext
distinguished_name = dn

[dn]
C = ID
ST = Jawa Timur
L = Jombang
O = ${ORG_NAME}
OU = Server
CN = ${SRV_HOST}

[req_ext]
subjectAltName = @alt_names

[alt_names]
DNS.1 = ${SRV_HOST}
DNS.2 = ${MAIL_HOST}
DNS.3 = ${WEBMAIL_HOST}
DNS.4 = ${LDAP_HOST}
DNS.5 = ${DOMAIN}
IP.1 = ${IP_SRV}
IP.2 = 127.0.0.1
EOF

    openssl genrsa -out srv.key 2048
    openssl req -new -key srv.key -out srv.csr -config san.cnf
    openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
        -out srv.crt -days 1825 -sha256 -extensions req_ext -extfile san.cnf

    cp -f ca.crt /usr/local/share/ca-certificates/daffamedia-ca.crt
    update-ca-certificates >/dev/null

    echo "--- Uji Coba Bagian 2 ---"
    openssl verify -CAfile ca.crt srv.crt
    openssl x509 -in srv.crt -noout -subject -ext subjectAltName
}

# =====================================================================
# BAGIAN 3: DNS Server (Bind9 Split-Horizon)
# =====================================================================
part3_dns_bind9() {
    CURRENT_STEP="Bagian 3: DNS Server (Bind9)"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    apt update -qq
    DEBIAN_FRONTEND=noninteractive apt install -y -qq bind9 bind9-utils dnsutils

    cat <<EOF > /etc/bind/named.conf.options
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

    forwarders {
        8.8.8.8;
        1.1.1.1;
    };

    dnssec-validation auto;
};
EOF

    cat <<EOF > /etc/bind/db.daffamedia.internal
\$TTL 86400
@       IN      SOA     ${SRV_HOST}. admin.${DOMAIN}. (
                        2026121501 ; Serial
                        3600       ; Refresh
                        1800       ; Retry
                        604800     ; Expire
                        86400 )    ; Negative Cache TTL

@       IN      NS      ${SRV_HOST}.
@       IN      A       ${IP_SRV}
@       IN      MX 10   ${MAIL_HOST}.
srv     IN      A       ${IP_SRV}
mail    IN      A       ${IP_SRV}
webmail IN      A       ${IP_SRV}
ldap    IN      A       ${IP_SRV}
EOF

    cat <<EOF > /etc/bind/db.daffamedia.external
\$TTL 86400
@       IN      SOA     ${SRV_HOST}. admin.${DOMAIN}. (
                        2026121501 ; Serial
                        3600       ; Refresh
                        1800       ; Retry
                        604800     ; Expire
                        86400 )    ; Negative Cache TTL

@       IN      NS      ${SRV_HOST}.
@       IN      A       ${IP_SRV}
@       IN      MX 10   ${MAIL_HOST}.
srv     IN      A       ${IP_SRV}
mail    IN      A       ${IP_SRV}
webmail IN      A       ${IP_SRV}
EOF

    cat <<EOF > "${REV_FILE}"
\$TTL 86400
@       IN      SOA     ${SRV_HOST}. admin.${DOMAIN}. (
                        2026121501 ; Serial
                        3600       ; Refresh
                        1800       ; Retry
                        604800     ; Expire
                        86400 )    ; Negative Cache TTL

@       IN      NS      ${SRV_HOST}.
10      IN      PTR     ${SRV_HOST}.
EOF

    cat <<EOF > /etc/bind/named.conf.local
view "internal" {
    match-clients { internal-net; };
    recursion yes;
    allow-recursion { internal-net; };

    zone "${DOMAIN}" {
        type master;
        file "/etc/bind/db.daffamedia.internal";
    };

    zone "${REV_ZONE}" {
        type master;
        file "${REV_FILE}";
    };
};

view "eksternal" {
    match-clients { any; };
    recursion no;

    zone "${DOMAIN}" {
        type master;
        file "/etc/bind/db.daffamedia.external";
    };
};
EOF

    if [[ -f /etc/bind/named.conf ]]; then
        sed -i 's|^[[:space:]]*include "/etc/bind/named.conf.root-hints";|// include "/etc/bind/named.conf.root-hints";|' /etc/bind/named.conf
    fi

    dpkg --configure -a || true
    apt install -f -y -qq || true
    named-checkconf
    named-checkzone "${DOMAIN}" /etc/bind/db.daffamedia.internal
    named-checkzone "${DOMAIN}" /etc/bind/db.daffamedia.external
    named-checkzone "${REV_ZONE}" "${REV_FILE}"

    systemctl daemon-reload
    systemctl enable named
    systemctl restart named

    echo "--- Uji Coba Bagian 3 ---"
    systemctl is-active named
    dig @127.0.0.1 "${SRV_HOST}" +short
    dig @127.0.0.1 "ldap.${DOMAIN}" +short
    dig @127.0.0.1 -x "${IP_SRV}" +short
}

# =====================================================================
# BAGIAN 4: OpenLDAP & Integrasi Login Linux NSS/PAM
# =====================================================================
part4_openldap_nss_pam() {
    CURRENT_STEP="Bagian 4: OpenLDAP & NSS/PAM"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    if [[ -z "${ADMIN_PASS:-}" ]]; then
        read -p "Masukkan password admin LDAP (cn=admin,${BASE_DN}): " ADMIN_PASS
    fi
    if [[ -z "${USER_PASS:-}" ]]; then
        read -p "Masukkan password awal untuk user LDAP (user1): " USER_PASS
    fi

    apt update -qq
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
nslcd nslcd/ldap-uris string ldap://127.0.0.1
nslcd nslcd/ldap-base string ${BASE_DN}
libnss-ldapd libnss-ldapd/nsswitch multiselect passwd, group, shadow
EOF

    DEBIAN_FRONTEND=noninteractive apt install -y -qq slapd ldap-utils libnss-ldapd libpam-ldapd nslcd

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

    ldapadd -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/base.ldif" || true
    ldapadd -x -D "cn=admin,${BASE_DN}" -w "${ADMIN_PASS}" -f "${LDIF_DIR}/users.ldif" || true

    cat <<EOF > /etc/nslcd.conf
uid nslcd
gid nslcd

uri ldap://127.0.0.1
base ${BASE_DN}

ssl off
tls_reqcert never
EOF
    chmod 600 /etc/nslcd.conf

    for db in passwd group shadow; do
        if grep -q "^${db}:" /etc/nsswitch.conf && ! grep -q "^${db}:.*ldap" /etc/nsswitch.conf; then
            sed -i "s/^${db}:.*/& ldap/" /etc/nsswitch.conf
        fi
    done

    if command -v pam-auth-update >/dev/null 2>&1; then
        pam-auth-update --enable mkhomedir --force || true
    fi

    systemctl enable slapd nslcd
    systemctl restart slapd nslcd

    echo "--- Uji Coba Bagian 4 ---"
    systemctl is-active slapd nslcd
    ldapsearch -x -LLL -b "${BASE_DN}" "(uid=user1)" dn uid uidNumber homeDirectory
    getent passwd user1
}

# =====================================================================
# BAGIAN 5: Mail Server (Postfix + Dovecot 2.4 + OpenDKIM)
# =====================================================================
part5_mail_server() {
    CURRENT_STEP="Bagian 5: Mail Server"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    DKIM_DIR="/etc/opendkim/keys/${DOMAIN}"
    SELECTOR="default"

    apt update -qq
    cat <<EOF | debconf-set-selections
postfix postfix/mailname string ${DOMAIN}
postfix postfix/main_mailer_type string 'Internet Site'
dovecot-core dovecot-core/create-ssl-cert boolean false
dovecot-imapd dovecot-imapd/create-ssl-cert boolean false
dovecot-pop3d dovecot-pop3d/create-ssl-cert boolean false
EOF

    DEBIAN_FRONTEND=noninteractive apt install -y -qq postfix dovecot-core dovecot-imapd dovecot-pop3d opendkim opendkim-tools

    CRT_FILE="${SSL_DIR}/srv.crt"
    KEY_FILE="${SSL_DIR}/srv.key"
    CA_FILE="${SSL_DIR}/ca.crt"

    postconf -e "myhostname = ${MAIL_HOST}"
    postconf -e "mydomain = ${DOMAIN}"
    postconf -e "myorigin = \$mydomain"
    postconf -e "mydestination = \$myhostname, ${SRV_HOST}, ${DOMAIN}, localhost.\$mydomain, localhost"
    postconf -e "inet_interfaces = all"
    postconf -e "inet_protocols = ipv4"
    postconf -e "mynetworks = 127.0.0.0/8, ${SUBNET_LAN}, ${SUBNET_CLIENT}"
    postconf -e "home_mailbox = Maildir/"
    postconf -e "mailbox_command ="
    postconf -e "smtpd_banner = \$myhostname ESMTP \$mail_name (Debian/GNU)"

    if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
        postconf -e "smtpd_use_tls = yes"
        postconf -e "smtpd_tls_cert_file = ${CRT_FILE}"
        postconf -e "smtpd_tls_key_file = ${KEY_FILE}"
        postconf -e "smtpd_tls_security_level = may"
        postconf -e "smtp_tls_cert_file = ${CRT_FILE}"
        postconf -e "smtp_tls_key_file = ${KEY_FILE}"
        postconf -e "smtp_tls_security_level = may"
        [[ -f "${CA_FILE}" ]] && postconf -e "smtpd_tls_CAfile = ${CA_FILE}" && postconf -e "smtp_tls_CAfile = ${CA_FILE}"
    fi

    postconf -e "milter_protocol = 6"
    postconf -e "milter_default_action = accept"
    postconf -e "smtpd_milters = inet:localhost:8891"
    postconf -e "non_smtpd_milters = \$smtpd_milters"

    cat <<EOF > /etc/dovecot/conf.d/99-daffamedia.conf
mail_driver = maildir
mail_path = ~/Maildir
auth_allow_cleartext = yes
auth_mechanisms = plain login
service auth {
  unix_listener /var/spool/postfix/private/auth {
    mode = 0660
    user = postfix
    group = postfix
  }
}
ssl = yes
ssl_server_cert_file = ${CRT_FILE}
ssl_server_key_file = ${KEY_FILE}
EOF

    mkdir -p "${DKIM_DIR}"
    if [[ ! -f "${DKIM_DIR}/${SELECTOR}.private" ]]; then
        opendkim-genkey -b 2048 -d "${DOMAIN}" -D "${DKIM_DIR}" -s "${SELECTOR}" -v
    fi

    cat <<EOF > /etc/opendkim.conf
Syslog                  yes
SyslogSuccess           yes
LogWhy                  yes
Canonicalization        relaxed/simple
Mode                    sv
SubDomains              no
AutoRestart             yes
AutoRestartRate         10/1h
Background              yes
DNSTimeout              5
SignatureAlgorithm      rsa-sha256
UserID                  opendkim:opendkim
Socket                  inet:8891@localhost
PidFile                 /run/opendkim/opendkim.pid
UMask                   022
KeyTable                refile:/etc/opendkim/KeyTable
SigningTable            refile:/etc/opendkim/SigningTable
ExternalIgnoreList      refile:/etc/opendkim/TrustedHosts
InternalHosts           refile:/etc/opendkim/TrustedHosts
EOF

    cat <<EOF > /etc/opendkim/KeyTable
${SELECTOR}._domainkey.${DOMAIN} ${DOMAIN}:${SELECTOR}:${DKIM_DIR}/${SELECTOR}.private
EOF

    cat <<EOF > /etc/opendkim/SigningTable
*@${DOMAIN} ${SELECTOR}._domainkey.${DOMAIN}
EOF

    cat <<EOF > /etc/opendkim/TrustedHosts
127.0.0.1
localhost
${IP_SRV}
${SUBNET_LAN}
${SUBNET_CLIENT}
*.${DOMAIN}
${DOMAIN}
EOF

    chown -R opendkim:opendkim /etc/opendkim
    chmod 600 "${DKIM_DIR}/${SELECTOR}.private"

    postfix check
    doveconf -n >/dev/null
    systemctl enable opendkim postfix dovecot
    systemctl restart opendkim postfix dovecot

    echo "--- Uji Coba Bagian 5 ---"
    systemctl is-active opendkim postfix dovecot
    for port in 25 110 143; do
        timeout 2 bash -c "</dev/tcp/127.0.0.1/${port}" && echo "Port ${port}: OPEN" || echo "Port ${port}: CLOSED"
    done
    cat "${DKIM_DIR}/${SELECTOR}.txt"
}

# =====================================================================
# BAGIAN 6: Webmail Roundcube dengan Nginx + PHP-FPM
# =====================================================================
part6_roundcube_nginx() {
    CURRENT_STEP="Bagian 6: Roundcube + Nginx"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    DB_NAME="roundcube_db"
    DB_USER="roundcube_user"

    if [[ -z "${DB_PASS:-}" ]]; then
        read -p "Masukkan password database untuk user '${DB_USER}': " DB_PASS
    fi

    apt update -qq
    cat <<EOF | debconf-set-selections
roundcube-core roundcube/dbconfig-install boolean false
roundcube-core roundcube/database-type select mysql
EOF

    DEBIAN_FRONTEND=noninteractive apt install -y -qq \
        nginx mariadb-server php-fpm php-cli php-mysql php-intl php-mbstring \
        php-xml php-curl php-zip php-gd php-json php-gmp roundcube roundcube-mysql

    systemctl enable mariadb
    systemctl start mariadb

    mysql -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
    mysql -e "ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
    mysql -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';"
    mysql -e "FLUSH PRIVILEGES;"

    TABLE_COUNT=$(mysql -N -s -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
    if [[ "$TABLE_COUNT" -eq 0 ]]; then
        for schema_path in /usr/share/roundcube/SQL/mysql.initial.sql /usr/share/dbconfig-common/data/roundcube/install/mysql; do
            if [[ -f "$schema_path" ]]; then
                mysql "${DB_NAME}" < "$schema_path"
                break
            fi
        done
    fi

    DES_KEY=$(openssl rand -base64 24)
    cat <<EOF > /etc/roundcube/config.inc.php
<?php
\$config = array();
\$config['db_dsnw'] = 'mysqli://${DB_USER}:${DB_PASS}@localhost/${DB_NAME}';
\$config['default_host'] = 'localhost';
\$config['default_port'] = 143;
\$config['smtp_server'] = 'localhost';
\$config['smtp_port'] = 25;
\$config['smtp_user'] = '';
\$config['smtp_pass'] = '';
\$config['support_url'] = '';
\$config['product_name'] = 'Daffamedia Webmail';
\$config['des_key'] = '${DES_KEY}';
\$config['username_domain'] = '${DOMAIN}';
\$config['mail_domain'] = '${DOMAIN}';
\$config['plugins'] = array('archive', 'zipdownload');
\$config['skin'] = 'elastic';
EOF
    chown root:www-data /etc/roundcube/config.inc.php
    chmod 640 /etc/roundcube/config.inc.php

    PHP_SOCK=$(find /run/php/ -name "php*-fpm.sock" 2>/dev/null | head -n 1)
    if [[ -z "$PHP_SOCK" ]]; then
        echo "Error: Socket PHP-FPM tidak ditemukan di /run/php/."
        return 1
    fi

    CRT_FILE="${SSL_DIR}/srv.crt"
    KEY_FILE="${SSL_DIR}/srv.key"

    if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
        cat <<EOF > /etc/nginx/sites-available/roundcube
server {
    listen 80;
    listen ${IP_SRV}:80;
    server_name ${WEBMAIL_HOST} ${IP_SRV};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    listen ${IP_SRV}:443 ssl;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    ssl_certificate ${CRT_FILE};
    ssl_certificate_key ${KEY_FILE};

    root /usr/share/roundcube;
    index index.php;
    client_max_body_size 25M;

    access_log /var/log/nginx/roundcube_access.log;
    error_log /var/log/nginx/roundcube_error.log;

    location / {
        try_files \$uri \$uri/ /index.php?\$args;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ~ /\.(ht|svn|git) {
        deny all;
    }
}
EOF
    else
        cat <<EOF > /etc/nginx/sites-available/roundcube
server {
    listen 80;
    listen ${IP_SRV}:80;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    root /usr/share/roundcube;
    index index.php;
    client_max_body_size 25M;

    access_log /var/log/nginx/roundcube_access.log;
    error_log /var/log/nginx/roundcube_error.log;

    location / {
        try_files \$uri \$uri/ /index.php?\$args;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ~ /\.(ht|svn|git) {
        deny all;
    }
}
EOF
    fi

    ln -sf /etc/nginx/sites-available/roundcube /etc/nginx/sites-enabled/roundcube
    rm -f /etc/nginx/sites-enabled/default

    nginx -t
    PHP_SVC=$(basename "${PHP_SOCK}" .sock)
    systemctl restart "${PHP_SVC}" || true
    systemctl enable nginx
    systemctl restart nginx

    echo "--- Uji Coba Bagian 6 ---"
    systemctl is-active mariadb nginx
    curl -k -s -L -o /dev/null -w "HTTP Status: %{http_code}\n" "https://127.0.0.1/" -H "Host: ${WEBMAIL_HOST}"
}

# =====================================================================
# BAGIAN 7: File Sharing dengan Samba
# =====================================================================
part7_samba() {
    CURRENT_STEP="Bagian 7: File Sharing Samba"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    SMB_CONF="/etc/samba/smb.conf"
    PUBLIC_DIR="/srv/samba/public"
    PRIVATE_DIR="/srv/samba/private"
    SMB_USER="user1"

    if [[ -z "${SMB_PASS:-}" ]]; then
        read -s -p "Masukkan password Samba untuk user '${SMB_USER}': " SMB_PASS
        echo ""
    fi

    apt update -qq
    DEBIAN_FRONTEND=noninteractive apt install -y -qq samba samba-common-bin smbclient

    if systemctl list-unit-files | grep -q "^samba-ad-dc.service"; then
        systemctl stop samba-ad-dc 2>/dev/null || true
        systemctl disable samba-ad-dc 2>/dev/null || true
    fi

    mkdir -p "${PUBLIC_DIR}" "${PRIVATE_DIR}"
    chmod 0777 "${PUBLIC_DIR}"
    chown nobody:nogroup "${PUBLIC_DIR}"

    if id "${SMB_USER}" >/dev/null 2>&1; then
        SMB_GROUP=$(id -gn "${SMB_USER}")
        chown -R "${SMB_USER}:${SMB_GROUP}" "${PRIVATE_DIR}"
        chmod 0770 "${PRIVATE_DIR}"
        (echo "${SMB_PASS}"; echo "${SMB_PASS}") | smbpasswd -s -a "${SMB_USER}"
        smbpasswd -e "${SMB_USER}"
    else
        echo "Peringatan: User '${SMB_USER}' belum ditemukan di sistem."
        chown -R root:root "${PRIVATE_DIR}"
        chmod 0750 "${PRIVATE_DIR}"
    fi

    cat <<EOF > "${SMB_CONF}"
[global]
   workgroup = DAFFAMEDIA
   server string = Daffamedia Samba Server (%h)
   security = user
   map to guest = Bad User
   dns proxy = no
   log file = /var/log/samba/log.%m
   max log size = 1000
   logging = file
   server role = standalone server
   obey pam restrictions = yes
   hosts allow = 127. ${PREFIX_LAN} ${PREFIX_CLIENT}
   hosts deny = ALL

[public]
   path = ${PUBLIC_DIR}
   browseable = yes
   read only = no
   guest ok = yes
   force user = nobody
   create mask = 0666
   directory mask = 0777

[private]
   path = ${PRIVATE_DIR}
   browseable = yes
   read only = no
   guest ok = no
   valid users = ${SMB_USER}
   create mask = 0660
   directory mask = 0770
EOF

    testparm -s >/dev/null
    systemctl enable smbd
    systemctl restart smbd
    if systemctl list-unit-files | grep -q "^nmbd.service"; then
        systemctl enable nmbd || true
        systemctl restart nmbd || true
    fi

    echo "--- Uji Coba Bagian 7 ---"
    systemctl is-active smbd
    smbclient //127.0.0.1/public -N -c "ls" || true
    if id "${SMB_USER}" >/dev/null 2>&1; then
        smbclient //127.0.0.1/private -U "${SMB_USER}%${SMB_PASS}" -c "ls" || true
    fi
}

# =====================================================================
# BAGIAN 8: Keamanan Server – SSH Hardening & Firewall nftables
# =====================================================================
part8_ssh_nftables() {
    CURRENT_STEP="Bagian 8: SSH Hardening & nftables"
    echo ""
    echo ">>> [${CURRENT_STEP}] <<<"

    SSHD_DROPIN="/etc/ssh/sshd_config.d/99-daffamedia-hardening.conf"
    NFT_CONF="/etc/nftables.conf"
    BACKUP_DIR="/root/sec-backup-$(date +%F_%H%M%S)"

    apt update -qq
    DEBIAN_FRONTEND=noninteractive apt install -y -qq openssh-server nftables

    mkdir -p "${BACKUP_DIR}"
    cp -a /etc/ssh/sshd_config "${BACKUP_DIR}/sshd_config.bak" 2>/dev/null || true
    cp -a "${NFT_CONF}" "${BACKUP_DIR}/nftables.conf.bak" 2>/dev/null || true

    mkdir -p /etc/ssh/sshd_config.d
    cat <<EOF > "${SSHD_DROPIN}"
Port 22
PermitRootLogin prohibit-password
PasswordAuthentication yes
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
X11Forwarding no
AllowTcpForwarding yes
EOF

    sshd -t
    systemctl enable ssh
    systemctl restart ssh

    cat <<EOF > "${NFT_CONF}"
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    set trusted_nets {
        type ipv4_addr
        flags interval
        elements = {
            127.0.0.0/8,
            ${SUBNET_LAN},
            ${SUBNET_CLIENT}
        }
    }

    chain input {
        type filter hook input priority 0; policy drop;

        iif "lo" accept
        ct state established,related accept
        ct state invalid drop

        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept

        tcp dport 22 ct state new accept
        ip saddr @trusted_nets udp dport 53 accept
        ip saddr @trusted_nets tcp dport 53 accept
        tcp dport { 80, 443 } ct state new accept
        ip saddr @trusted_nets tcp dport { 25, 110, 143, 465, 587, 993, 995 } ct state new accept
        ip saddr @trusted_nets tcp dport { 139, 445 } ct state new accept
        ip saddr @trusted_nets tcp dport { 389, 636 } ct state new accept
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy accept;
    }
}
EOF

    chmod 0644 "${NFT_CONF}"
    nft -c -f "${NFT_CONF}"
    systemctl enable nftables
    systemctl restart nftables

    echo "--- Uji Coba Bagian 8 ---"
    systemctl is-active ssh nftables
    ss -tulpn | grep -E ':(22|53|80|443|139|445)\b' || true
    nft list chain inet filter input
}

# =====================================================================
# MENU UTAMA
# =====================================================================
require_root
collect_inputs

echo ""
echo "=================================================================="
echo "   SKRIP OTOMATISASI LKS ITNSA - DAFFAMEDIA (BAGIAN 2 - 8)"
echo "=================================================================="
echo "  [0] Jalankan SEMUA bagian (Bagian 2 s/d Bagian 8)"
echo "  [2] Bagian 2: CA & Sertifikat TLS"
echo "  [3] Bagian 3: DNS Server (Bind9 Split-Horizon)"
echo "  [4] Bagian 4: OpenLDAP & Integrasi Login NSS/PAM"
echo "  [5] Bagian 5: Mail Server (Postfix + Dovecot + OpenDKIM)"
echo "  [6] Bagian 6: Webmail Roundcube (Nginx + PHP-FPM)"
echo "  [7] Bagian 7: File Sharing (Samba)"
echo "  [8] Bagian 8: Keamanan Server (SSH Hardening & nftables)"
echo "=================================================================="
read -p "Pilih menu [0/2/3/4/5/6/7/8]: " PILIHAN

case "${PILIHAN}" in
    0)
        part2_ca_tls
        part3_dns_bind9
        part4_openldap_nss_pam
        part5_mail_server
        part6_roundcube_nginx
        part7_samba
        part8_ssh_nftables
        ;;
    2) part2_ca_tls ;;
    3) part3_dns_bind9 ;;
    4) part4_openldap_nss_pam ;;
    5) part5_mail_server ;;
    6) part6_roundcube_nginx ;;
    7) part7_samba ;;
    8) part8_ssh_nftables ;;
    *)
        echo "Pilihan tidak valid."
        exit 1
        ;;
esac

echo ""
echo "Selesai memproses pilihan [${PILIHAN}]."
