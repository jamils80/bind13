#!/bin/bash
set -e

SSHD_CONF="/etc/ssh/sshd_config"
SSHD_DROPIN="/etc/ssh/sshd_config.d/99-daffamedia-hardening.conf"
NFT_CONF="/etc/nftables.conf"
BACKUP_DIR="/root/sec-backup-$(date +%F_%H%M%S)"

echo "=== Setup SSH Hardening & Firewall nftables - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"

echo "Menginstal openssh-server dan nftables..."
apt update
DEBIAN_FRONTEND=noninteractive apt install -y openssh-server nftables

mkdir -p "${BACKUP_DIR}"
cp -a "${SSHD_CONF}" "${BACKUP_DIR}/sshd_config.bak" 2>/dev/null || true
cp -a "${NFT_CONF}" "${BACKUP_DIR}/nftables.conf.bak" 2>/dev/null || true
echo "Backup konfigurasi lama disimpan di: ${BACKUP_DIR}"

echo "=== 1. Konfigurasi SSH Hardening ==="
mkdir -p /etc/ssh/sshd_config.d
cat <<EOF > "${SSHD_DROPIN}"
# Hardening SSH untuk Daffamedia (LKS)
Port 22
PermitRootLogin prohibit-password
PasswordAuthentication yes
PermitEmptyPasswords no
MaxAuthTries 3
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
X11Forwarding no
AllowTcpForwarding yes
EOF

sshd -t
systemctl enable ssh
systemctl restart ssh

echo "=== 2. Konfigurasi Firewall nftables ==="
cat <<EOF > "${NFT_CONF}"
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
    set trusted_nets {
        type ipv4_addr
        flags interval
        elements = {
            127.0.0.0/8,
            ${SUBNET_LAN},
            ${SUBNET_CLIENT}
        }
    }

    chain input {
        type filter hook input priority 0; policy drop;

        # Izinkan loopback dan koneksi yang sudah terbentuk
        iif "lo" accept
        ct state established,related accept
        ct state invalid drop

        # Izinkan ICMP (ping/diagnostic)
        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept

        # Izinkan SSH (port 22) dari jaringan internal/klien maupun manajemen
        tcp dport 22 ct state new accept

        # Izinkan DNS (TCP/UDP 53)
        ip saddr @trusted_nets udp dport 53 accept
        ip saddr @trusted_nets tcp dport 53 accept

        # Izinkan Webmail / HTTP & HTTPS (80, 443)
        tcp dport { 80, 443 } ct state new accept

        # Izinkan Layanan Mail Server (SMTP, POP3, IMAP, Submission, SMTPS, IMAPS, POP3S)
        ip saddr @trusted_nets tcp dport { 25, 110, 143, 465, 587, 993, 995 } ct state new accept

        # Izinkan File Sharing Samba (139, 445) dari jaringan internal/klien
        ip saddr @trusted_nets tcp dport { 139, 445 } ct state new accept

        # Izinkan LDAP / LDAPS (389, 636) dari jaringan internal/klien
        ip saddr @trusted_nets tcp dport { 389, 636 } ct state new accept
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy accept;
    }
}
EOF

chmod 0644 "${NFT_CONF}"
nft -c -f "${NFT_CONF}"

systemctl enable nftables
systemctl restart nftables

echo "=== Status Layanan & Ruleset Aktif ==="
systemctl is-active ssh nftables
nft list ruleset

echo ""
echo "=== Status Layanan SSH & Firewall nftables ==="
systemctl is-active ssh nftables && systemctl is-enabled ssh nftables

echo ""
echo "=== Uji Coba Port & Aturan Firewall ==="
# 1. Uji koneksi lokal ke port 22 (SSH)
timeout 2 bash -c "</dev/tcp/127.0.0.1/22" && echo "Port 22 (SSH): OPEN" || echo "Port 22 (SSH): CLOSED"

# 2. Verifikasi set @trusted_nets dan kebijakan default chain
nft list set inet filter trusted_nets 2>/dev/null || nft list sets
echo "Ringkasan aturan aktif:"
nft -n list chain inet filter input | grep -E "policy|dport" || true
