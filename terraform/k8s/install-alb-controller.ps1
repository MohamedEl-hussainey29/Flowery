$ROLE = terraform output -raw lb_controller_role_arn
$VPC  = terraform output -raw vpc_id
helm repo add eks https://aws.github.io/eks-charts
helm repo update
helm install aws-load-balancer-controller eks/aws-load-balancer-controller -n kube-system `
  --set clusterName=flowery-eks `
  --set vpcId=$VPC `
  --set serviceAccount.name=aws-load-balancer-controller `
  --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$ROLE"
