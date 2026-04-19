# Deploying a Production-Grade Edge Stack: MetalLB + Ingress-Nginx + World Monitor

You've found an incredibly cool, modern application! **World Monitor** is exactly the kind of project that makes Homelabbing genuinely exciting. It bridges the gap between learning Kubernetes and hosting something you'd actually want to look at every day (3D maps, AI-generated news, Flight radars).

To host World Monitor properly and expose it to your home network, we still need the foundational network layers.

## Proposed Architecture

### 1. The Underlay Network (MetalLB + Ingress-Nginx)
Đây là phần lõi không thể thiếu của mọi cụm K8s.
- **MetalLB (L2):** Sẽ cấp phát một IP tĩnh thật (ví dụ `192.168.122.240`) từ mạng KVM cho cụm của bạn.
- **Ingress-Nginx:** Sẽ cắm vào IP đó và chịu trách nhiệm làm "Lễ tân" đón khách, trỏ tên miền (như `monitor.nutshell.local`) vào đúng Pod của ứng dụng.

### 2. The Application (World Monitor)
World Monitor là một ứng dụng Web (Node.js/Vite/TypeScript). Việc triển khai lên K8s sẽ theo quy chuẩn:
- **Deployment:** Chạy container chứa Web Server của World Monitor.
- **Service:** Định tuyến traffic nội bộ trong K8s.
- **Ingress:** Trỏ tên miền `monitor.nutshell.local` (hoặc cấu hình tuỳ ý) vào Service này.

## Proposed Changes

Chúng ta sẽ tạo các file YAML chia làm 2 thư mục rõ ràng.

### 1. Hạ tầng Mạng (Network Infra)
#### [NEW] `workloads/infra/01-metallb-native.yaml`
Deploy MetalLB operator.

#### [NEW] `workloads/infra/02-metallb-config.yaml`
Cấu hình IPAddressPool cho MetalLB: `192.168.122.240-192.168.122.250`.

#### [NEW] `workloads/infra/03-ingress-nginx.yaml`
Deploy Nginx Ingress Controller, tự động nhận IP từ dòng MetalLB bên trên.

### 2. Triển khai World Monitor (App Workload)
#### [NEW] `workloads/worldmonitor/app.yaml`
Gồm `Deployment`, `Service`, và `Ingress`.
*Lưu ý:* Chúng ta sẽ dùng image Container chính thức của World Monitor (hoặc build tự động) để setup ứng dụng này hoàn toàn vô hình.

### 3. Tích hợp Makefile
#### [MODIFY] `Makefile`
- Thêm `make deploy-infra` để dựng hạ tầng mạng thép.
- Thêm `make deploy-worldmonitor` để thả cái dashboard ngầu lòi này vào K8s.

## Open Questions

1. **Docker Image:** Nếu World Monitor chưa xuất bản sẵn Docker Image trên DockerHub/GHCR, bạn có đồng ý cấu hình thêm một bước để K8s tự động tải mã nguồn này về và Build trực tiếp ở một Node không?
2. **IP Cổng:** Bạn chốt dải IP `192.168.122.240 - 192.168.122.250` cho MetalLB chứ?

## Verification Plan
1. Cài đặt toàn bộ manifests qua các lệnh Make.
2. Kiểm tra `k9s` xem Ingress đã nhận IP `192.168.122.240` chưa.
3. Chỉnh sửa file `/etc/hosts` trên máy tính thật của bạn (thêm `192.168.122.240 monitor.suse.local`).
4. Truy cập `http://monitor.suse.local` và thưởng thức chảo lửa bản đồ 3D!
