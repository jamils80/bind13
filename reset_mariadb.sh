systemctl stop mariadb 2>/dev/null
apt purge -y mariadb-server mariadb-client mariadb-common
rm -rf /etc/mysql /var/lib/mysql
apt install -y mariadb-server mariadb-client
systemctl enable --now mariadb
