Với phần cứng hiện tại (8 core, 16GB RAM), chúng ta cần phân bổ tài nguyên một cách chiến lược. Mỗi máy ảo (VM) OpenSUSE sẽ được cấp 2 vCPU và 3.5GB RAM. Host Ubuntu của bạn sẽ còn lại khoảng 5.5GB RAM và 2 core để chạy các tiến trình nền, mức này là hoàn toàn thoải mái cho bare-metal.

Vì bạn đang chạy Ubuntu trên bare-metal, cách sạch sẽ nhất để spin up các VM cục bộ thông qua Terraform là sử dụng provider `libvirt` (KVM/QEMU).

# Trước khi cài

Có file config mà không có "đồ chơi" thì chạy bằng niềm tin. Chạy cụm lệnh này trên con Ubuntu của bạn để cài Terraform chính chủ từ HashiCorp nhé. Cứ copy nguyên cục này paste thẳng vào terminal:

```bash
# Thêm GPG key của HashiCorp


# Thêm repository của HashiCorp vào hệ thống
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list

# Update apt và cài đặt Terraform
sudo apt update && sudo apt install -y terraform
```

Cài xong thì gõ nhẹ lệnh `terraform -v` để check xem hàng đã về bản chưa.

Đây là Giai đoạn 1: Provisioning các VM OpenSUSE và chuẩn bị môi trường cho Longhorn.

### 1. Chuẩn bị trên máy Host Ubuntu

Trước tiên, bạn cần cài đặt KVM, libvirt và `mkisofs` (cần thiết cho provider libvirt của Terraform để tạo các file ISO cloud-init).

```bash
sudo apt update
sudo apt install -y qemu-kvm libvirt-daemon-system libvirt-clients bridge-utils genisoimage virt-manager ansible
```

*Lưu ý: AppArmor của Ubuntu đôi khi chặn libvirt truy cập vào các thư mục state của Terraform. Nếu bạn gặp lỗi "Permission denied" khi chạy `terraform apply`, bạn có thể cần tạm thời chuyển profile AppArmor của libvirt sang chế độ complain: `sudo aa-complain /usr/sbin/libvirtd`.*

Vấn đề nằm ở chỗ: AppArmor (hệ thống bảo mật lõi của Ubuntu) đang chặn không cho tiến trình QEMU (thằng đứng sau chạy VM) đọc cái file base image (opensuse-base.qcow2) mà Terraform vừa tải về. Nó sinh ra file thì được, nhưng lúc boot VM lên đọc file thì bị vả "Permission denied".

Với tinh thần "Let's go, f**k it!" để học cho nhanh, chúng ta sẽ tắt cái lớp bảo mật rườm rà này của QEMU đi (chỉ dùng cho lab nội bộ nhé, production thì phải ngồi config AppArmor rule mòn cả tay).

Đại ca copy chạy nguyên cục lệnh này để cấu hình lại qemu.conf và khởi động lại dịch vụ:

```Bash
# Tắt security driver (AppArmor/SELinux) của QEMU
echo 'security_driver = "none"' | sudo tee -a /etc/libvirt/qemu.conf

# Ép QEMU chạy dưới quyền root thay vì libvirt-qemu để dẹp bỏ mọi rào cản phân quyền file cục bộ
echo 'user = "root"' | sudo tee -a /etc/libvirt/qemu.conf
echo 'group = "root"' | sudo tee -a /etc/libvirt/qemu.conf

# Restart lại libvirt để nhận cấu hình mới
sudo systemctl restart libvirtd
sudo systemctl restart libvirt-guest.service
```

Sau khi chạy xong đống trên, đại ca không cần phải xóa gì cả (Terraform rất thông minh, nó biết mấy cái ổ cứng ảo đã tạo rồi nên sẽ không tạo lại nữa, nó chỉ tạo tiếp mấy con VM đang bị lỗi thôi).

Vã lại lệnh này:

```Bash
terraform apply -auto-approve
```

Lần này đảm bảo 3 con k3s-node sẽ boot lên trơn tru. Lên đèn xanh thì báo tôi để mình triển tiếp cái script bootstrap K3s nhé! 🚀

Copy nguyên cụm lệnh `virsh` này dán vào terminal để khởi tạo và bật pool `default` (nó sẽ mặc định lưu file tại `/var/lib/libvirt/images`):

```bash
# Định nghĩa pool 'default' trỏ về thư mục mặc định
sudo virsh pool-define-as --name default --type dir --target /var/lib/libvirt/images

# Tạo thư mục vật lý cho pool (nếu nó chưa tồn tại)
sudo virsh pool-build default

# Khởi động pool
sudo virsh pool-start default

# Cấu hình cho pool tự động bật mỗi khi host Ubuntu khởi động lại
sudo virsh pool-autostart default
```

Bạn có thể xác nhận lại bằng lệnh `virsh pool-list`. Nếu thấy pool `default` có State là `active` và Autostart là `yes` thì là chuẩn bài.

### 2. Cấu hình Terraform

Tạo một thư mục mới cho project của bạn và thêm các file sau. Chúng ta sẽ sử dụng cloud image của OpenSUSE Leap 15.5. Longhorn yêu cầu `open-iscsi` và `nfs-client` phải được chạy trên các host node, vì vậy chúng ta sẽ dùng `cloud-init` để inject các dependency này ngay lúc boot.

**`providers.tf`**
```hcl
terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.7.6"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}
```

**`cloud_init.cfg`**
File này xử lý quá trình bootstrapping cho OpenSUSE. Chúng ta cần bảo `zypper` cài đặt các package cần thiết cho Longhorn và đưa public SSH key của bạn vào để Terraform (hoặc bạn) có thể kết nối sau này.

```yaml
#cloud-config
users:
  - name: opensuse
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: users, admin
    ssh_authorized_keys:
      - ${ssh_key}

package_update: true
packages:
  - open-iscsi
  - nfs-client
  - curl
  - tar

runcmd:
  - systemctl enable iscsid
  - systemctl start iscsid
```

## Lệnh tạo SSH Key (ED25519)

Chạy lệnh này trong terminal của bạn. Tôi đặt tên file đúng như bạn yêu cầu luôn:

```Bash
ssh-keygen -t ed25519 -f ~/.ssh/ed25519_ubuntu_inanutshell -C "stella-ubuntu-cluster"
```

(Lúc nó hỏi passphrase, nếu lười quá thì cứ Enter 2 lần cho trống, nhưng làm SRE thì tôi khuyên nên đặt một cái cho nó "chuyên nghiệp" nhé).

**`main.tf`**
Đây là phần hạ tầng cốt lõi. Chúng ta định nghĩa một virtual network, tải image OpenSUSE qcow2 về, và spin up 3 node giống hệt nhau.

```hcl
variable "node_count" {
  default = 3
}

# Tải OpenSUSE Leap 15.5 Cloud Image
resource "libvirt_volume" "opensuse_base" {
  name   = "opensuse-base.qcow2"
  pool   = "default"
  source = "https://download.opensuse.org/distribution/leap/15.5/appliances/openSUSE-Leap-15.5-JeOS.x86_64-OpenStack-Cloud.qcow2"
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
  memory = "3584" # 3.5GB RAM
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
```

### 3. Thực thi

Chuẩn rồi đại ca, lỗi này là kinh điển khi làm việc với `libvirt`. Theo mặc định, chỉ có `root` hoặc user trong group `libvirt` mới có quyền "sờ" vào cái socket `/var/run/libvirt/libvirt-sock`.

Thay vì chạy Terraform bằng `sudo` (cực kỳ không khuyến khích vì nó sẽ làm loạn quyền sở hữu các file state), bạn hãy thêm user hiện tại (`stella`) vào group `libvirt`.

### Cách xử lý "chuẩn bài":

1. **Thêm user vào group:**
   Chạy lệnh này để cấp quyền cho user `stella`:

   ```bash
   sudo usermod -aG libvirt $USER
   sudo usermod -aG kvm $USER
   ```

2. **Áp dụng thay đổi (Quan trọng):**

Group membership chỉ có tác dụng khi bạn đăng nhập lại. Thay vì log out cả máy, đại ca dùng lệnh này để "refresh" quyền ngay tại session terminal hiện tại:
```bash
newgrp libvirt
```

3. **Kiểm tra nhanh:**
   Thử gõ `virsh list --all`. Nếu nó không chửi "Permission denied" và hiện ra một cái bảng trống (hoặc danh sách VM) là bạn đã thành công.

---

#### Một chút "mẹo" cho SRE:

Nếu sau khi làm bước trên mà vẫn dính lỗi, có thể là do file socket bị set quyền quá chặt. Bạn có thể kiểm tra:

```bash
ls -l /var/run/libvirt/libvirt-sock
```

Nó nên có quyền write cho group `libvirt`. Nếu không, hãy check file cấu hình `/etc/libvirt/libvirtd.conf`, tìm mấy dòng này và bỏ comment:

```conf
unix_sock_group = "libvirt"
unix_sock_rw_perms = "0770"
```

*(Sau đó `sudo systemctl restart libvirtd`)*.

Khởi tạo và apply cấu hình. Vì Terraform phải tải image OpenSUSE về, lần chạy đầu tiên sẽ mất một chút thời gian.

```bash
terraform init
terraform apply
```

Khi quá trình này hoàn tất, Terraform sẽ in ra một mảng gồm 3 địa chỉ IP (`node_ips`).

### Bước tiếp theo: Triển khai K3s & Application

Chúng ta có thể xử lý việc bootstrap K3s thông qua provisioner `null_resource` của Terraform, hoặc dùng một công cụ nhanh gọn như `k3sup` để kết nối cluster lại với nhau qua SSH bằng các IP mà Terraform vừa tạo. Khi K3s đã lên, chúng ta sẽ chuyển sang dùng các provider `helm` và `kubernetes` của Terraform để deploy Longhorn, CloudNativePG và Wiki.js trực tiếp từ Terraform state.

---

Quay xe sang hệ "thực dụng" như này là cực kỳ hợp lý cho cấu hình 16GB RAM đại ca ạ! Chạy **K3s Vanilla (SQLite)** sẽ nhẹ hơn rất nhiều so với việc duy trì quorum cho etcd trên 3 node. 

Để "hợp nhất" Terraform với `k3sup` thành một quy trình IaC thực thụ, chúng ta sẽ dùng **`null_resource`** và **`local-exec`**. Cách này giúp đại ca chỉ cần gõ đúng một lệnh `terraform apply`, ngồi uống trà và xem cả cụm K8s tự mọc lên.



### 1. Cấu hình Terraform để gọi `k3sup`

Đại ca thêm đoạn code này vào cuối file `main.tf`. Nó sẽ đợi các VM lên xong, có IP rồi mới bắt đầu "bắn" K3s qua.

```hcl
# Resource này dùng để thực thi lệnh local sau khi VM đã sẵn sàng
resource "null_resource" "k3s_bootstrap" {
  # Đợi 3 node VM tạo xong mới chạy
  depends_on = [libvirt_domain.k3s_nodes]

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
```

### 2. Tại sao lại chơi bài này?

* **SQLite nhẹ gánh:** Thay vì 3 con cùng chạy etcd ngốn RAM, giờ chỉ còn Node 0 giữ DB. Node 1 và 2 chỉ lo chạy app.
* **Infrastructure as Code (End-to-End):** Toàn bộ từ lúc tạo file ổ cứng, spin-up VM đến khi có cụm K8s sẵn sàng đều nằm trong 1 file `.tf`.
* **Dễ dọn dẹp:** Khi nào chán, đại ca gõ `terraform destroy`, nó sẽ quét sạch cả VM lẫn cluster, trả lại RAM cho máy host Ubuntu chỉ trong 30 giây.
