terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = ">= 0.70.0"
    }
  }
}

# Le token est lu depuis la variable d'environnement PROXMOX_VE_API_TOKEN
provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = true # certificat auto-signé du labo
}

resource "proxmox_virtual_environment_container" "lxc" {
  node_name    = var.node_name
  description  = "Déployé par la plateforme PaaS"
  unprivileged = true
  started      = true

  features {
    nesting = true
  }

  cpu {
    cores = var.cores
  }

  memory {
    dedicated = var.memory
  }

  disk {
    datastore_id = var.datastore
    size         = var.disk_size
  }

  operating_system {
    template_file_id = var.template_file_id
    type             = "ubuntu"
  }

  network_interface {
    name   = "eth0"
    bridge = "vmbr0"
  }

  initialization {
    hostname = var.hostname

    dns {
      servers = [var.dns]
    }

    ip_config {
      ipv4 {
        address = "${var.ip_address}/24"
        gateway = var.gateway
      }
    }

    user_account {
      keys = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
    }
  }
}

resource "terraform_data" "provision" {
  depends_on = [proxmox_virtual_environment_container.lxc]

  connection {
    type        = "ssh"
    host        = var.ip_address
    user        = "root"
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "3m"
  }

  provisioner "file" {
    source      = "${path.module}/install_framework.sh"
    destination = "/root/install_framework.sh"
  }

  provisioner "file" {
    source      = "${path.module}/deploy_app.sh"
    destination = "/root/deploy_app.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "bash /root/install_framework.sh '${var.framework}'",
      "bash /root/deploy_app.sh '${var.framework}' '${var.repo_url}' '${var.branch}'",
    ]
  }
}
