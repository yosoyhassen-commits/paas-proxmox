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

locals {
  is_vm    = var.machine_type == "vm"
  ssh_user = local.is_vm ? "ubuntu" : "root"
  sudo     = local.is_vm ? "sudo " : ""
}

# ---------------- Conteneur LXC ----------------
resource "proxmox_virtual_environment_container" "lxc" {
  count        = local.is_vm ? 0 : 1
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

# ---------------- Machine virtuelle ----------------
resource "proxmox_virtual_environment_vm" "vm" {
  count       = local.is_vm ? 1 : 0
  name        = var.hostname
  node_name   = var.node_name
  description = "Déployé par la plateforme PaaS"
  started     = true

  clone {
    vm_id        = var.vm_template_id
    datastore_id = var.datastore
  }

  agent {
    enabled = false
  }

  cpu {
    cores = var.cores
  }

  memory {
    dedicated = max(var.memory, 1024)
  }

  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = max(var.disk_size, 8)
  }

  network_device {
    bridge = "vmbr0"
  }

  initialization {
    datastore_id = var.datastore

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
      username = "ubuntu"
      keys     = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
    }
  }
}

# ---------------- Installation et déploiement ----------------
resource "terraform_data" "provision" {
  depends_on = [
    proxmox_virtual_environment_container.lxc,
    proxmox_virtual_environment_vm.vm,
  ]

  connection {
    type        = "ssh"
    host        = var.ip_address
    user        = local.ssh_user
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "6m"
  }

  provisioner "file" {
    source      = "${path.module}/install_framework.sh"
    destination = "/tmp/install_framework.sh"
  }

  provisioner "file" {
    source      = "${path.module}/deploy_app.sh"
    destination = "/tmp/deploy_app.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "${local.is_vm ? "sudo cloud-init status --wait || true" : "true"}",
      "${local.sudo}bash /tmp/install_framework.sh '${var.framework}'",
      "${local.sudo}bash /tmp/deploy_app.sh '${var.framework}' '${var.repo_url}' '${var.branch}'",
    ]
  }
}
