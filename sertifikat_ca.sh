#!/bin/bash
set -e
export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin

CA_DIR="/etc/ssl/daffamedia-ca"
ABSEN=2

apt update && apt install -y openssl ca-certificates
echo "=== Setup Root CA & Sertifikat TLS Daffamedia (Absen = ${ABSEN}) ==="

mkdir -p "${CA_DIR}"
cd "${CA_DIR}"

openssl genrsa -out ca.key 4096
openssl req -x509 -new -nodes -key ca.key -sha256 -days 3650 \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=Daffamedia Root CA" \
  -out ca.crt

openssl genrsa -out srv.key 2048
openssl req -new -key srv.key \
  -subj "/C=ID/ST=JawaTimur/L=Surabaya/O=Daffamedia/CN=srv.daffamedia.id" \
  -out srv.csr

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
IP.1 = 10.${ABSEN}.20.10
IP.2 = 172.16.${ABSEN}.1
EOF

openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out srv.crt -days 825 -sha256 -extfile san.ext

cp -f ca.crt /usr/local/share/ca-certificates/daffamedia-ca.crt
cp -f srv.crt /etc/ssl/certs/srv.crt
cp -f srv.key /etc/ssl/private/srv.key
/usr/sbin/update-ca-certificates --fresh

chown -R root:ssl-cert "${CA_DIR}"
chmod 750 "${CA_DIR}"
chmod 644 "${CA_DIR}/ca.crt" "${CA_DIR}/srv.crt" /etc/ssl/certs/srv.crt
chmod 640 "${CA_DIR}/srv.key" /etc/ssl/private/srv.key
chown root:ssl-cert /etc/ssl/private/srv.key

openssl verify "${CA_DIR}/srv.crt"
echo "[OK] Sertifikat CA & Server selesai dibuat."

echo ""
echo "========================================================="
echo "[OK] Pembuatan Root CA & Sertifikat TLS selesai."
echo "========================================================="
echo ">>> PERINTAH UJI COBA:"
echo "  ls -l /etc/ssl/daffamedia-ca/"
echo "  openssl verify -CAfile /etc/ssl/daffamedia-ca/ca.crt /etc/ssl/daffamedia-ca/srv.crt"
echo "  openssl x509 -in /etc/ssl/daffamedia-ca/srv.crt -noout -text | grep -A 2 'Subject Alternative Name'"
echo ""
echo ">>> JIKA ADA ERROR (DIAGNOSTIK):"
echo "  cat /etc/ssl/daffamedia-ca/san.cnf"
echo "  update-ca-certificates --fresh"
echo "  openssl x509 -in /etc/ssl/daffamedia-ca/srv.crt -noout -dates"
echo ""
echo ">>> PERINTAH EKSEKUSI SCRIPT BERIKUTNYA:"
echo "  sudo wget -O /etc/dns_bind9.sh s.id/dns_bind9"
echo "  chmod +x /etc/dns_bind9.sh && /etc/dns_bind9.sh"
echo "========================================================="
