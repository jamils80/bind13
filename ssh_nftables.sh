#!/bin/bash
# ssh_nftables.sh (Absen = 2)
set -e

X=2
SUBNET_LAN="10.${X}.20.0/24"
SUBNET_CLIENT="172.16.${X}.0/24"

apt update
DEBIAN_FRONTEND=noninteractive apt install -y openssh-server nftables

mkdir -p /etc/ssh/sshd_config.d
cat <<EOF > /etc/ssh/sshd_config.d/99-daffamedia-hardening.conf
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
systemctl enable --now ssh
systemctl restart ssh

cat <<EOF > /etc/nftables.conf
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
        iif "lo" accept
        ct state established,related accept
        ct state invalid drop
        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept
        tcp dport 22 ct state new accept
        ip saddr @trusted_nets udp dport 53 accept
        ip saddr @trusted_nets tcp dport 53 accept
        tcp dport { 80, 443 } ct state new accept
        ip saddr @trusted_nets tcp dport { 25, 110, 143, 465, 587, 993, 995 } ct state new accept
        ip saddr @trusted_nets tcp dport { 139, 445 } ct state new accept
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

chmod 0644 /etc/nftables.conf
nft -c -f /etc/nftables.conf
systemctl enable --now nftables
systemctl restart nftables
echo "[OK] SSH & nftables aktif."

echo ""
echo "========================================================="
echo "[OK] Konfigurasi SSH Hardening & nftables selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA AKHIR (CEK 12 LAYANAN):"
echo "  systemctl is-active named slapd nslcd opendkim postfix dovecot mariadb php8.4-fpm nginx smbd ssh nftables"
echo "  nft list ruleset"
echo "  ss -tulpn"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  buka Port ssh --> nano /etc/ssh/sshd_config"
echo "  sshd -t"
echo "  nft -c -f /etc/nftables.conf"
echo "  journalctl -u ssh -u nftables -n 25 --no-pager"
echo ""
echo ">>> TAHAP BERIKUTNYA (UJI COBA DARI WINDOWS HOST):"
echo "  1. Pastikan IP klien Windows Host diset ke 172.16.2.100/24 (DNS: 10.2.20.10)"
echo "  2. Uji ping, nslookup, https://webmail.daffamedia.id, Samba, & SSH"
echo "  3. curl -sL s.id/daftar-perintah | less"
echo "  4. curl -sL s.id/uji_layanan | less 
echo "========================================================="
