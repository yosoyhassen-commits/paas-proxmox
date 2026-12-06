# PaaS privé sur Proxmox, Terraform et Flask

Plateforme qui déploie une application web (Django, Flask, Node.js, Laravel, site statique)
depuis un dépôt GitHub, dans un conteneur LXC ou une VM Proxmox.

## Structure
- `backend/` : API Flask et interface web (`static/index.html`)
- `terraform_template/` : template Terraform (LXC ou VM) et scripts Bash
- `deployments/` : un dossier par déploiement (non versionné)

## Configuration
Les secrets sont dans `/etc/paas/paas.env` (hors dépôt) :
PROXMOX_VE_API_TOKEN, PAAS_USER, PAAS_PASSWORD

## Lancement
systemctl enable --now paas.service
