variable "node_count" {
  default = 3
}

# Tải OpenSUSE Leap 15.5 Cloud Image
resource "libvirt_volume" "opensuse_base" {
  name   = "opensuse-base.qcow2"
  pool   = "default"
  source = "https://download.opensuse.org/repositories/openSUSE:/Leap:/16.0:/Images/images/Leap-16.0-Minimal-VM.x86_64-Cloud.qcow2"
  format = "qcow2"
}

# Tạo volume cho mỗi node
resource "libvirt_volume" "node_volume" {
  count          = var.node_count
  name           = "k3s-node-${count.index}.qcow2"
  pool           = "default"
  size           = 21474836480 # 20GB mỗi VM
  base_volume_id = libvirt_volume.opensuse_base.id
}

# Inject Cloud-Init
resource "libvirt_cloudinit_disk" "commoninit" {
  name           = "commoninit.iso"
  user_data      = templatefile("${path.module}/cloud_init.cfg", {
    # Dùng pathexpand để Terraform hiểu dấu ~ nhé
    ssh_key = file(pathexpand("~/.ssh/ed25519_suse_inanutshell.pub"))
  })
  pool           = "default"
}

# Định nghĩa các VMs
resource "libvirt_domain" "k3s_nodes" {
  count  = var.node_count
  name   = "k3s-node-${count.index}"
  memory = "4096" # 4GB RAM
  vcpu   = 2

  cloudinit = libvirt_cloudinit_disk.commoninit.id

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
output "node_ips" {
  value = libvirt_domain.k3s_nodes[*].network_interface[0].addresses[0]
}
