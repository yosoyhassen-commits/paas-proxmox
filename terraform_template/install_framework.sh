#!/bin/bash
set -euo pipefail
FRAMEWORK="$1"
export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y nginx git curl ca-certificates

case "$FRAMEWORK" in
  django|flask)
    apt-get install -y python3 python3-pip python3-venv
    ;;
  nodejs)
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y nodejs
    ;;
  laravel)
    apt-get install -y php-fpm php-mbstring php-xml php-curl php-zip php-sqlite3 unzip
    curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer
    ;;
  static)
    ;;
  *)
    echo "Framework inconnu : $FRAMEWORK" >&2
    exit 1
    ;;
esac

id -u appuser >/dev/null 2>&1 || useradd -m -s /bin/bash appuser
echo "Installation terminée pour $FRAMEWORK"
