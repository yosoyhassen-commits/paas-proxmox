#!/bin/bash
set -euo pipefail
export GIT_TERMINAL_PROMPT=0
FRAMEWORK="$1"
REPO_URL="$2"
BRANCH="$3"
APP_DIR=/opt/app
AS_APP="sudo -u appuser -H"

rm -rf "$APP_DIR"
git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$APP_DIR"
chown -R appuser:appuser "$APP_DIR"

write_service() {  # $1 = description, $2 = ExecStart, $3 = lignes Environment (optionnel)
cat > /etc/systemd/system/app.service << SERVICE
[Unit]
Description=$1
After=network.target

[Service]
User=appuser
WorkingDirectory=$APP_DIR
${3:-}
ExecStart=$2
Restart=always

[Install]
WantedBy=multi-user.target
SERVICE
systemctl daemon-reload
systemctl enable app.service
systemctl restart app.service
}

nginx_proxy() {  # proxy vers 127.0.0.1:$1
cat > /etc/nginx/sites-available/app << NGINX
server {
    listen 80 default_server;
    location / {
        proxy_pass http://127.0.0.1:$1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
}
NGINX
}

case "$FRAMEWORK" in
  flask|django)
    $AS_APP python3 -m venv "$APP_DIR/venv"
    if [ -f "$APP_DIR/requirements.txt" ]; then
      $AS_APP "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
    fi
    $AS_APP "$APP_DIR/venv/bin/pip" install gunicorn

    if [ "$FRAMEWORK" = "flask" ]; then
      if [ -f "$APP_DIR/app.py" ]; then MODULE="app:app"; else MODULE="main:app"; fi
    else
      WSGI=$(find "$APP_DIR" -maxdepth 2 -name wsgi.py | head -n1)
      MODULE="$(basename "$(dirname "$WSGI")").wsgi:application"
    fi
    write_service "Application $FRAMEWORK" "$APP_DIR/venv/bin/gunicorn --bind 127.0.0.1:8000 $MODULE"
    nginx_proxy 8000
    ;;

  nodejs)
    $AS_APP npm install --prefix "$APP_DIR" --omit=dev
    write_service "Application Node.js" "/usr/bin/npm start" "Environment=PORT=3000
Environment=NODE_ENV=production"
    nginx_proxy 3000
    ;;

  laravel)
    $AS_APP composer install --no-dev --optimize-autoloader --no-interaction --working-dir="$APP_DIR"
    cd "$APP_DIR"
    [ -f .env ] || cp .env.example .env
    sed -i 's|^DB_CONNECTION=.*|DB_CONNECTION=sqlite|' .env
    sed -i '/^DB_HOST=/d;/^DB_PORT=/d;/^DB_DATABASE=/d;/^DB_USERNAME=/d;/^DB_PASSWORD=/d' .env
    mkdir -p database && touch database/database.sqlite
    chown -R appuser:appuser "$APP_DIR"
    $AS_APP php artisan key:generate --force
    $AS_APP php artisan migrate --force || true
    chown -R appuser:www-data storage bootstrap/cache database
    chmod -R 775 storage bootstrap/cache database

    SOCK=$(ls /run/php/php*-fpm.sock | head -n1)
    cat > /etc/nginx/sites-available/app << NGINX
server {
    listen 80 default_server;
    root $APP_DIR/public;
    index index.php;
    location / { try_files \$uri \$uri/ /index.php?\$query_string; }
    location ~ \.php\$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:$SOCK;
    }
}
NGINX
    ;;

  static)
    chmod -R a+rX "$APP_DIR"
    cat > /etc/nginx/sites-available/app << NGINX
server {
    listen 80 default_server;
    root $APP_DIR;
    index index.html;
    location / { try_files \$uri \$uri/ =404; }
}
NGINX
    ;;

  *)
    echo "Framework inconnu : $FRAMEWORK" >&2
    exit 1
    ;;
esac

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app
nginx -t
systemctl restart nginx
echo "Application déployée"
