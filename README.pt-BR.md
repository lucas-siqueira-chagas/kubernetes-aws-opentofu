# Módulos OpenTofu para Kubernetes na AWS

[English](README.md) | **Português**

Este projeto contém dois módulos OpenTofu independentes:

- `modules/eks`: cluster gerenciado pelo Amazon EKS, com nodes em sub-redes privadas.
- `modules/kubeadm`: cluster Kubernetes autogerenciado via kubeadm em instâncias EC2.

Cada módulo cria sua própria VPC. Para restringir o acesso público à API, informe
`admin_cidrs` com os CIDRs de saída dos administradores (por exemplo,
`["203.0.113.10/32"]`). `environment` é uma variável obrigatória e é usada na
nomenclatura e nas tags; tamanho e disponibilidade são configurados por variáveis
separadas.

## Requisitos

- OpenTofu >= 1.6
- Credenciais AWS com permissões para criar VPC, EC2, IAM e os recursos do cluster
- Região AWS com pelo menos duas zonas de disponibilidade

## Exemplos

Os diretórios `examples/eks` e `examples/kubeadm` são raízes OpenTofu independentes.
Em cada um, copie `terraform.tfvars.example` para `terraform.tfvars`, ajuste região,
ambiente e `admin_cidrs` (troque o CIDR de exemplo pelo seu IP/rede de saída), e
execute:

```sh
tofu init
tofu plan
tofu apply
```

Execute os comandos dentro do diretório do exemplo escolhido. Os exemplos usam
valores de capacidade iniciais; ajuste-os por variáveis conforme o ambiente.
No EKS, configure o kubeconfig com `aws eks update-kubeconfig --region <região>
--name <cluster_name>`. No kubeadm, acesse o control plane por Session Manager e
consulte `/etc/kubernetes/admin.conf` para configurar um cliente Kubernetes
administrativo.

## Autoscaling de nodes no EKS com Karpenter

O módulo `modules/eks` cria a parte AWS do [Karpenter](https://karpenter.sh): a role
IAM do controller (via EKS Pod Identity), a role dos nodes com sua access entry, a
fila SQS de interrupções com as regras do EventBridge e a tag `karpenter.sh/discovery`
nas sub-redes privadas e no security group do cluster. O managed node group continua
existindo como base fixa e roda o próprio Karpenter e o CoreDNS. Os nodes extras são
criados e removidos pelo Karpenter conforme houver pods pendentes.

Depois do `tofu apply`, a partir de uma máquina com acesso à API do cluster:

```sh
aws eks update-kubeconfig --region <região> --name "$(tofu output -raw cluster_name)"
eval "$(tofu output -raw karpenter_helm_command)"
tofu output -raw karpenter_manifests | kubectl apply -f -
```

A versão do chart (`karpenter_version`) precisa ser compatível com
`kubernetes_version` (consulte https://karpenter.sh/docs/upgrading/compatibility).
`karpenter_cpu_limit` limita o total de vCPUs que o Karpenter pode criar.
Para usar spot, defina `karpenter_capacity_types = ["on-demand", "spot"]`; a
conta precisa ter a service-linked role `AWSServiceRoleForEC2Spot`.

Antes de destruir o cluster, apague o NodePool (`kubectl delete nodepool default`)
para que o Karpenter encerre as instâncias que criou, pois elas não fazem parte do
estado do OpenTofu.

## Entrada de tráfego no EKS: ALB + Traefik

O tráfego externo entra por um único ALB, criado pelo AWS Load Balancer Controller, que
encaminha tudo direto para os IPs dos pods do Traefik (`target-type: ip`). O Traefik roteia
para as aplicações pela Gateway API (`HTTPRoute`), por `IngressRoute` ou por `Ingress` comum,
já que ele é o IngressClass padrão. O módulo cria a role IAM do controller via EKS Pod
Identity, e a policy em `modules/eks/policies/` é a oficial da versão do chart em uso.

Depois do `tofu apply`, a partir de uma máquina com acesso à API do cluster:

```sh
eval "$(tofu output -raw ingress_install_commands)"
tofu output -raw ingress_manifests | kubectl apply -f -
kubectl apply -f ingress/whoami.yaml   # aplicação de demonstração em /whoami
curl "http://$(kubectl -n traefik get ingress traefik -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')/whoami"
```

O ALB só aceita os CIDRs de `alb_allowed_cidrs`, ou os de `admin_cidrs` se a lista estiver
vazia. Para publicar uma aplicação, crie um `HTTPRoute` que aponte para o Gateway
`traefik-gateway` (namespace `traefik`, listener `web`), como em `ingress/whoami.yaml`.
O Traefik confia nos headers `X-Forwarded-*` vindos da VPC, então as aplicações recebem o IP
real do cliente como primeiro valor de `X-Forwarded-For`.

O dashboard do Traefik fica em `http://<ALB>/traefik/dashboard/`. Ele não tem autenticação
própria: só fica protegido porque o security group do ALB aceita apenas `alb_allowed_cidrs`.
Se abrir o ALB para a internet, proteja o dashboard antes, com um middleware de autenticação,
ou desligue `ingressRoute.dashboard` em `ingress/traefik-values.yaml`.

Antes de destruir o cluster, apague o Ingress (`kubectl -n traefik delete ingress traefik`).
O ALB e seus security groups são criados pelo controller, não fazem parte do estado do
OpenTofu e impediriam a remoção da VPC.

## Considerações operacionais

O módulo kubeadm cria um único control plane, portanto não oferece alta
disponibilidade do plano de controle. O bootstrap usa Calico e um token de junção
temporário guardado no Systems Manager Parameter Store. A API fica acessível pelo
Elastic IP do control plane, limitada a `admin_cidrs`; nodes não têm SSH aberto.
Use AWS Systems Manager Session Manager para administração das instâncias.

Ambos os módulos podem incorrer em custos AWS. Em particular, EKS, NAT Gateway,
Elastic IP, EC2, volumes EBS e transferência de dados são cobrados. A configuração
`single_nat_gateway` do EKS economiza em ambientes menores, mas reduz a resiliência
de saída entre zonas. Planeje backups, upgrades, monitoramento e acesso antes de
usar em produção.
