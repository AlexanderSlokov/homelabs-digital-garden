.PHONY: all cluster infra config destroy clean

all: cluster

# Dựng hạ tầng ảo hóa qua Terraform rồi mới gọi Ansible cấu hình k3s
cluster: infra config

infra:
	@echo "=> Provisioning VMs using Terraform..."
	terraform init
	terraform apply -auto-approve

config:
	@echo "=> Waiting for VMs to become reachable via SSH..."
	cd k3s-ansible && ansible all -i ../inventory.yml -m wait_for_connection -a "timeout=300"
	@echo "=> Waiting for cloud-init to finish its initial setup (zypper installations)..."
	cd k3s-ansible && ansible all -i ../inventory.yml -m raw -a "cloud-init status --wait" -b
	@echo "=> Configuring k3s using Ansible..."
	cd k3s-ansible && ansible-playbook -i ../inventory.yml playbooks/site.yml

# Install k9s (with homebrew preferable)
brew_install:
	@echo "=> Installing administrator tools using Homebrew..."
	brew install k9s kubectl helm

k9s:
	KUBECONFIG=$(PWD)/kubeconfig k9s

# Tháo dỡ toàn bộ
destroy:
	@echo "=> Wiping cluster..."
	terraform destroy -auto-approve
	rm -f inventory.yml kubeconfig

# Dựng MetalLB + Ingress Nginx
# Note: Chúng ta cần tách việc deploy MetalLB ra khỏi việc deploy NGINX-ingress
# Vì MetalLB cần thời gian để nhận diện các node và cấp IP
deploy-infra:
	@echo "=> Deploying MetalLB and Ingress-Nginx..."
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl apply -f workloads/infra/01-metallb-native.yaml && \
	sleep 60 && \
	kubectl apply -f workloads/infra/02-metallb-config.yaml && \
	kubectl apply -f workloads/infra/03-ingress-nginx.yaml

# Dựng World Monitor
deploy-worldmonitor:
	@echo "=> Deploying World Monitor Stack..."
	export KUBECONFIG=$(PWD)/kubeconfig && \
	kubectl apply -f workloads/worldmonitor/01-redis.yaml && \
	kubectl apply -f workloads/worldmonitor/02-app.yaml
