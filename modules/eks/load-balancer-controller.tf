# EN-US: IAM for the AWS Load Balancer Controller, which turns Ingress/Service objects into
# ALBs/NLBs. The policy file is the upstream iam_policy.json of the controller release in use;
# refresh it when upgrading the chart. The Helm chart itself is installed separately.
# PT-BR: IAM do AWS Load Balancer Controller, que transforma objetos Ingress/Service em
# ALBs/NLBs. O arquivo de policy é o iam_policy.json oficial da versão do controller em uso;
# atualize-o ao subir a versão do chart. O chart Helm é instalado separadamente.
locals {
  lbc_service_account = "aws-load-balancer-controller"
}

resource "aws_iam_role" "load_balancer_controller" {
  name = "${local.name}-aws-load-balancer-controller"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Principal = { Service = "pods.eks.amazonaws.com" }
    }]
  })

  tags = local.tags
}

resource "aws_iam_role_policy" "load_balancer_controller" {
  name   = "aws-load-balancer-controller"
  role   = aws_iam_role.load_balancer_controller.id
  policy = file("${path.module}/policies/aws-load-balancer-controller.json")
}

resource "aws_eks_pod_identity_association" "load_balancer_controller" {
  cluster_name    = aws_eks_cluster.this.name
  namespace       = "kube-system"
  service_account = local.lbc_service_account
  role_arn        = aws_iam_role.load_balancer_controller.arn
  tags            = local.tags

  depends_on = [aws_eks_addon.pod_identity_agent]
}
