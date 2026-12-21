#!/bin/bash
# samba.sh (Absen = 2, User/Pass = user)
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

X=2
SMB_USER="user"
SMB_PASS="user"
SMB_CONF="/etc/samba/smb.conf"
PUBLIC_DIR="/srv/samba/public"
PRIVATE_DIR="/srv/samba/private"

apt update
DEBIAN_FRONTEND=noninteractive apt install -y samba samba-common-bin smbclient

mkdir -p "${PUBLIC_DIR}" "${PRIVATE_DIR}"
chmod 0777 "${PUBLIC_DIR}"
chown nobody:nogroup "${PUBLIC_DIR}"

if ! id "${SMB_USER}" >/dev/null 2>&1; then
    useradd -m -s /bin/bash "${SMB_USER}"
    echo "${SMB_USER}:${SMB_PASS}" | chpasswd
fi

chown -R "${SMB_USER}:$(id -gn "${SMB_USER}")" "${PRIVATE_DIR}"
chmod 0770 "${PRIVATE_DIR}"

smbpasswd -x user1 2>/dev/null || true
(echo "${SMB_PASS}"; echo "${SMB_PASS}") | smbpasswd -s -a "${SMB_USER}"
smbpasswd -e "${SMB_USER}"

cat <<EOF > "${SMB_CONF}"
[global]
   workgroup = DAFFAMEDIA
   server string = Daffamedia Samba Server (%h)
   security = user
   map to guest = Bad User
   dns proxy = no
   server role = standalone server
   hosts allow = 127. 10.${X}.20. 172.16.${X}.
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
systemctl enable --now smbd
systemctl restart smbd

echo ""
echo "========================================================="
echo "[OK] Konfigurasi File Sharing (Samba) selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active smbd"
echo "  smbclient -L //127.0.0.1 -N"
echo "  smbclient //127.0.0.1/private -U user%user -c 'ls'"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  testparm -s"
echo "  pdbedit -L -v"
echo "  ls -ld /srv/samba/public /srv/samba/private"
echo "  journalctl -u smbd -n 25 --no-pager"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/ssh_nftables.sh s.id/ssh_nftables"
echo "  chmod +x /etc/ssh_nftables.sh && /etc/ssh_nftables.sh"
echo "========================================================="
