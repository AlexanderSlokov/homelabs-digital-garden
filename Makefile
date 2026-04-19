.PHONY: all cluster infra config destroy clean

all: cluster

# Dựng hạ tầng ảo hóa qua Terraform rồi mới gọi Ansible cấu hình k3s
cluster: infra config

infra:
	@echo "=> Provisioning VMs using Terraform..."
	terraform init
	terraform apply -auto-approve

config:
	@echo "=> Configuring k3s using Ansible..."
	ANSIBLE_HOST_KEY_CHECKING=False ansible-playbook -i inventory.yml k3s-ansible/site.yml

# Tháo dỡ toàn bộ
destroy:
	@echo "=> Wiping cluster..."
	terraform destroy -auto-approve
	rm -f inventory.yml kubeconfig
