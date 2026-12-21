#!/bin/bash
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

X=2
TARGET_USER="user"
DOMAIN="daffamedia.id"
MAIL_HOST="mail.daffamedia.id"
SRV_HOST="srv.daffamedia.id"
SSL_DIR="/etc/ssl/daffamedia-ca"
DKIM_DIR="/etc/opendkim/keys/${DOMAIN}"
SELECTOR="default"

IP_SRV="10.${X}.20.10"
SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"

echo "=== Setup Mail Server (Absen = ${X}, User = ${TARGET_USER}) ==="
apt update
cat <<EOF | debconf-set-selections
postfix postfix/mailname string ${DOMAIN}
postfix postfix/main_mailer_type string 'Internet Site'
dovecot-core dovecot-core/create-ssl-cert boolean false
dovecot-imapd dovecot-imapd/create-ssl-cert boolean false
dovecot-pop3d dovecot-pop3d/create-ssl-cert boolean false
EOF

DEBIAN_FRONTEND=noninteractive apt install -y postfix dovecot-core dovecot-imapd dovecot-pop3d opendkim opendkim-tools

if grep -q "disable_plaintext_auth" /etc/dovecot/conf.d/10-auth.conf 2>/dev/null || [ ! -f /etc/dovecot/conf.d/10-auth.conf ]; then
    rm -f /etc/dovecot/conf.d/10-auth.conf /etc/dovecot/conf.d/10-mail.conf /etc/dovecot/conf.d/10-ssl.conf
    DEBIAN_FRONTEND=noninteractive apt-get -o Dpkg::Options::="--force-confmiss" install --reinstall -y dovecot-core dovecot-imapd dovecot-pop3d
fi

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
postconf -# smtpd_use_tls 2>/dev/null || true

if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    postconf -e "smtpd_tls_cert_file = ${CRT_FILE}"
    postconf -e "smtpd_tls_key_file = ${KEY_FILE}"
    postconf -e "smtpd_tls_security_level = may"
    postconf -e "smtp_tls_cert_file = ${CRT_FILE}"
    postconf -e "smtp_tls_key_file = ${KEY_FILE}"
    postconf -e "smtp_tls_security_level = may"
    [[ -f "${CA_FILE}" ]] && postconf -e "smtpd_tls_CAfile = ${CA_FILE}" && postconf -e "smtp_tls_CAfile = ${CA_FILE}"
fi

postconf -e "smtpd_sasl_type = dovecot"
postconf -e "smtpd_sasl_path = private/auth"
postconf -e "smtpd_sasl_auth_enable = yes"
postconf -e "smtpd_recipient_restrictions = permit_mynetworks, permit_sasl_authenticated, reject_unauth_destination"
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
EOF

if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    cat <<EOF >> /etc/dovecot/conf.d/99-daffamedia.conf
ssl = yes
ssl_server_cert_file = ${CRT_FILE}
ssl_server_key_file = ${KEY_FILE}
EOF
fi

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

echo "${SELECTOR}._domainkey.${DOMAIN} ${DOMAIN}:${SELECTOR}:${DKIM_DIR}/${SELECTOR}.private" > /etc/opendkim/KeyTable
echo "*@${DOMAIN} ${SELECTOR}._domainkey.${DOMAIN}" > /etc/opendkim/SigningTable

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

# PERBAIKAN: Hapus baris default._domainkey dengan aman lalu append
if [[ -d /etc/bind ]]; then
    for ZONE in /etc/bind/db.daffamedia.internal /etc/bind/db.daffamedia.external; do
        if [[ -f "${ZONE}" ]]; then
            sed -i '/default\._domainkey/d' "${ZONE}"
            echo "" >> "${ZONE}"
            cat "${DKIM_DIR}/${SELECTOR}.txt" >> "${ZONE}"
        fi
    done
    systemctl restart named 2>/dev/null || true
fi

postfix check
doveconf -n >/dev/null
systemctl enable opendkim postfix dovecot
systemctl restart opendkim postfix dovecot

if id "${TARGET_USER}" &>/dev/null; then
    mkdir -p "/home/${TARGET_USER}/Maildir"/{cur,new,tmp}
    chown -R "${TARGET_USER}:$(id -gn "${TARGET_USER}")" "/home/${TARGET_USER}/Maildir"
    chmod -R 700 "/home/${TARGET_USER}/Maildir"
    echo "Subject: Uji Coba Mail Server" | /usr/sbin/sendmail "${TARGET_USER}@${DOMAIN}" || true
fi
echo "[OK] Mail Server aktif."

echo ""
echo "========================================================="
echo "[OK] Mail Server (Postfix, Dovecot, OpenDKIM) selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active opendkim postfix dovecot"
echo "  doveadm auth test user user"
echo "  ss -tulpn | grep -E ':(25|110|143)'"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  postfix check && doveconf -n >/dev/null"
echo "  journalctl -u opendkim -u postfix -u dovecot -n 25 --no-pager"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/rouncube_nginx.sh s.id/rouncube_nginx"
echo "  chmod +x /etc/rouncube_nginx.sh && /etc/rouncube_nginx.sh"
echo "========================================================="
