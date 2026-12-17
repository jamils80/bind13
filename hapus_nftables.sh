export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
nft flush ruleset
systemctl stop nftables 2>/dev/null || true
systemctl disable nftables 2>/dev/null || true
