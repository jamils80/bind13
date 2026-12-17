export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
systemctl stop smbd nmbd winbind samba-ad-dc 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt purge -y \
    samba samba-common samba-common-bin samba-ad-dc winbind libnss-winbind libpam-winbind smbclient
apt autoremove --purge -y
