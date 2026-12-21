#!/bin/bash
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

X=2
DB_PASS="user"
WEBMAIL_HOST="webmail.daffamedia.id"
SSL_DIR="/etc/ssl/daffamedia-ca"
DB_NAME="roundcube_db"
DB_USER="roundcube_user"
IP_SRV="10.${X}.20.10"

echo "=== Setup Webmail Roundcube (Absen = ${X}) ==="
apt update
cat <<EOF | debconf-set-selections
roundcube-core roundcube/dbconfig-install boolean false
roundcube-core roundcube/database-type select mysql
roundcube-core roundcube/reconfigure-webserver multiselect none
EOF

DEBIAN_FRONTEND=noninteractive apt install -y \
    curl nginx mariadb-server php-fpm php-cli php-mysql php-intl php-mbstring \
    php-xml php-curl php-zip php-gd php-json php-gmp roundcube roundcube-mysql

systemctl stop apache2 2>/dev/null || true
systemctl disable apache2 2>/dev/null || true
systemctl enable --now mariadb

mysql -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
mysql -e "ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
mysql -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';"
mysql -e "FLUSH PRIVILEGES;"

TABLE_COUNT=$(mysql -N -s -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
if [[ "$TABLE_COUNT" -eq 0 ]]; then
    for schema_path in /usr/share/roundcube/SQL/mysql.initial.sql /usr/share/dbconfig-common/data/roundcube/install/mysql; do
        [[ -f "$schema_path" ]] && mysql "${DB_NAME}" < "$schema_path" && break
    done
fi

# Hapus jejak user1 lama dari Roundcube
mysql -e "DELETE FROM \`${DB_NAME}\`.users WHERE username='user1' OR username LIKE 'user1@%';" 2>/dev/null || true

DES_KEY=$(openssl rand -base64 24)

# PERBAIKAN: username_domain dikosongkan agar login 'user' langsung cocok di Dovecot
cat <<EOF > /etc/roundcube/config.inc.php
<?php
\$config = array();
\$config['db_dsnw'] = 'mysqli://${DB_USER}:${DB_PASS}@localhost/${DB_NAME}';
\$config['imap_host'] = 'localhost:143';
\$config['smtp_host'] = 'localhost:25';
\$config['smtp_user'] = '';
\$config['smtp_pass'] = '';
\$config['support_url'] = '';
\$config['product_name'] = 'Daffamedia Webmail';
\$config['des_key'] = '${DES_KEY}';
\$config['username_domain'] = '';
\$config['mail_domain'] = 'daffamedia.id';
\$config['plugins'] = array('archive', 'zipdownload');
\$config['skin'] = 'elastic';
EOF

chown root:www-data /etc/roundcube/config.inc.php
chmod 640 /etc/roundcube/config.inc.php

PHP_SOCK=$(find /run/php/ -name "php*-fpm.sock" 2>/dev/null | head -n 1)
CRT_FILE="${SSL_DIR}/srv.crt"
KEY_FILE="${SSL_DIR}/srv.key"

cat <<EOF > /etc/nginx/sites-available/roundcube
server {
    listen 80;
    server_name ${WEBMAIL_HOST} ${IP_SRV};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    ssl_certificate ${CRT_FILE};
    ssl_certificate_key ${KEY_FILE};

    root /usr/share/roundcube;
    index index.php;
    client_max_body_size 25M;

    location / {
        try_files \$uri \$uri/ /index.php?\$args;
    }

    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ~ /\.(ht|svn|git) {
        deny all;
    }
}
EOF

ln -sf /etc/nginx/sites-available/roundcube /etc/nginx/sites-enabled/roundcube
rm -f /etc/nginx/sites-enabled/default

nginx -t
PHP_SVC=$(basename "${PHP_SOCK}" .sock)
systemctl enable --now "${PHP_SVC}" nginx
systemctl restart "${PHP_SVC}" nginx

curl -k -s -L -o /dev/null -w "HTTP Status: %{http_code}\n" "https://127.0.0.1/" -H "Host: ${WEBMAIL_HOST}"

echo ""
echo "========================================================="
echo "[OK] Konfigurasi Roundcube, Nginx, PHP-FPM & MariaDB selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  systemctl is-active mariadb php8.4-fpm nginx"
echo "  curl -Ik https://webmail.daffamedia.id | head -n 10"
echo "  mysql -e 'SHOW DATABASES;' | grep roundcube"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  nginx -t"
echo "  tail -n 25 /var/log/nginx/error.log"
echo "  tail -n 25 /var/log/roundcube/errors.log"
echo "  journalctl -u php8.4-fpm -u mariadb -n 20 --no-pager"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/samba.sh s.id/sam_ba"
echo "  chmod +x /etc/samba.sh && /etc/samba.sh"
echo "========================================================="
