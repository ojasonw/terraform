# infra/live/proxmox/main.tf

locals {
  lxc_templates = {
    ubuntu_2404 = {
      file_id = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
      os_type = "ubuntu"
    }
    debian_12 = {
      file_id = "local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst"
      os_type = "debian"
    }
  }

  images = {
    ubuntu_2204 = {
      type    = "cloud-image"
      file_id = "isos:iso/jammy-server-cloudimg-amd64.img"
    }

    ubuntu_2404 = {
      type    = "cloud-image"
      file_id = "isos:iso/noble-server-cloudimg-amd64.img"
    }

    windows_server_eval = {
      type          = "iso"
      iso_id        = "isos:iso/17763.3650.221105-1748.rs5_release_svc_refresh_SERVER_EVAL_x64FRE_en-us.iso"
      virtio_iso_id = "isos:iso/virtio-win.iso"
    }
  }

  containers = {
    ci-proxy = {
      hostname     = "ci-proxy"
      node         = "homelab-b"
      template     = "ubuntu_2404"
      cpu_cores    = 1
      mem_mb       = 512
      disk_size_gb = 8
      ipv4_address = "dhcp" # runner do CI: só precisa de saída, IP via DHCP
      ipv4_gateway = "192.168.1.99"
      tags         = ["terraform", "managed", "ci", "proxy"]
    }

    pihole = {
      hostname     = "pihole"
      template     = "ubuntu_2404"
      node         = "homelab-a"
      cpu_cores    = 1
      mem_mb       = 512
      disk_size_gb = 8
      ipv4_address = "192.168.1.100/24"
      ipv4_gateway = "192.168.1.99"
      tags         = ["terraform", "managed", "dns", "pihole"]
    }

    # VPN: restaurar /etc/wireguard do backup depois de criar (ver docs/inventario-homelab.md)
    wireguard-network = {
      hostname     = "wireguard-network"
      template     = "debian_12"
      node         = "homelab-a"
      vm_id        = 100
      cpu_cores    = 2
      mem_mb       = 1024
      disk_size_gb = 8
      ipv4_address = "192.168.1.101/24" # fixo: roteador encaminha 51820/udp pra cá
      ipv4_gateway = "192.168.1.99"
      firewall     = true
      tags         = ["terraform", "managed", "vpn", "wireguard"]
    }

  }

  vms = {
    monitoring = {
      name            = "monitoring"
      os              = "ubuntu_2404"
      auth_mode       = "ssh_key"
      node            = "homelab-b"
      ipv4_address    = "192.168.1.201/24"
      ipv4_gateway    = "192.168.1.99"
      cpu_cores       = 2
      mem_mb          = 5120 # com 3 GB a VM entrava em thrashing (CoreDNS/ArgoCD caindo por liveness)
      mem_floating_mb = 0    # sem balloon: homelab-b (7,6 GB) não tem folga pra inflar/desinflar
      disk_size_gb    = 60
    }

    # dev está DESLIGADA (qm shutdown) desde 2026-12-14: llm-executor ocupa o lugar dela no
    # homelab-a. As duas juntas (8 GB + 8 GB) não cabem no host (15,5 GB).
    dev = {
      name         = "dev"
      os           = "ubuntu_2404"
      node         = "homelab-a"
      auth_mode    = "ssh_key"
      ipv4_address = "192.168.1.202/24"
      ipv4_gateway = "192.168.1.99"
      cpu_type     = "host"
      cpu_cores    = 4
      mem_mb       = 8192
      disk_size_gb = 100
    }

    llm-executor = {
      name         = "llm-executor"
      os           = "ubuntu_2404"
      node         = "homelab-a"
      auth_mode    = "ssh_key"
      ipv4_address = "192.168.1.205/24"
      ipv4_gateway = "192.168.1.99"
      cpu_type     = "host"
      cpu_cores    = 4 # máximo do host (i5-7500T, 4 threads): o Proxmox recusa ligar VM com mais vCPU
      mem_mb       = 8192
      disk_size_gb = 100
    }

    # homolog está DESLIGADA (qm shutdown) desde 2026-12-14 pra sobrar RAM pra monitoring.
    # monitoring (5 GB) + homolog (3 GB) não cabem juntas no homelab-b: não religar sem
    # antes reduzir a monitoring ou mover uma das duas pro homelab-a.
    homolog = {
      name            = "homolog"
      os              = "ubuntu_2404"
      auth_mode       = "ssh_key"
      node            = "homelab-b"
      ipv4_address    = "192.168.1.203/24"
      ipv4_gateway    = "192.168.1.99"
      cpu_cores       = 4
      mem_mb          = 3072
      mem_floating_mb = 0 # sem balloon: homelab-b (7,6 GB) não tem folga pra inflar/desinflar
      disk_size_gb    = 100
    }

    ubuntu-vm = {
      name         = "ubuntu-vm"
      os           = "ubuntu_2404"
      auth_mode    = "ssh_key"
      node         = "homelab-a"
      ipv4_address = "192.168.1.206/24"
      ipv4_gateway = "192.168.1.99"
      cpu_cores    = 4
      mem_mb       = 4096
    }
  }
}

# ========================================
# LXC Containers
# ========================================
module "proxmox_lxc" {
  source = "../../../modules/proxmox-lxc"

  node_name     = var.proxmox_node
  datastore     = var.proxmox_datastore
  bridge        = var.proxmox_bridge
  default_tags  = ["terraform", "managed", "proxmox"]
  lxc_templates = local.lxc_templates

  ssh_public_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKlEKs2k59Z0XU2F98mmLHNBrVCKyvtdtjb9BDA27uko",
  ]

  containers = { for k, ct in local.containers : k => ct if try(ct.node, var.proxmox_node) == var.proxmox_node }
}

module "proxmox_lxc_b" {
  source    = "../../../modules/proxmox-lxc"
  providers = { proxmox = proxmox.b }

  node_name     = var.proxmox_node_b
  datastore     = var.proxmox_datastore
  bridge        = var.proxmox_bridge
  default_tags  = ["terraform", "managed", "proxmox"]
  lxc_templates = local.lxc_templates

  ssh_public_keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKlEKs2k59Z0XU2F98mmLHNBrVCKyvtdtjb9BDA27uko",
  ]

  containers = { for k, ct in local.containers : k => ct if try(ct.node, var.proxmox_node) == var.proxmox_node_b }
}

# ========================================
# VMs
# ========================================
# homelab-a e homelab-b não estão mais em cluster: cada node tem sua API,
# então um módulo (e um provider) por node.
module "proxmox_vms" {
  source = "../../../modules/proxmox-vm"

  node_name    = var.proxmox_node
  datastore    = var.proxmox_datastore
  bridge       = var.proxmox_bridge
  iso_storage  = var.proxmox_iso_storage
  default_tags = ["terraform", "managed", "proxmox"]

  ssh_user_data_template      = "${path.module}/../../../modules/proxmox-vm/templates/user-data-ssh.yaml.tpl"
  password_user_data_template = "${path.module}/../../../modules/proxmox-vm/templates/user-data-password.yaml.tpl"

  images = local.images
  vms    = { for k, vm in local.vms : k => vm if try(vm.node, var.proxmox_node) == var.proxmox_node }
}

module "proxmox_vms_b" {
  source    = "../../../modules/proxmox-vm"
  providers = { proxmox = proxmox.b }

  node_name    = var.proxmox_node_b
  datastore    = var.proxmox_datastore
  bridge       = var.proxmox_bridge
  iso_storage  = var.proxmox_iso_storage
  default_tags = ["terraform", "managed", "proxmox"]

  ssh_user_data_template      = "${path.module}/../../../modules/proxmox-vm/templates/user-data-ssh.yaml.tpl"
  password_user_data_template = "${path.module}/../../../modules/proxmox-vm/templates/user-data-password.yaml.tpl"

  images = local.images
  vms    = { for k, vm in local.vms : k => vm if try(vm.node, var.proxmox_node) == var.proxmox_node_b }
}

moved {
  from = module.proxmox_vms.proxmox_virtual_environment_vm.vm["homolog"]
  to   = module.proxmox_vms_b.proxmox_virtual_environment_vm.vm["homolog"]
}

moved {
  from = module.proxmox_vms.proxmox_virtual_environment_file.user_data_snippet["homolog"]
  to   = module.proxmox_vms_b.proxmox_virtual_environment_file.user_data_snippet["homolog"]
}
