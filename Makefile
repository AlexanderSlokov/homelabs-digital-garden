.PHONY: all cluster infra config destroy clean stop start reboot deploy-infra deploy-worldmonitor seed-worldmonitor deploy-metalLB deploy-ingress-nginx deploy-longhorn
# Helm, kubectl, k9s are installed via homebrew
export PATH := /home/linuxbrew/.linuxbrew/bin:$(PATH)

all: cluster


# Install tools (with homebrew preferable)
brew_install:
	@echo "=> Installing administrator tools using Homebrew..."
	brew install k9s kubectl helm node@22
	echo 'export PATH="/home/linuxbrew/.linuxbrew/opt/node@22/bin:$PATH"' >> ~/.bashrc
	source ~/.bashrc
	node --version

k9s:
	KUBECONFIG=$(PWD)/kubeconfig k9s

# Tắt máy ảo nhẹ nhàng (ACPI shutdown — như bấm nút Power)
stop:
	@echo "=> Gracefully shutting down K3s VMs..."
	@for i in 0 1 2; do \
		echo "   Shutting down k3s-node-$$i..."; \
		virsh shutdown k3s-node-$$i 2>/dev/null || true; \
	done
	@echo "=> Waiting for VMs to power off (max 60s)..."
	@for i in 0 1 2; do \
		timeout=60; \
		while [ $$timeout -gt 0 ] && virsh domstate k3s-node-$$i 2>/dev/null | grep -q running; do \
			sleep 2; timeout=$$((timeout - 2)); \
		done; \
		echo "   k3s-node-$$i: $$(virsh domstate k3s-node-$$i 2>/dev/null || echo 'gone')"; \
	done
	@echo "=> All VMs stopped."

# Khởi động lại các máy ảo
start:
	@echo "=> Starting K3s VMs..."
	@for i in 0 1 2; do \
		echo "   Starting k3s-node-$$i..."; \
		virsh start k3s-node-$$i 2>/dev/null || true; \
	done
	@echo "=> Waiting for VMs to boot and get IP..."
	@sleep 10
	@virsh net-dhcp-leases default 2>/dev/null || true
	@echo "=> VMs started."

# Khởi động lại (graceful reboot)
reboot:
	@echo "=> Rebooting K3s VMs..."
	@for i in 0 1 2; do \
		virsh reboot k3s-node-$$i 2>/dev/null || true; \
	done
	@echo "=> Reboot signal sent. VMs will come back shortly."

# Tháo dỡ toàn bộ (graceful shutdown trước, destroy sau)
destroy:
	@echo "=> Gracefully shutting down before destroy..."
	@$(MAKE) stop
	@echo "=> Destroying all Terraform resources..."
	terraform destroy -auto-approve
	rm -f inventory.yml kubeconfig

infra:
	@echo "=> Provisioning VMs using Terraform..."
	terraform init
	terraform apply -auto-approve

config:
	@echo "=> Waiting for VMs to become reachable via SSH..."
	cd k3s-ansible && ansible all -i ../inventory.yml -m wait_for_connection -a "timeout=300"
	@echo "=> Waiting for cloud-init to finish its initial setup (zypper installations)..."
	cd k3s-ansible && ansible all -i ../inventory.yml -m raw -a "cloud-init status --wait" -b
	@echo "=> VM rebooting to load new Kernel. Waiting for connection..."
	@sleep 20
	cd k3s-ansible && ansible all -i ../inventory.yml -m wait_for_connection -a "timeout=300"
	@echo "=> Configuring k3s using Ansible..."
	cd k3s-ansible && ansible-playbook -i ../inventory.yml playbooks/site.yml

# Hotfix package for Longhorn via Ansible
hotfix-nodes:
	@echo "=> Installing required packages for Longhorn via Ansible..."
	cd k3s-ansible && ansible all -i ../inventory.yml -b -m shell -a "\
		zypper --non-interactive --gpg-auto-import-keys refresh && \
		zypper --non-interactive in -y --force-resolution open-iscsi nfs-client cryptsetup device-mapper lvm2 tar && \
		modprobe dm_crypt && \
		systemctl enable --now iscsid"

# Pre-flight check for Longhorn Storage
check_longhorn:
	@echo "=> Downloading Longhorn preflight checker..."
	curl -sSfL -o /tmp/longhornctl https://github.com/longhorn/cli/releases/download/v1.7.2/longhornctl-linux-amd64
	chmod +x /tmp/longhornctl
	@echo "=> Running preflight checks..."
	KUBECONFIG=$(PWD)/kubeconfig /tmp/longhornctl check preflight

# Dựng hạ tầng ảo hóa qua Terraform rồi mới gọi Ansible cấu hình k3s
cluster: infra config

# Dựng MetalLB + Ingress Nginx
# Note: Chúng ta cần tách việc deploy MetalLB ra khỏi việc deploy NGINX-ingress
# Vì MetalLB cần thời gian để nhận diện các node và cấp IP
deploy-metalLB:
	@echo "=> Deploying MetalLB..."
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl apply -f workloads/infra/01-metallb-native.yaml && \
	sleep 60 && \
	kubectl apply -f workloads/infra/02-metallb-config.yaml

# Sau khi chắc chắn MetalLB đã config thành công,
# Ta mới deploy NGINX Ingress
deploy-ingress-nginx:
	@echo "=> Deploying NGINX Ingress..."
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl apply -f workloads/infra/03-ingress-nginx.yaml

# Dựng Longhorn Storage
deploy-longhorn:
	@echo "=> Deploying Longhorn Distributed Block Storage..."
	helm repo add longhorn https://charts.longhorn.io
	helm repo update
	export KUBECONFIG=$(PWD)/kubeconfig && \
	helm upgrade --install longhorn longhorn/longhorn \
		--namespace longhorn-system --create-namespace --wait \
		--set persistence.defaultClass=true \
		--set persistence.defaultClassReplicaCount=2
	@echo "=> Configuring Basic Auth and Ingress for Longhorn UI..."
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl apply -f workloads/infra/04-longhorn-secret.yaml && \
	kubectl apply -f workloads/infra/04-longhorn-ingress.yaml
	@echo "=> Longhorn deployed! Map '192.168.122.240 longhorn.suse.local' in your /etc/hosts to access UI (admin/password)."

# Dựng World Monitor
# Đọc secrets từ file .env (AISSTREAM_API_KEY, v.v.) nằm trong repo này.
# Tạo file .env từ .env.example: cp .env.example .env && vi .env
# Điền đầy đủ các key để có trải nghiệm tốt nhất
deploy-worldmonitor:
	@test -f .env || (echo "ERROR: .env file not found. Create one: cp .env.example .env" && exit 1)
	@echo "=> Deploying World Monitor Stack via Helm..."
	set -a && . ./.env && set +a && \
	export KUBECONFIG=$(PWD)/kubeconfig && \
	helm upgrade --install worldmonitor workloads/worldmonitor/worldmonitor-app/deploy/helm/worldmonitor \
		--namespace worldmonitor --create-namespace \
		--set worldmonitor.image.repository=thanhzeus2016/worldmonitor \
		--set worldmonitor.image.tag=latest \
		--set aisRelay.image.repository=thanhzeus2016/worldmonitor-ais-relay \
		--set aisRelay.image.tag=latest \
		--set redisRest.image.repository=thanhzeus2016/worldmonitor-redis-rest \
		--set redisRest.image.tag=latest \
		--set ingress.enabled=true \
		--set ingress.hosts[0].host=monitor.suse.local \
		--set ingress.hosts[0].paths[0].path=/ \
		--set ingress.hosts[0].paths[0].pathType=Prefix \
		--set env.AISSTREAM_API_KEY=$${AISSTREAM_API_KEY}

# Seed dữ liệu vào Redis (BẮT BUỘC sau lần deploy đầu, và sau mỗi lần pod Redis restart)
# Yêu cầu: Node.js 22+ đã cài trên máy host
# Cải tiến: Dùng NodePort để có kết nối ổn định khi tải nặng, thay cho port-forward hay đứt
seed-worldmonitor:
	@echo "=> Exposing redis-rest securely via NodePort to prevent connection resets..."
	@KUBECONFIG=$(PWD)/kubeconfig kubectl patch svc worldmonitor-redis-rest -n worldmonitor -p '{"spec": {"type": "NodePort"}}'
	@sleep 2
	@NODE_PORT=$$(KUBECONFIG=$(PWD)/kubeconfig kubectl get svc worldmonitor-redis-rest -n worldmonitor -o jsonpath='{.spec.ports[0].nodePort}'); \
	NODE_IP=$$(KUBECONFIG=$(PWD)/kubeconfig kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}'); \
	echo "=> Running seed scripts directly against node IP: $$NODE_IP:$$NODE_PORT..."; \
	cd workloads/worldmonitor/worldmonitor-app && \
	UPSTASH_REDIS_REST_URL=http://$$NODE_IP:$$NODE_PORT \
	UPSTASH_REDIS_REST_TOKEN=wm-local-token \
	./scripts/run-seeders.sh
	@echo "=> Seed complete. Reverting redis-rest service to ClusterIP..."
	@KUBECONFIG=$(PWD)/kubeconfig kubectl patch svc worldmonitor-redis-rest -n worldmonitor --type='json' -p='[{"op": "replace", "path": "/spec/type", "value": "ClusterIP"}, {"op": "remove", "path": "/spec/ports/0/nodePort"}]' 2>/dev/null || true
	@echo "=> Done! Reload http://monitor.suse.local to see data."