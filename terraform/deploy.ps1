$IP = (curl.exe -s https://checkip.amazonaws.com).Trim()
terraform init
terraform apply -var "key_name=YOUR_KEY" -var "my_ip_cidr=$IP/32"
aws eks update-kubeconfig --name flowery-eks --region us-east-1
kubectl get nodes
