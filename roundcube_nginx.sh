#!/bin/bash
set -e

export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

WEBMAIL_HOST="webmail.daffamedia.id"
MAIL_HOST="mail.daffamedia.id"
SSL_DIR="/etc/ssl/daffamedia-ca"
DB_NAME="roundcube_db"
DB_USER="roundcube_user"

echo "=== Setup Webmail Roundcube (Nginx + PHP-FPM) - Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X): " X
read -p "Masukkan password database untuk user '${DB_USER}': " DB_PASS

if ! [[ "$X" =~ ^[0-9]+$ ]]; then
    echo "Error: Nomor absen harus berupa angka positif."
    exit 1
fi

if [[ -z "$DB_PASS" ]]; then
    echo "Error: Password database tidak boleh kosong."
    exit 1
fi

IP_SRV="10.${X}.20.10"

echo "Menyiapkan konfigurasi awal paket webmail & database..."
apt update
cat <<EOF | debconf-set-selections
roundcube-core roundcube/dbconfig-install boolean false
roundcube-core roundcube/database-type select mysql
roundcube-core roundcube/reconfigure-webserver multiselect none
EOF

DEBIAN_FRONTEND=noninteractive apt install -y \
    curl nginx mariadb-server php-fpm php-cli php-mysql php-intl php-mbstring \
    php-xml php-curl php-zip php-gd php-json php-gmp roundcube roundcube-mysql

# Pastikan Apache2 tidak aktif jika ikut terpasang sebagai dependensi paket
if systemctl list-unit-files | grep -q "^apache2.service"; then
    systemctl stop apache2 2>/dev/null || true
    systemctl disable apache2 2>/dev/null || true
fi

systemctl start mariadb
systemctl enable mariadb

echo "Mengonfigurasi database dan user Roundcube di MariaDB..."
mysql -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
mysql -e "ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
mysql -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';"
mysql -e "FLUSH PRIVILEGES;"

# Inisialisasi skema tabel Roundcube jika belum ada
TABLE_COUNT=$(mysql -N -s -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
if [[ "$TABLE_COUNT" -eq 0 ]]; then
    for schema_path in /usr/share/roundcube/SQL/mysql.initial.sql /usr/share/dbconfig-common/data/roundcube/install/mysql; do
        if [[ -f "$schema_path" ]]; then
            mysql "${DB_NAME}" < "$schema_path"
            break
        fi
    done
fi

DES_KEY=$(openssl rand -base64 24)

echo "Menulis konfigurasi Roundcube (/etc/roundcube/config.inc.php)..."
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
\$config['username_domain'] = 'daffamedia.id';
\$config['mail_domain'] = 'daffamedia.id';
\$config['plugins'] = array('archive', 'zipdownload');
\$config['skin'] = 'elastic';
EOF

chown root:www-data /etc/roundcube/config.inc.php
chmod 640 /etc/roundcube/config.inc.php

# Deteksi socket PHP-FPM yang tersedia
PHP_SOCK=$(find /run/php/ -name "php*-fpm.sock" 2>/dev/null | head -n 1)
if [[ -z "$PHP_SOCK" ]]; then
    echo "Error: Socket PHP-FPM tidak ditemukan di /run/php/."
    exit 1
fi

CRT_FILE="${SSL_DIR}/srv.crt"
KEY_FILE="${SSL_DIR}/srv.key"

echo "Mengonfigurasi Nginx untuk ${WEBMAIL_HOST}..."
if [[ -f "${CRT_FILE}" && -f "${KEY_FILE}" ]]; then
    cat <<EOF > /etc/nginx/sites-available/roundcube
server {
    listen 80;
    listen ${IP_SRV}:80;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    listen ${IP_SRV}:443 ssl;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    ssl_certificate ${CRT_FILE};
    ssl_certificate_key ${KEY_FILE};

    root /usr/share/roundcube;
    index index.php;

    client_max_body_size 25M;

    access_log /var/log/nginx/roundcube_access.log;
    error_log /var/log/nginx/roundcube_error.log;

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
else
    cat <<EOF > /etc/nginx/sites-available/roundcube
server {
    listen 80;
    listen ${IP_SRV}:80;
    server_name ${WEBMAIL_HOST} ${IP_SRV};

    root /usr/share/roundcube;
    index index.php;

    client_max_body_size 25M;

    access_log /var/log/nginx/roundcube_access.log;
    error_log /var/log/nginx/roundcube_error.log;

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
fi

ln -sf /etc/nginx/sites-available/roundcube /etc/nginx/sites-enabled/roundcube
rm -f /etc/nginx/sites-enabled/default

echo "Memvalidasi konfigurasi Nginx dan me-restart layanan..."
nginx -t

PHP_SVC=$(basename "${PHP_SOCK}" .sock)
systemctl restart "${PHP_SVC}" || true
systemctl enable "${PHP_SVC}" || true
systemctl restart nginx
systemctl enable nginx

echo ""
echo "=== Status Layanan ==="
systemctl is-active mariadb nginx "${PHP_SVC}" || true
echo "Webmail siap diakses di: https://${WEBMAIL_HOST} (atau http://${WEBMAIL_HOST})"

echo ""
echo "=== Uji Coba HTTP/HTTPS Roundcube ==="
curl -k -s -L -o /dev/null -w "HTTP Status: %{http_code}\n" "https://127.0.0.1/" -H "Host: ${WEBMAIL_HOST}"
