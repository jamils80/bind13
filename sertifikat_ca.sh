#!/bin/bash
set -e

CA_DIR="/etc/ssl/daffamedia-ca"

apt update && apt install -y openssl ca-certificates
echo "=== Setup Root CA & Sertifikat TLS Daffamedia ==="
read -p "Masukkan nomor absen / peserta (X) [kosongkan jika tidak perlu IP di SAN]: " ABSEN

mkdir -p "${CA_DIR}"
chmod 700 "${CA_DIR}"
cd "${CA_DIR}"

# 2. Buat Private Key dan Sertifikat Root CA (berlaku 10 tahun)
openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=Daffamedia Root CA" \
  -out ca.crt

# 3. Buat Private Key & CSR untuk Server
openssl genrsa -out srv.key 2048
openssl req -new -key srv.key \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=srv.daffamedia.id" \
  -out srv.csr

# 4. Buat file ekstensi SAN (Subject Alternative Name)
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
fi

# 5. Tandatangani CSR Server menggunakan Root CA
openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out srv.crt -days 825 -sha256 -extfile san.ext

# 6. Pasang Root CA ke sistem Debian 13
cp ca.crt /usr/local/share/ca-certificates/daffamedia-ca.crt
update-ca-certificates

# 7. Atur hak akses agar aman namun bisa dibaca service
chmod 640 /etc/ssl/daffamedia-ca/srv.key
chown root:ssl-cert /etc/ssl/daffamedia-ca/srv.key

echo "Selesai. File sertifikat tersedia di ${CA_DIR}."

# ==========================================
# VERIFIKASI OTOMATIS SERTIFIKAT & ROOT CA
# ==========================================
echo ""
echo "=== Memulai Verifikasi Otomatis ==="

# 1. Perbarui trust store sistem (bersihkan symlink lama yang rusak jika ada)
update-ca-certificates --fresh

# 2. Cek kecocokan Modulus Sertifikat Server & Kunci Privat
CERT_MD5=$(openssl x509 -noout -modulus -in /etc/ssl/certs/srv.crt | openssl md5)
KEY_MD5=$(openssl rsa -noout -modulus -in /etc/ssl/private/srv.key | openssl md5)

if [ "$CERT_MD5" == "$KEY_MD5" ]; then
    echo "[OK] Kunci privat dan sertifikat server COCOK."
else
    echo "[ERROR] Kunci privat dan sertifikat TIDAK COCOK!"
    exit 1
fi

# 3. Verifikasi Rantai Kepercayaan Root CA di Sistem
if openssl verify /etc/ssl/certs/srv.crt | grep -q "OK"; then
    echo "[OK] Rantai kepercayaan Root CA tervalidasi oleh sistem."
else
    echo "[ERROR] Root CA belum dikenali sistem!"
    exit 1
fi

# 4. Tampilkan Ringkasan Subject & SAN untuk Pengecekan Cepat
echo "=== Detail Sertifikat ==="
openssl x509 -in /etc/ssl/certs/srv.crt -noout -subject -issuer -ext subjectAltName
