#!/bin/bash
set -e

# Pastikan PATH menyertakan sbin agar update-ca-certificates selalu ditemukan
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

CA_DIR="/etc/ssl/daffamedia-ca"

apt update && apt install -y openssl ca-certificates
echo "=== Setup Root CA & Sertifikat TLS Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X) [kosongkan jika tidak perlu IP di SAN]: " ABSEN

mkdir -p "${CA_DIR}"
cd "${CA_DIR}"

# 1. Buat Private Key dan Sertifikat Root CA (berlaku 10 tahun)
openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=Daffamedia Root CA" \
  -out ca.crt

# 2. Buat Private Key & CSR untuk Server
openssl genrsa -out srv.key 2048
openssl req -new -key srv.key \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=srv.daffamedia.id" \
  -out srv.csr

# 3. Buat file ekstensi SAN (Subject Alternative Name)
cat <<EOF > san.ext
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage = digitalSignature, nonRepudiation, keyEncipherment, dataEncipherment
subjectAltName = @alt_names

[alt_names]
DNS.1 = srv.daffamedia.id
DNS.2 = daffamedia.id
DNS.3 = mail.daffamedia.id
DNS.4 = webmail.daffamedia.id
DNS.5 = ldap.daffamedia.id
EOF

if [[ -n "$ABSEN" ]]; then
    if ! [[ "$ABSEN" =~ ^[0-9]+$ ]]; then
        echo "Error: Nomor absen harus berupa angka."
        exit 1
    fi
    echo "IP.1 = 10.${ABSEN}.20.10" >> san.ext
    echo "IP.2 = 172.16.${ABSEN}.1" >> san.ext
fi

# 4. Tandatangani CSR Server menggunakan Root CA
openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out srv.crt -days 825 -sha256 -extfile san.ext

# 5. Pasang Root CA ke sistem Debian 13 & salin sertifikat ke jalur standar
cp -f ca.crt /usr/local/share/ca-certificates/daffamedia-ca.crt
cp -f srv.crt /etc/ssl/certs/srv.crt
cp -f srv.key /etc/ssl/private/srv.key
/usr/sbin/update-ca-certificates --fresh

# 6. Atur hak akses direktori & kunci agar aman namun dapat dibaca oleh grup ssl-cert
chown -R root:ssl-cert "${CA_DIR}"
chmod 750 "${CA_DIR}"
chmod 644 "${CA_DIR}/ca.crt" "${CA_DIR}/srv.crt" /etc/ssl/certs/srv.crt
chmod 640 "${CA_DIR}/srv.key" /etc/ssl/private/srv.key
chown root:ssl-cert /etc/ssl/private/srv.key

echo "Selesai. File sertifikat tersedia di ${CA_DIR} serta /etc/ssl/certs/ & /etc/ssl/private/."

# ==========================================
# VERIFIKASI OTOMATIS SERTIFIKAT & ROOT CA
# ==========================================
echo ""
echo "=== Memulai Verifikasi Otomatis ==="

CERT_MD5=$(openssl x509 -noout -modulus -in "${CA_DIR}/srv.crt" | openssl md5)
KEY_MD5=$(openssl rsa -noout -modulus -in "${CA_DIR}/srv.key" | openssl md5)

if [ "$CERT_MD5" == "$KEY_MD5" ]; then
    echo "[OK] Kunci privat dan sertifikat server COCOK."
else
    echo "[ERROR] Kunci privat dan sertifikat TIDAK COCOK!"
    exit 1
fi

if openssl verify "${CA_DIR}/srv.crt" | grep -q "OK"; then
    echo "[OK] Rantai kepercayaan Root CA tervalidasi oleh sistem."
else
    echo "[ERROR] Root CA belum dikenali sistem!"
    exit 1
fi

echo "=== Detail Sertifikat ==="
openssl x509 -in "${CA_DIR}/srv.crt" -noout -subject -issuer -ext subjectAltName
