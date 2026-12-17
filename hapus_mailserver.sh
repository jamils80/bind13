export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
systemctl stop postfix dovecot opendkim 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt purge -y postfix dovecot-core dovecot-imapd dovecot-pop3d opendkim opendkim-tools
apt autoremove --purge -y
