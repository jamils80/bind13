#!/bin/bash
set -e

echo "========================================================"
echo "  RESET TOTAL LAYANAN SIMULASI LKS (KECUALI IP & SSH)"
echo "========================================================"

if [ "$EUID" -ne 0 ]; then
  echo "[!] Jalankan sebagai root: sudo bash $0"
  exit 1
fi

read -rp "Yakin ingin menghapus semua layanan & konfigurasi LKS? (ketik 'ya'): " CONFIRM
if [ "$CONFIRM" != "ya" ]; then
  echo "[*] Dibatalkan."
  exit 0
fi

# 1. Hentikan & hapus paket layanan (LDAP, Mail, Webmail, Samba, DNS)
echo ""
echo "[1/6] Menghapus paket layanan (slapd, mail, webmail, samba, bind9)..."
apt purge -y slapd ldap-utils nslcd libnss-ldapd libpam-ldapd \
  postfix dovecot-imapd dovecot-pop3d dovecot-core opendkim opendkim-tools \
  roundcube roundcube-core roundcube-mysql nginx mariadb-server \
  samba bind9 bind9utils || true

# 2. Hapus folder data, konfigurasi, database, dan Maildir
echo ""
echo "[2/6] Menghapus sisa folder data & konfigurasi..."
rm -rf /etc/ldap /var/lib/ldap \
       /etc/postfix /etc/dovecot /etc/opendkim \
       /etc/roundcube /var/lib/mysql /etc/nginx \
       /etc/samba /srv/samba \
       /etc/bind \
       /home/*/Maildir

# 3. Hapus Sertifikat Root CA & bersihkan trust store Debian
echo ""
echo "[3/6] Menghapus Sertifikat Root CA..."
rm -rf /etc/ssl/daffamedia-ca
rm -f /usr/local/share/ca-certificates/daffamedia*.crt /usr/local/share/ca-certificates/ca.crt
update-ca-certificates --fresh

# 4. Bersihkan konfigurasi NSS LDAP di /etc/nsswitch.conf
echo ""
echo "[4/6] Membersihkan entri ldap dari /etc/nsswitch.conf..."
if [ -f /etc/nsswitch.conf ]; then
  sed -i -E 's/^(passwd|group|shadow):.*/\1:         files/' /etc/nsswitch.conf
fi

# 5. Reset SSH Hardening (tanpa menghapus openssh-server) & nftables
echo ""
echo "[5/6] Menghapus SSH hardening drop-in & mengosongkan nftables..."
rm -f /etc/ssh/sshd_config.d/99-daffamedia-hardening.conf
systemctl restart ssh || true

if command -v nft >/dev/null 2>&1; then
  nft flush ruleset || true
  cat <<'EOF' > /etc/nftables.conf
#!/usr/sbin/nft -f
flush ruleset
EOF
  systemctl restart nftables || true
fi

# 6. Bersihkan paket dependensi tidak terpakai
echo ""
echo "[6/6] Menjalankan apt autoremove..."
apt autoremove -y

echo ""
echo "========================================================"
echo "  [SELESAI] Server sudah bersih & siap wget dari awal."
echo "========================================================"
