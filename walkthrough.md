# Hành trình chinh phục K3s + Longhorn + World Monitor

Từ một khởi đầu nhiều bão táp trên openSUSE Minimal Cloud, chúng ta đã xoay chuyển tình thế ngoạn mục bằng cách di cư sang Ubuntu 24.04 (Noble Numbat) và vận dụng triệt để sức mạnh của Infrastructure as Code (IaC) để làm chủ hoàn toàn cụm Kubernetes phân tán. Dưới đây là bức tranh toàn cảnh những gì chúng ta đã kiến tạo!

## Những Cột Mốc Đỉnh Cao

### 1. Kiến Trúc Hạ Tầng Linh Hoạt (Terraform + Cloud-Init)
Thay vì cài đặt thủ công ("Thú cưng"), cụm 3 node K3s đã được định nghĩa thành "Gia súc" (Cattle) - sẵn sàng phá bỏ (`make destroy`) và tái sinh (`make all`) chỉ trong vòng 3 phút!
- Bằng cách sử dụng **Ubuntu 24.04 Cloud Image**, module `packages:` của Cloud-Init đã hoạt động hoàn hảo 100%, gánh vác toàn bộ việc cài đặt `nfs-common`, `open-iscsi`, `cryptsetup`, và `lvm2`.
- Chúng ta đã ép hệ thống tự động nạp module hạt nhân (Kernel module) `dm_crypt` tại ngay thì boot thông qua khối lệnh `runcmd` để Longhorn có thể mã hóa ổ cứng mà không vướng preflight-check.

### 2. Triển Khai Lưu Trữ Phân Tán (Longhorn)
Target `deploy-longhorn` trong `Makefile` đã thiết lập một hệ thống lưu trữ SRE-grade:
- Đặt Longhorn làm **Default StorageClass** của toàn cụm.
- Giảm số lượng bản sao lưu từ mức hoang tưởng 3 xuống **2 Replicas**, cân đối hoàn hảo giữa chi phí lưu trữ phần cứng thực tế và khả năng dung lỗi.
- Đảm bảo Giao diện quản trị (Longhorn UI) được bảo vệ bằng lớp khiên **Basic Auth** qua Nginx Ingress.

### 3. Vượt Rào Cản "Secure Context" Của Trình Duyệt
Lỗi `crypto.randomUUID is not a function` là một bài kiểm tra kiến thức về môi trường chạy ứng dụng. Bằng cách thiết lập Nginx Ingress cung cấp một chứng chỉ (Self-signed certificate) thông qua ngõ `https://`, chúng ta đã đánh lừa trình duyệt Chrome/Firefox rằng kết nối này an toàn, giúp toàn bộ engine Frontend của World Monitor sống lại đầy ngoạn mục!

### 4. Triển Khai Thành Công World Monitor Stack
Phần thưởng xứng đáng nhất là Bảng điều khiển Giám sát Địa chính trị (World Monitor) nay đã hiển thị huy hoàng:
- **Redis Stateful Backend**: Đã bám rễ sâu vào Longhorn Volume PVC, đảm bảo cho dù Pod bị sập hay di dời sang Node khác, dữ liệu bản đồ, tin tức và websocket stream hoàn toàn được giữ nguyên.
- Live Webcams, AIS Relay, và hệ thống phân tích tin tức toàn cầu đang rực sáng trên màn hình qua giao thức `https://monitor.suse.local`.

> [!NOTE]
> Để truy cập lại màn hình này sau khi khởi động lại máy, bạn chỉ cần gõ `make cluster` (nếu VM đã tắt) và truy cập `https://monitor.suse.local`. Toàn bộ dữ liệu Redis vẫn sẽ chễm chệ nguyên vẹn trên đĩa cứng Longhorn!

Tuyệt vời, chúc mừng bạn đã chính thức làm chủ Kubernetes Homelab!
