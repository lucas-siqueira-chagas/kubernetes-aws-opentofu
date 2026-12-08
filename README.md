# AWS Kubernetes OpenTofu modules

**English** | [Português](README.pt-BR.md)

This project contains two independent OpenTofu modules:

- `modules/eks`: a cluster managed by Amazon EKS, with nodes in private subnets.
- `modules/kubeadm`: a self-managed Kubernetes cluster built with kubeadm on EC2 instances.

Each module creates its own VPC. To restrict public access to the API, set
`admin_cidrs` to the administrators' egress CIDRs (for example,
`["203.0.113.10/32"]`). `environment` is a required variable used in resource
names and tags. Size and availability are set through separate variables.

## Requirements

- OpenTofu >= 1.6
- AWS credentials allowed to create VPC, EC2 and IAM resources, plus the cluster resources
- An AWS region with at least two availability zones

## Examples

`examples/eks` and `examples/kubeadm` are independent OpenTofu root modules.
In each one, copy `terraform.tfvars.example` to `terraform.tfvars`, set the region,
the environment and `admin_cidrs` (replace the example CIDR with your egress IP or
network), and run:

```sh
tofu init
tofu plan
tofu apply
```

Run the commands inside the directory of the chosen example. The examples use
starter capacity values; adjust them through variables for your environment.
For EKS, configure kubeconfig with `aws eks update-kubeconfig --region <region>
--name <cluster_name>`. For kubeadm, connect to the control plane through Session
Manager and use `/etc/kubernetes/admin.conf` to set up an administrative Kubernetes
client.

## EKS node autoscaling with Karpenter

The `modules/eks` module creates the AWS side of [Karpenter](https://karpenter.sh):
the controller IAM role (through EKS Pod Identity), the node role with its access
entry, the SQS interruption queue with its EventBridge rules, and the
`karpenter.sh/discovery` tag on the private subnets and the cluster security group.
The managed node group stays as a fixed base and runs Karpenter itself and CoreDNS.
Karpenter creates and removes the extra nodes as pods become pending.

After `tofu apply`, from a machine that can reach the cluster API:

```sh
aws eks update-kubeconfig --region <region> --name "$(tofu output -raw cluster_name)"
eval "$(tofu output -raw karpenter_helm_command)"
tofu output -raw karpenter_manifests | kubectl apply -f -
```

The chart version (`karpenter_version`) must be compatible with
`kubernetes_version` (see https://karpenter.sh/docs/upgrading/compatibility).
`karpenter_cpu_limit` caps the total vCPUs Karpenter may create.
To use spot, set `karpenter_capacity_types = ["on-demand", "spot"]`; the account
needs the `AWSServiceRoleForEC2Spot` service-linked role.

Before destroying the cluster, delete the NodePool (`kubectl delete nodepool default`)
so Karpenter terminates the instances it created, since they are not part of the
OpenTofu state.

## EKS ingress: ALB + Traefik

External traffic enters through a single ALB, created by the AWS Load Balancer
Controller, which forwards everything straight to the Traefik pod IPs
(`target-type: ip`). Traefik routes to applications through the Gateway API
(`HTTPRoute`), through `IngressRoute`, or through a plain `Ingress`, since it is the
default IngressClass. The module creates the controller IAM role through EKS Pod
Identity, and the policy in `modules/eks/policies/` is the official one for the chart
version in use.

After `tofu apply`, from a machine that can reach the cluster API:

```sh
eval "$(tofu output -raw ingress_install_commands)"
tofu output -raw ingress_manifests | kubectl apply -f -
kubectl apply -f ingress/whoami.yaml   # demo application at /whoami
curl "http://$(kubectl -n traefik get ingress traefik -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')/whoami"
```

The ALB only accepts the CIDRs in `alb_allowed_cidrs`, or those in `admin_cidrs` when
the list is empty. To publish an application, create an `HTTPRoute` that points to
the `traefik-gateway` Gateway (namespace `traefik`, listener `web`), as in
`ingress/whoami.yaml`. Traefik trusts `X-Forwarded-*` headers coming from the VPC, so
applications get the real client IP as the first value of `X-Forwarded-For`.

The Traefik dashboard is at `http://<ALB>/traefik/dashboard/`. It has no
authentication of its own: it is only protected because the ALB security group
accepts just `alb_allowed_cidrs`. If you open the ALB to the internet, protect the
dashboard first with an authentication middleware, or turn off
`ingressRoute.dashboard` in `ingress/traefik-values.yaml`.

Before destroying the cluster, delete the Ingress (`kubectl -n traefik delete ingress traefik`).
The ALB and its security groups are created by the controller, are not part of the
OpenTofu state, and would block the VPC deletion.

## Operational notes

The kubeadm module creates a single control plane, so the control plane is not
highly available. Bootstrap uses Calico and a temporary join token stored in Systems
Manager Parameter Store. The API is reachable through the control plane Elastic IP,
limited to `admin_cidrs`; nodes have no SSH open. Use AWS Systems Manager Session
Manager to administer the instances.

Both modules can incur AWS costs. In particular, EKS, NAT Gateway, Elastic IP, EC2,
EBS volumes and data transfer are billed. The EKS `single_nat_gateway` setting saves
money in smaller environments but reduces egress resilience across zones. Plan
backups, upgrades, monitoring and access before using it in production.
