#!/bin/bash
set -e

export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

SMB_CONF="/etc/samba/smb.conf"
BACKUP_DIR="/root/samba-backup-$(date +%F_%H%M%S)"
PUBLIC_DIR="/srv/samba/public"
PRIVATE_DIR="/srv/samba/private"
SMB_USER="user1"

echo "=== Setup File Sharing Samba - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

read -s -p "Masukkan password Samba untuk user '${SMB_USER}': " SMB_PASS
echo ""

if [[ -z "$SMB_PASS" ]]; then
    echo "Error: Password Samba tidak boleh kosong."
    exit 1
fi

SUBNET_LAN="10.${X}.20."
SUBNET_CLIENT="172.16.${X}."

echo "Menginstal paket Samba & smbclient..."
apt update
DEBIAN_FRONTEND=noninteractive apt install -y samba samba-common-bin smbclient

# Pastikan mode AD-DC nonaktif agar tidak bentrok dengan smbd standalone
if systemctl list-unit-files | grep -q "^samba-ad-dc.service"; then
    systemctl stop samba-ad-dc 2>/dev/null || true
    systemctl disable samba-ad-dc 2>/dev/null || true
fi

mkdir -p "${BACKUP_DIR}"
if [[ -f "${SMB_CONF}" ]]; then
    cp -a "${SMB_CONF}" "${BACKUP_DIR}/smb.conf.bak"
    echo "Backup konfigurasi lama disimpan di: ${BACKUP_DIR}/smb.conf.bak"
fi

echo "Menyiapkan direktori berbagi file..."
mkdir -p "${PUBLIC_DIR}" "${PRIVATE_DIR}"

# Folder public: dapat diakses/ditulisi di jaringan lokal/klien
chmod 0777 "${PUBLIC_DIR}"
chown nobody:nogroup "${PUBLIC_DIR}"

# Folder private: khusus user terotentikasi (gunakan grup utama user dari NSS/LDAP)
if id "${SMB_USER}" >/dev/null 2>&1; then
    SMB_GROUP=$(id -gn "${SMB_USER}")
    chown -R "${SMB_USER}:${SMB_GROUP}" "${PRIVATE_DIR}"
    chmod 0770 "${PRIVATE_DIR}"
else
    echo "Peringatan: User sistem '${SMB_USER}' belum ditemukan. Pastikan NSS/LDAP user1 aktif atau buat user lokal terlebih dahulu."
    chown -R root:root "${PRIVATE_DIR}"
    chmod 0750 "${PRIVATE_DIR}"
fi

# Daftarkan / perbarui password Samba user jika user ada di sistem
if id "${SMB_USER}" >/dev/null 2>&1; then
    (echo "${SMB_PASS}"; echo "${SMB_PASS}") | smbpasswd -s -a "${SMB_USER}"
    smbpasswd -e "${SMB_USER}"
fi

echo "Menulis konfigurasi ${SMB_CONF}..."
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
   panic action = /usr/share/samba/panic-action %d
   server role = standalone server
   obey pam restrictions = yes
   unix password sync = yes
   passwd program = /usr/bin/passwd %u
   passwd chat = *Enter\snew\s*\spassword:* %n\n *Retype\snew\s*\spassword:* %n\n *password\supdated\ssuccessfully* .
   pam password change = yes
   hosts allow = 127. ${SUBNET_LAN} ${SUBNET_CLIENT}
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

echo "Memvalidasi konfigurasi Samba..."
testparm -s >/dev/null

echo "Merestart dan mengaktifkan layanan Samba..."
systemctl restart smbd
systemctl enable smbd

if systemctl list-unit-files | grep -q "^nmbd.service"; then
    systemctl restart nmbd || true
    systemctl enable nmbd || true
fi

echo ""
echo "=== Status Layanan Samba ==="
systemctl is-active smbd
smbclient -L localhost -N || true

echo ""
echo "=== Uji Coba Akses Share Samba ==="
smbclient //127.0.0.1/public -N -c "ls"
smbclient //127.0.0.1/private -U "${SMB_USER}%${SMB_PASS}" -c "ls"
