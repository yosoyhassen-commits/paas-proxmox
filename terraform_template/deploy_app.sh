#!/bin/bash
sed -i 's|^set -euo pipefail|set -euo pipefail\nexport GIT_TERMINAL_PROMPT=0|' deploy_app.sh
set -euo pipefail
FRAMEWORK="$1"
REPO_URL="$2"
BRANCH="$3"
APP_DIR=/opt/app

rm -rf "$APP_DIR"
git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$APP_DIR"
chown -R appuser:appuser "$APP_DIR"

case "$FRAMEWORK" in
  flask|django)
    sudo -u appuser python3 -m venv "$APP_DIR/venv"
    if [ -f "$APP_DIR/requirements.txt" ]; then
      sudo -u appuser "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
    fi
    sudo -u appuser "$APP_DIR/venv/bin/pip" install gunicorn

    if [ "$FRAMEWORK" = "flask" ]; then
      if [ -f "$APP_DIR/app.py" ]; then MODULE="app:app"; else MODULE="main:app"; fi
    else
      WSGI=$(find "$APP_DIR" -maxdepth 2 -name wsgi.py | head -n1)
      MODULE="$(basename "$(dirname "$WSGI")").wsgi:application"
    fi

    cat > /etc/systemd/system/app.service << SERVICE
[Unit]
Description=Application $FRAMEWORK
After=network.target

[Service]
User=appuser
WorkingDirectory=$APP_DIR
ExecStart=$APP_DIR/venv/bin/gunicorn --bind 127.0.0.1:8000 $MODULE
Restart=always

[Install]
WantedBy=multi-user.target
SERVICE
    systemctl daemon-reload
    systemctl enable --now app.service

    cat > /etc/nginx/sites-available/app << 'NGINX'
server {
    listen 80 default_server;
    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
}
NGINX
    ;;
  static)
    cat > /etc/nginx/sites-available/app << 'NGINX'
server {
    listen 80 default_server;
    root /opt/app;
    index index.html;
    location / { try_files $uri $uri/ =404; }
}
NGINX
    ;;
  *)
    echo "Framework non géré pour l'instant : $FRAMEWORK" >&2
    exit 1
    ;;
esac

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app
nginx -t
systemctl restart nginx
echo "Application déployée"
