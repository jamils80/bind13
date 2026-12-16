#!/bin/bash
set -e

# Pastikan PATH menyertakan sbin agar postconf, doveconf, dan opendkim-genkey terbaca
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

DOMAIN="daffamedia.id"
MAIL_HOST="mail.daffamedia.id"
SRV_HOST="srv.daffamedia.id"
SSL_DIR="/etc/ssl/daffamedia-ca"
DKIM_DIR="/etc/opendkim/keys/${DOMAIN}"
SELECTOR="default"

echo "=== Setup Mail Server (Postfix + Dovecot 2.4 + OpenDKIM) - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

IP_SRV="10.${X}.20.10"
SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"

echo "Menyiapkan konfigurasi awal paket mail server..."
apt update
cat <<EOF | debconf-set-selections
postfix postfix/mailname string ${DOMAIN}
postfix postfix/main_mailer_type string 'Internet Site'
dovecot-core dovecot-core/create-ssl-cert boolean false
dovecot-imapd dovecot-imapd/create-ssl-cert boolean false
dovecot-pop3d dovecot-pop3d/create-ssl-cert boolean false
EOF

DEBIAN_FRONTEND=noninteractive apt install -y postfix dovecot-core dovecot-imapd dovecot-pop3d opendkim opendkim-tools

CRT_FILE="${SSL_DIR}/srv.crt"
KEY_FILE="${SSL_DIR}/srv.key"
CA_FILE="${SSL_DIR}/ca.crt"

if [[ ! -f "${CRT_FILE}" || ! -f "${KEY_FILE}" ]]; then
    echo "Peringatan: Sertifikat ${CRT_FILE} atau key ${KEY_FILE} belum ditemukan."
    echo "Pastikan sertifikat_ca.sh sudah dijalankan di ${SSL_DIR}."
fi

echo "=== 1. Konfigurasi Postfix ==="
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

# Hapus parameter lama smtpd_use_tls agar tidak muncul warning pada Postfix 3.10
postconf -# smtpd_use_tls 2>/dev/null || true

# Konfigurasi TLS Postfix menggunakan sertifikat CA Daffamedia
if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    postconf -e "smtpd_tls_cert_file = ${CRT_FILE}"
    postconf -e "smtpd_tls_key_file = ${KEY_FILE}"
    postconf -e "smtpd_tls_security_level = may"
    postconf -e "smtp_tls_cert_file = ${CRT_FILE}"
    postconf -e "smtp_tls_key_file = ${KEY_FILE}"
    postconf -e "smtp_tls_security_level = may"
    if [[ -f "${CA_FILE}" ]]; then
        postconf -e "smtpd_tls_CAfile = ${CA_FILE}"
        postconf -e "smtp_tls_CAfile = ${CA_FILE}"
    fi
fi

# Aktifkan SASL Auth Postfix melalui Dovecot agar client email bisa kirim email
postconf -e "smtpd_sasl_type = dovecot"
postconf -e "smtpd_sasl_path = private/auth"
postconf -e "smtpd_sasl_auth_enable = yes"
postconf -e "smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated, reject_unauth_destination"

# Integrasi milter OpenDKIM ke Postfix
postconf -e "milter_protocol = 6"
postconf -e "milter_default_action = accept"
postconf -e "smtpd_milters = inet:localhost:8891"
postconf -e "non_smtpd_milters = \$smtpd_milters"

echo "=== 2. Konfigurasi Dovecot 2.4 (Maildir + IMAP/POP3 + SASL) ==="
# Gunakan file override 99-daffamedia.conf dengan sintaks Dovecot 2.4 agar tidak merusak conf.d bawaan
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
EOF

if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    cat <<EOF >> /etc/dovecot/conf.d/99-daffamedia.conf

ssl = yes
ssl_server_cert_file = ${CRT_FILE}
ssl_server_key_file = ${KEY_FILE}
EOF
fi

# Kembalikan file 10-mail.conf, 10-auth.conf, dan 10-ssl.conf bawaan paket jika sebelumnya tertimpa sintaks Dovecot 2.3
if grep -q "disable_plaintext_auth" /etc/dovecot/conf.d/10-auth.conf 2>/dev/null; then
    apt-get -o Dpkg::Options::="--force-confmiss" install --reinstall -y dovecot-core
    rm -f /etc/dovecot/conf.d/10-auth.conf /etc/dovecot/conf.d/10-mail.conf /etc/dovecot/conf.d/10-ssl.conf
    DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Options::="--force-confnew" install --reinstall -y dovecot-core dovecot-imapd dovecot-pop3d
fi

echo "=== 3. Konfigurasi OpenDKIM ==="
mkdir -p "${DKIM_DIR}" /run/opendkim
chown -R opendkim:opendkim /run/opendkim

if [[ ! -f "${DKIM_DIR}/${SELECTOR}.private" ]]; then
    opendkim-genkey -b 2048 -d "${DOMAIN}" -D "${DKIM_DIR}" -s "${SELECTOR}" -v
fi
chown -R opendkim:opendkim /etc/opendkim
chmod 600 "${DKIM_DIR}/${SELECTOR}.private"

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

# Masukkan otomatis Public Key DKIM ke zona DNS BIND9 jika file zona tersedia
DKIM_PUB_KEY=$(grep -o '"p=[^"]*"' "${DKIM_DIR}/${SELECTOR}.txt" | tr -d '"' | sed 's/^p=//')
if [[ -n "${DKIM_PUB_KEY}" ]]; then
    for ZONE_FILE in /etc/bind/db.daffamedia.internal /etc/bind/db.daffamedia.external; do
        if [[ -f "${ZONE_FILE}" ]]; then
            sed -i "s|ISI_PUBLIC_KEY_OPENDKIM|${DKIM_PUB_KEY}|g" "${ZONE_FILE}"
        fi
    done
    systemctl restart named 2>/dev/null || true
fi

echo "Memvalidasi konfigurasi dan merestart layanan..."
postfix check
doveconf -n >/dev/null

systemctl enable opendkim postfix dovecot
systemctl restart opendkim
systemctl restart postfix
systemctl restart dovecot

echo ""
echo "=== Uji Coba Port Mail & DKIM ==="
for port in 25 143 110; do
    timeout 2 bash -c "</dev/tcp/127.0.0.1/${port}" && echo "Port ${port}: OPEN" || echo "Port ${port}: CLOSED"
done
opendkim-testkey -d "${DOMAIN}" -s "${SELECTOR}" -vvv || true
echo "=== Status Layanan ==="
systemctl is-active opendkim postfix dovecot

echo "=== Catatan DNS TXT Record untuk DKIM (${SELECTOR}._domainkey.${DOMAIN}) ==="
cat "${DKIM_DIR}/${SELECTOR}.txt"
