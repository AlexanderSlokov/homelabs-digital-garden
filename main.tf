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
  name   = "opensuse-base-15.6.qcow2" # Đổi tên để Terraform không xài lại rác cũ
  pool   = "default"
  source = "https://download.opensuse.org/distribution/leap/15.6/appliances/openSUSE-Leap-15.6-Minimal-VM.x86_64-kvm-and-xen.qcow2"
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

  # QUAN TRỌNG: Passthrough CPU để tránh Kernel Panic
  cpu {
    mode = "host-passthrough"
  }

  cloudinit = libvirt_cloudinit_disk.commoninit.id
  qemu_agent = true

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

# Chuẩn bị công cụ k3sup trên máy host
resource "null_resource" "prepare_tools" {
  provisioner "local-exec" {
    command = <<EOT
      if ! command -v k3sup &> /dev/null; then
        echo "k3sup not found, installing..."
        curl -sLS https://get.k3sup.dev | sh
        sudo install k3sup /usr/local/bin/
      fi
    EOT
  }
}

# Resource này dùng để thực thi lệnh local sau khi VM đã sẵn sàng
resource "null_resource" "k3s_bootstrap" {
  # Phải đợi xong xuôi cả VM và Tools mới làm việc
  depends_on = [libvirt_domain.k3s_nodes, null_resource.prepare_tools]

  # 1. Cài đặt K3s Server lên Node 0
  provisioner "local-exec" {
    command = <<EOT
      k3sup install \
        --ip ${libvirt_domain.k3s_nodes[0].network_interface[0].addresses[0]} \
        --user opensuse \
        --ssh-key ~/.ssh/ed25519_suse_inanutshell \
        --k3s-extra-args "--disable servicelb --disable traefik" \
        --local-path kubeconfig
    EOT
  }

  # 2. Join Node 1 làm Agent
  provisioner "local-exec" {
    command = <<EOT
      k3sup join \
        --ip ${libvirt_domain.k3s_nodes[1].network_interface[0].addresses[0]} \
        --server-ip ${libvirt_domain.k3s_nodes[0].network_interface[0].addresses[0]} \
        --user opensuse \
        --ssh-key ~/.ssh/ed25519_suse_inanutshell
    EOT
  }

  # 3. Join Node 2 làm Agent
  provisioner "local-exec" {
    command = <<EOT
      k3sup join \
        --ip ${libvirt_domain.k3s_nodes[2].network_interface[0].addresses[0]} \
        --server-ip ${libvirt_domain.k3s_nodes[0].network_interface[0].addresses[0]} \
        --user opensuse \
        --ssh-key ~/.ssh/ed25519_suse_inanutshell
    EOT
  }
}
