export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
systemctl stop slapd 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt purge -y slapd ldap-utils
rm -rf /etc/ldap /var/lib/ldap /var/backups/slapd* /root/ldif
