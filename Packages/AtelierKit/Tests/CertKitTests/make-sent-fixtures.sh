#!/bin/sh
# Regenerates the .p12 fixtures laid out as BariStore sends its certificate
# (#82): the certificate not encrypted, the key under PBES2 with
# PBKDF2-HMAC-SHA256 and AES-256-CBC, a SHA-256 MAC, 2,048 iterations, and a
# password of 10 letters and digits. Nothing here is a real Apple
# certificate. make-fixtures.sh's fixtures stay as they are.
#
# Regenerating changes every key, serial and date, so SentCertificateTests'
# expected values must be updated from this script's output afterwards.
set -eu
cd "$(dirname "$0")"
out=Fixtures
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
	-subj "/UID=A1B2C3D4E5/CN=Apple Development: alex.test@icloud.com (B2C3D4E5F6)/OU=A1B2C3D4E5/O=Alex Test/C=US" \
	-keyout "$work/sent.key" -out "$work/sent.pem" 2>/dev/null
# BariStore's, as `sign/p12.py` writes it.
openssl pkcs12 -export -inkey "$work/sent.key" -in "$work/sent.pem" -name BariStore \
	-certpbe NONE -keypbe AES-256-CBC -macalg sha256 -iter 2048 \
	-passout pass:k7m2pq9xtc -out "$out/baristore.p12"
# The key on its own, PKCS#8 DER, for the tests that can't decrypt it:
# CommonCrypto is only on Apple's platforms.
openssl pkcs8 -topk8 -nocrypt -in "$work/sent.key" -outform DER -out "$out/baristore-key.der"
chmod 644 "$out/baristore.p12" "$out/baristore-key.der"

openssl x509 -in "$work/sent.pem" -noout -serial -enddate -subject
