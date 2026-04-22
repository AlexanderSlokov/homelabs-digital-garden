# Deploying Longhorn Distributed Storage on K3s

Bất ngờ thật, tôi vừa đảo qua file `cloud_init.cfg` của bạn và phát hiện ra bạn **đã cài sẵn `open-iscsi` và `nfs-client`**, cộng với việc bật sẵn `iscsid` ở `runcmd`. Máy ảo của bạn thực sự đã được chuẩn bị hoàn hảo 100% để chạy Longhorn mà không cần phải can thiệp gì vào OS bên dưới nữa!

Đây là bản kế hoạch để đưa chiếc lab K3s của bạn lên tầm cao mới với Distributed Block Storage.

## User Review Required

> [!IMPORTANT]
> - Việc cài đặt Longhorn sẽ chiếm dụng thêm khoảng 1-2 GB RAM đệm trên toàn cụm để vận hành các bản sao chép dữ liệu (replicas). Do các node của bạn có 4GB RAM, điều này hoàn toàn nằm trong giới hạn an toàn.
> - Bằng cách biến Longhorn thành Default Storage Class, toàn bộ Pod sau này sinh ra (bao gồm cả Redis) nếu yêu cầu PVC sẽ tự động được cấp phát ổ cứng từ Longhorn thay vì bằng thư mục local như trước.

## Proposed Changes

### `Makefile`

Sẽ thêm một lệnh mới `deploy-longhorn` vào `Makefile` bao gồm các bước tự động sau:

1. Thêm Helm Repo của Longhorn.
2. Dùng Helm cài đặt Longhorn vào namespace `longhorn-system`.
3. Tắt cờ `default` của `local-path` StorageClass cũ.
4. Bật cờ `default` cho `longhorn` StorageClass mới.

```makefile
# Mẫu dự kiến sẽ chèn:
deploy-longhorn:
	@echo "=> Deploying Longhorn Distributed Block Storage..."
	helm repo add longhorn https://charts.longhorn.io
	helm repo update
	export KUBECONFIG=$(PWD)/kubeconfig && \
	helm upgrade --install longhorn longhorn/longhorn \
		--namespace longhorn-system --create-namespace
	@echo "=> Waiting for Longhorn to start..."
	@sleep 10
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl patch storageclass local-path -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"false"}}}' && \
	kubectl patch storageclass longhorn -p '{"metadata": {"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

### [NEW] `workloads/infra/04-longhorn-ingress.yaml`

Bạn sẽ cần giao diện UI để quản lý các ổ đĩa và thấy chúng được nhân bản (replicate) giữa 3 node như thế nào. Mặc dù bạn có Headlamp/Portainer, một Ingress xịn xò với tên miền vẫn chuyên nghiệp hơn. File này sẽ nối Ingress `longhorn.suse.local` vào Service `longhorn-frontend` qua cổng 80.

## Open Questions

> [!NOTE]
> 1. Bạn sẽ cần map IP `192.168.122.240` (MetalLB) tới `longhorn.suse.local` vào file `/etc/hosts` trên máy Laptop. Bạn thấy oke với domain này chứ?
> 2. Theo mặc định, mỗi Volume trong Longhorn sẽ được cấu hình tạo 3 bản sao ở cả 3 node (Replicas = 3) để max độ an toàn. Trong lab, điều này có nghĩa là 1 Redis 2GB sẽ tốn 6GB vật lý tổng cộng. Nếu bạn muốn tiết kiệm dung lượng, ta có thể hạ xuống Replicas = 2. Hãy cho tôi biết ý bạn?

## Verification Plan

### Automated Tests
* Kiểm tra Pods: `kubectl get pods -n longhorn-system` (đảm bảo tất cả đang chạy).
* Kiểm tra StorageClass: `kubectl get sc` (Longhorn phải có chữ `(default)`).

### Manual Verification
1. Truy cập trang quản trị qua http://longhorn.suse.local. Bạn sẽ nhìn thấy dashboard hiển thị số lượng nodes và trạng thái dung lượng trống của 3 VM ảo.
2. Sau khi Longhorn chạy ngon, ta sẽ update Chart helm của WorldMonitor phía trên để ép Redis xài Persistent Storage, từ đó kiểm chứng việc dữ liệu được lưu vĩnh viễn.
