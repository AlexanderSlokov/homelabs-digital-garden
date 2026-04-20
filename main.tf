variable "node_count" {
  default = 3
}

# Tải OpenSUSE Leap 16.0 Cloud Image
# resource "libvirt_volume" "opensuse_base" {
#   name   = "opensuse-base.qcow2"
#   pool   = "default"
#   source = "https://download.opensuse.org/repositories/openSUSE:/Leap:/16.0:/Images/images/Leap-16.0-Minimal-VM.x86_64-Cloud.qcow2"
#   format = "qcow2"
# }

# Tải OpenSUSE Leap 15.6 (Bản Ổn định nhất cho K3s)
resource "libvirt_volume" "opensuse_base" {
  name   = "opensuse-base-15.6-cloud.qcow2" # Đổi tên để Terraform tải image mới dùng Cloud Init
  pool   = "default"
  source = "https://download.opensuse.org/distribution/leap/15.6/appliances/openSUSE-Leap-15.6-Minimal-VM.x86_64-Cloud.qcow2"
  format = "qcow2"
}

# Tạo volume cho mỗi node
resource "libvirt_volume" "node_volume" {
  count          = var.node_count
  name           = "k3s-node-${count.index}.qcow2"
  pool           = "default"
  size           = 32212254720 # 30GB mỗi VM
  base_volume_id = libvirt_volume.opensuse_base.id
}

# Inject Cloud-Init
resource "libvirt_cloudinit_disk" "commoninit" {
  count          = var.node_count
  name           = "commoninit-${count.index}.iso"
  user_data      = templatefile("${path.module}/cloud_init.cfg", {
    # Dùng pathexpand để Terraform hiểu dấu ~ nhé
    ssh_key  = file(pathexpand("~/.ssh/ed25519_suse_inanutshell.pub"))
    hostname = "k3s-node-${count.index}"
  })
  pool           = "default"
}

# Định nghĩa các VMs
resource "libvirt_domain" "k3s_nodes" {
  count  = var.node_count
  name   = "k3s-node-${count.index}"
  memory = "4096" # 4GB RAM
  vcpu   = 2

  # QUAN TRỌNG: Passthrough CPU để tránh Kernel Panic
  cpu {
    mode = "host-passthrough"
  }

  cloudinit = libvirt_cloudinit_disk.commoninit[count.index].id
  # Tắt qemu_agent để ép Terraform phải lấy IP IPv4 từ DHCP Lease Table của libvirt thay vì bị IPv6 link-local lừa
  # qemu_agent = true

  network_interface {
    network_name   = "default"
    wait_for_lease = true
    hostname       = "k3s-node-${count.index}"
  }

  disk {
    volume_id = libvirt_volume.node_volume[count.index].id
  }

  console {
    type        = "pty"
    target_port = "0"
    target_type = "serial"
  }

  graphics {
    type        = "spice"
    listen_type = "address"
    autoport    = true
  }
}

# Output các IP động được gán bởi libvirt
locals {
  # Lọc ra duy nhất địa chỉ IPv4 từ lùm xùm IPv4 & IPv6 hỗn hợp
  node_ipv4_list = [
    for dom in libvirt_domain.k3s_nodes :
    try([for ip in dom.network_interface[0].addresses : ip if can(regex("\\.", ip))][0], "pending")
  ]
}

# Output các IP động được gán bởi libvirt
output "node_ips" {
  value = local.node_ipv4_list
}

# Random token cho K3s cluster
resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

# Sinh file inventory.yml cho Ansible
resource "local_file" "ansible_inventory" {
  filename = "${path.module}/inventory.yml"
  content  = templatefile("${path.module}/inventory.tmpl", {
    servers = local.node_ipv4_list
    token   = random_password.k3s_token.result
  })
}
