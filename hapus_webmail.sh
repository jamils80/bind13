export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin
systemctl stop nginx mariadb php*-fpm apache2 2>/dev/null || true
DEBIAN_FRONTEND=noninteractive apt purge -y \
    roundcube roundcube-core roundcube-mysql nginx nginx-common \
    mariadb-server mariadb-client php* apache2*
apt autoremove --purge -y
rm -rf /etc/roundcube /usr/share/roundcube /var/lib/roundcube /var/log/roundcube \
       /etc/nginx /var/log/nginx /var/www/html \
       /etc/mysql /var/lib/mysql /etc/dbconfig-common/roundcube.conf
