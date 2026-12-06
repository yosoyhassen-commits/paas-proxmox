variable "proxmox_endpoint" {
  type    = string
  default = "https://192.168.185.10:8006/"
}
variable "node_name" {
  type    = string
  default = "pve"
}
variable "hostname" { type = string }
variable "ip_address" { type = string }
variable "gateway" {
  type    = string
  default = "192.168.185.2"
}
variable "dns" {
  type    = string
  default = "8.8.8.8"
}
variable "cores" {
  type    = number
  default = 1
}
variable "memory" {
  type    = number
  default = 512
}
variable "disk_size" {
  type    = number
  default = 4
}
variable "datastore" {
  type    = string
  default = "local-lvm"
}
variable "template_file_id" {
  type    = string
  default = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}
variable "ssh_public_key_path" {
  type    = string
  default = "~/.ssh/paas_key.pub"
}
variable "ssh_private_key_path" {
  type    = string
  default = "~/.ssh/paas_key"
}

variable "framework" {
  type = string
  validation {
    condition     = contains(["django", "flask", "nodejs", "laravel", "static"], var.framework)
    error_message = "Framework non supporté."
  }
}
variable "repo_url" {
  type = string
  validation {
    condition     = can(regex("^https://github\\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$", var.repo_url))
    error_message = "Seules les URL de la forme https://github.com/utilisateur/projet sont acceptées."
  }
}
variable "branch" {
  type    = string
  default = "main"
  validation {
    condition     = can(regex("^[A-Za-z0-9._/-]+$", var.branch))
    error_message = "Nom de branche invalide."
  }
}

variable "machine_type" {
  type    = string
  default = "lxc"
  validation {
    condition     = contains(["lxc", "vm"], var.machine_type)
    error_message = "Type de machine non supporté (lxc ou vm)."
  }
}
variable "vm_template_id" {
  type    = number
  default = 9000
}
