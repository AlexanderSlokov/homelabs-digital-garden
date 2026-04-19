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

# Install k9s with homebrew (preferable)
brew_install_k9s:
	@echo "=> Installing k9s using Homebrew..."
	brew install k9s

k9s:
	export KUBECONFIG=$PWD/kubeconfig
	k9s

# Tháo dỡ toàn bộ
destroy:
	@echo "=> Wiping cluster..."
	terraform destroy -auto-approve
	rm -f inventory.yml kubeconfig
