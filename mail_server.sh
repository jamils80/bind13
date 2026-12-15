#!/bin/bash
set -e

DOMAIN="daffamedia.id"
MAIL_HOST="mail.daffamedia.id"
SRV_HOST="srv.daffamedia.id"
SSL_DIR="/etc/ssl/daffamedia-ca"
DKIM_DIR="/etc/opendkim/keys/${DOMAIN}"
SELECTOR="default"

echo "=== Setup Mail Server (Postfix + Dovecot + OpenDKIM) - Daffamedia ==="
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
    echo "Pastikan Bagian 2 (CA & Sertifikat TLS) sudah dijalankan di ${SSL_DIR}."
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

# Konfigurasi TLS Postfix menggunakan sertifikat CA Daffamedia
if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    postconf -e "smtpd_use_tls = yes"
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

# Integrasi milter OpenDKIM ke Postfix
postconf -e "milter_protocol = 6"
postconf -e "milter_default_action = accept"
postconf -e "smtpd_milters = inet:localhost:8891"
postconf -e "non_smtpd_milters = \$smtpd_milters"

echo "=== 2. Konfigurasi Dovecot (Maildir + IMAP/POP3) ==="
cat <<EOF > /etc/dovecot/conf.d/10-mail.conf
mail_location = maildir:~/Maildir
namespace inbox {
  inbox = yes
}
EOF

cat <<EOF > /etc/dovecot/conf.d/10-auth.conf
disable_plaintext_auth = no
auth_mechanisms = plain login
!include auth-system.conf.ext
EOF

if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    cat <<EOF > /etc/dovecot/conf.d/10-ssl.conf
ssl = yes
ssl_cert = <${CRT_FILE}
ssl_key = <${KEY_FILE}
EOF
fi

echo "=== 3. Konfigurasi OpenDKIM ==="
mkdir -p "${DKIM_DIR}"
opendkim-genkey -b 2048 -d "${DOMAIN}" -D "${DKIM_DIR}" -s "${SELECTOR}" -v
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

echo "Memvalidasi konfigurasi dan merestart layanan..."
postfix check
doveconf -n >/dev/null

systemctl restart opendkim
systemctl restart postfix
systemctl restart dovecot

systemctl enable opendkim postfix dovecot

echo "=== Uji Coba Port Mail & DKIM ==="
for port in 25 143 110; do
    timeout 2 bash -c "</dev/tcp/127.0.0.1/${port}" && echo "Port ${port}: OPEN" || echo "Port ${port}: CLOSED"
done
opendkim-testkey -d "${DOMAIN}" -s "${SELECTOR}" -vvv || true
echo "=== Status Layanan ==="
systemctl is-active opendkim postfix dovecot

echo "=== Catatan DNS TXT Record untuk DKIM (${SELECTOR}._domainkey.${DOMAIN}) ==="
cat "${DKIM_DIR}/${SELECTOR}.txt"
