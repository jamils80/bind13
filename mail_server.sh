#!/bin/bash
set -e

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

# Pulihkan file conf.d bawaan Dovecot 2.4 jika sebelumnya sempat tertimpa sintaks Dovecot 2.3
if grep -q "disable_plaintext_auth" /etc/dovecot/conf.d/10-auth.conf 2>/dev/null || [ ! -f /etc/dovecot/conf.d/10-auth.conf ]; then
    rm -f /etc/dovecot/conf.d/10-auth.conf /etc/dovecot/conf.d/10-mail.conf /etc/dovecot/conf.d/10-ssl.conf
    DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Options::="--force-confmiss" install --reinstall -y dovecot-core dovecot-imapd dovecot-pop3d
fi

CRT_FILE="${SSL_DIR}/srv.crt"
KEY_FILE="${SSL_DIR}/srv.key"
CA_FILE="${SSL_DIR}/ca.crt"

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

postconf -# smtpd_use_tls 2>/dev/null || true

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

postconf -e "smtpd_sasl_type = dovecot"
postconf -e "smtpd_sasl_path = private/auth"
postconf -e "smtpd_sasl_auth_enable = yes"
postconf -e "smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated, reject_unauth_destination"

postconf -e "milter_protocol = 6"
postconf -e "milter_default_action = accept"
postconf -e "smtpd_milters = inet:localhost:8891"
postconf -e "non_smtpd_milters = \$smtpd_milters"

echo "=== 2. Konfigurasi Dovecot 2.4 (Maildir + IMAP/POP3 + SASL) ==="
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

echo "=== 3. Konfigurasi OpenDKIM & Sinkronisasi DNS BIND9 ==="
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

# Masukkan record TXT DKIM (format multi-string <255 char asli dari default.txt) ke semua file zona forward BIND9
if [[ -d /etc/bind ]]; then
    for ZONE in /etc/bind/db.*daffamedia* /etc/bind/*internal* /etc/bind/*external*; do
        if [[ -f "${ZONE}" ]] && grep -q "IN[[:space:]]\+NS" "${ZONE}" && ! grep -q "PTR" "${ZONE}"; then
            # Hapus record default._domainkey lama (baik 1 baris maupun multi-baris)
            sed -i '/default\._domainkey/,/)/d' "${ZONE}"
            sed -i '/default\._domainkey/d' "${ZONE}"
            echo "" >> "${ZONE}"
            cat "${DKIM_DIR}/${SELECTOR}.txt" >> "${ZONE}"
        fi
    done
    # Pastikan resolver DNS utama server menunjuk ke 127.0.0.1 di baris pertama
    printf "nameserver 127.0.0.1\nsearch ${DOMAIN}\n" > /etc/resolv.conf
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
echo "=== 4. Uji Coba Port Mail & Validasi DKIM ==="
for port in 25 143 110; do
    timeout 2 bash -c "</dev/tcp/127.0.0.1/${port}" && echo "Port ${port}: OPEN" || echo "Port ${port}: CLOSED"
done

opendkim-testkey -d "${DOMAIN}" -s "${SELECTOR}" -vvv || true

echo "=== Status Layanan ==="
systemctl is-active opendkim postfix dovecot

echo ""
echo "=== 5. Pengujian Kirim & Terima Email (User LDAP user1) ==="
if id "user1" &>/dev/null; then
    # Pastikan direktori /home/user1 sudah ada meskipun user1 belum pernah login
    if [[ ! -d /home/user1 ]]; then
        cp -r /etc/skel /home/user1
        chown -R user1:10001 /home/user1
        chmod 750 /home/user1
    fi

    /usr/sbin/sendmail user1@${DOMAIN} <<EOF
From: admin@${DOMAIN}
To: user1@${DOMAIN}
Subject: Uji Coba Mail Server LKS 2026

Halo user1, mail server Daffamedia berhasil terintegrasi dengan OpenLDAP dan OpenDKIM.
EOF
    postqueue -f
    sleep 2
    echo "Isi direktori /home/user1/Maildir/new/:"
    ls -la /home/user1/Maildir/new/
else
    echo "Info: Akun user1 belum ditemukan di NSS/LDAP, melewati pengiriman email uji coba."
fi
