# terraform-aws-ecs-dynatrace 🚀

[![Terraform](https://img.shields.io/badge/Terraform-%3E%3D%201.3-7B42BC?logo=terraform&logoColor=white)](https://developer.hashicorp.com/terraform)
[![AWS ECS Fargate](https://img.shields.io/badge/AWS-ECS%20Fargate-FF9900?logo=amazonecs&logoColor=white)](https://aws.amazon.com/fargate/)
[![Dynatrace OneAgent](https://img.shields.io/badge/Dynatrace-OneAgent-1496FF?logo=dynatrace&logoColor=white)](https://www.dynatrace.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**English** · [Español](README.es.md)

Infrastructure as code (Terraform) to deploy microservices (`ms-`) and microfrontends (`mfe-`) to **AWS ECS Fargate** on **existing** clusters, with **Dynatrace OneAgent** injected into each task by a sidecar container.

## ✨ Features

- **Observability without touching your image.** A sidecar installs OneAgent in a shared volume; your service loads it with `LD_PRELOAD`.
- **One service per run.** The configuration lives in JSON files; the Terraform code does not change between services.
- **Account agnostic.** ARNs (role, SSM, ECR) are built from the account of the active credentials and the configured region (`aws_region`).
- **Safe deployments.** Circuit breaker with automatic rollback, read-only root filesystem and tasks without a public IP.
- **Well-kept ECR.** Image scanning on push, KMS encryption and a lifecycle policy that keeps the last 10 images.
- **Optional service discovery** with AWS Cloud Map.

## 🏗️ Architecture

```mermaid
flowchart LR
    subgraph task["Task Definition td-{service_name} · Fargate"]
        installer["install-oneagent<br/>essential = false"] -- "oneagent volume" --> app["container-{service_name}<br/>LD_PRELOAD"]
    end

    alb["Existing ALB<br/>HTTPS listener"] --> tg["Target Group<br/>tg-{service_name}"] --> app
    ecr[("ECR")] -- "image" --> app
    ssm[("SSM Parameter Store")] -. "DT_API_URL · DT_PAAS_TOKEN<br/>DT_ONEAGENT_OPTIONS" .-> installer
    ssm -. "td_main_secrets · DT_NETWORK_ZONE<br/>DT_LOGLEVELCON" .-> app
    installer -- "downloads OneAgent" --> dt["Dynatrace"]
    app -- "metrics and traces" --> dt
    installer --> cw[("CloudWatch Logs")]
    app --> cw
    app -. "srv_discovery" .-> cm["Cloud Map"]
```

For each service it creates:

| Resource | Module |
|---|---|
| ECR repository + lifecycle policy | `ecr` |
| CloudWatch log group | `cloudwatch` |
| Target Group + Listener Rule on an existing ALB | `alb` |
| Cloud Map service (optional) | `service-discovery` |
| Task Definition (service + Dynatrace) + ECS Fargate Service | `ecs-fargate-service` |

Separately, the `parameter-store` stack creates SSM parameters in batches.

### 🔭 How OneAgent is injected

1. `install-oneagent` starts first. It uses an image with `sh`, `wget` and `unzip` (`alpine` from ECR Public by default), downloads the PaaS installer and exits:
   `$DT_API_URL/v1/deployment/installer/agent/unix/paas/latest?arch=$ARCH&Api-Token=$DT_PAAS_TOKEN&$DT_ONEAGENT_OPTIONS`
2. The main container waits for the download to finish (`dependsOn: COMPLETE`). It mounts the volume at `/opt/dynatrace/oneagent` and loads the agent with `LD_PRELOAD=/opt/dynatrace/oneagent/agent/lib64/liboneagentproc.so`. In the examples, `LD_PRELOAD` comes as a secret from SSM.
3. The `DT_*` variables come as secrets from SSM Parameter Store:
   - The installer receives `DT_API_URL`, `DT_PAAS_TOKEN` and `DT_ONEAGENT_OPTIONS`, which it uses for the download.
   - The main container receives `DT_NETWORK_ZONE` and `DT_LOGLEVELCON`, which the agent reads at startup. The module adds them by itself; do not put them in `td_main_secrets`.
   - The shared names are in `dynatrace.json`. `DT_ONEAGENT_OPTIONS` is set per service, because front and back use different options.

## ✅ Requirements

**Tools:** Terraform >= 1.3, AWS CLI v2, Docker, `make`, `bash` and `jq`.

**In AWS (already existing):**

- ECS cluster(s), a VPC with private subnets and a security group for the tasks.
- One ALB with an HTTPS (443) listener per cluster.
- The IAM role `ecsTaskExecutionRole`. It is used as both execution role and task role. It needs permissions to read from ECR, write logs (including `logs:CreateLogGroup`) and read SSM (`ssm:GetParameters`, plus `kms:Decrypt` if a `SecureString` uses its own KMS key).
- Internet egress (NAT) from the private subnets, to download OneAgent and the installer image.
- A private Cloud Map namespace, only if you use `srv_discovery`.

**In Dynatrace:** the API URL of your environment and a PaaS token, stored in SSM.

## ⚡ Quick start

```bash
# 1. Replace the placeholders with your account values in:
#    terraform/config/common.json
#    terraform/config/ecs-fargate-service/{clusters,namespaces,dynatrace}.json

# 2. Set temporary AWS credentials (asks for Access Key, Secret Key and Session Token)
make aws-set

# 3. Create the SSM parameters (once); the PaaS token goes as a SecureString
cp terraform/config/parameter-store/example/parameters.json terraform/config/parameter-store/parameters.json
make params-apply
aws ssm put-parameter --name /corporation/dynatrace/paas-token --type SecureString --value '<your-paas-token>'

# 4. Pick the service to deploy from a template
cp terraform/config/ecs-fargate-service/examples/backend-service.json terraform/config/ecs-fargate-service/service.json

# 5. Build and export the image as <service_name>:<ecr_image_tag>
docker build -t ms-example-corporation:0.0.1 .
docker save -o terraform/artifacts/ms-example-corporation-0.0.1.tar ms-example-corporation:0.0.1

# 6. Deploy everything
make ecs-apply
```

`ecs-apply` runs in order: **ecr** (creates the repository and pushes the image), then **alb** (log group, target group and listener rule) and finally **service** (task definition and ECS service).

## 📁 Structure

```text
├── .claude/                          # Claude Code configuration (see below)
├── CLAUDE.md                         # Project context for Claude Code
├── LICENSE                           # MIT
├── Makefile                          # aws-* / ecs-* / params-* targets
├── README.md
├── README.es.md                      # Spanish translation of README.md
└── terraform/
    ├── artifacts/                    # Image exported with docker save (.tar, ignored by git)
    ├── config/                       # Configuration (JSON, no code)
    │   ├── common.json               # Shared tags
    │   ├── ecs-fargate-service/
    │   │   ├── service.json          # ACTIVE service to deploy
    │   │   ├── clusters.json         # Catalog of existing clusters
    │   │   ├── namespaces.json       # Cloud Map namespaces per cluster
    │   │   ├── dynatrace.json        # OneAgent installer and shared SSM parameters
    │   │   └── examples/             # Templates for service.json (backend and frontend)
    │   └── parameter-store/
    │       ├── parameters.json       # SSM parameters (ignored by git)
    │       └── example/              # parameters.json template
    ├── modules/                      # Reusable modules
    │   ├── ecr/
    │   ├── cloudwatch/
    │   ├── alb/
    │   ├── service-discovery/
    │   ├── ecs-fargate-service/      # Task Definition (2 containers) + Service
    │   └── parameter-store/
    └── stacks/                       # Root modules: read config/ and compose the modules
        ├── ecs-fargate-service/
        └── parameter-store/
```

## ⚙️ Configuration

Every value in the repository is a **placeholder** (`corporation`, `vpc-xxxxxxxxxxxxxxxxx`, `<your-environment-id>`, ...). Replace them with your account values.

### `clusters.json`: cluster catalog

```json
{
  "back/example": {
    "cluster_name": "cluster-corporation-back",
    "vpc_id": "vpc-xxxxxxxxxxxxxxxxx",
    "private_subnet_ids": ["subnet-xxxxxxxxxxxxxxxx1", "subnet-xxxxxxxxxxxxxxxx2"],
    "cluster_security_group_id": "sg-xxxxxxxxxxxxxxxx1",
    "alb_name": "alb-corporation-back",
    "alb_listener_port": 443
  }
}
```

The key (`back/example`) is the value of `cluster_to_use` in `service.json`. `namespaces.json` uses the same key for the Cloud Map namespace.

### `dynatrace.json`: OneAgent installer

| Key | Description |
|---|---|
| `installer_image` | Image with `sh`, `wget` and `unzip`. Defaults to `public.ecr.aws/docker/library/alpine:3.23`. |
| `arch` | Installer architecture (`x86`). It must match the task architecture (`X86_64`). |
| `skip_tls_verify` | `true` only if the Dynatrace endpoint (for example an ActiveGate) uses a self-signed certificate. |
| `log_group_name` | Installer log group. It is created automatically on the first start. |
| `ssm_api_url`, `ssm_paas_token`, `ssm_network_zone`, `ssm_log_level_con` | Names of the SSM parameters for `DT_API_URL`, `DT_PAAS_TOKEN`, `DT_NETWORK_ZONE` and `DT_LOGLEVELCON`. |

### `service.json`: the service to deploy

Each key has the prefix of the infrastructure layer it belongs to:

| Prefix | Layer | Examples |
|---|---|---|
| *(no prefix)* | Identity / image | `cluster_to_use`, `service_name`, `ecr_image_tag`, `container_port` |
| `td_` | Task Definition | `td_task_cpu/ram`, `td_main_cpu/ram`, `td_dynatrace_cpu/ram`, `td_main_secrets`, `td_dynatrace_oneagent_options_param` |
| `alb_` | ALB | `alb_path_pattern`, `alb_priority` (optional) |
| `tg_` | Target Group | `tg_health_check_path`, `tg_health_check_interval`, `tg_*_threshold` |
| `srv_` | ECS Service | `srv_discovery` |

- **`service_name`**: `ms-<name>-<organization>` for backend and `mfe-<name>-<organization>` for frontend. It is also the name of the ECR repository and of the Terraform workspace.
- **`td_main_secrets`**: secrets of the main container, in `{ "name", "valueFrom" }` format. `valueFrom` is **only the name** of the SSM parameter (it starts with `/`); the module builds the ARN.
- **`td_main_cpu + td_dynatrace_cpu`** cannot exceed `td_task_cpu`. Terraform checks it before creating the task definition.
- **`srv_discovery`**: `true` registers the service in Cloud Map (`ms-` services do, `mfe-` services do not).

> 💡 `examples/` has ready-made templates (`backend-service.json` and `frontend-service.json`). Copy the right one to `service.json` and adjust the values. The stack always reads `service.json`.

### `common.json`: tags

Tags applied to every resource.

### Region and state

- **Region:** `us-east-1` by default. To change it, set `AWS_REGION` in the `Makefile` and `aws_region` in `terraform/stacks/*/variables.tf`.
- **State:** local, one workspace per service (`terraform.tfstate.d/`, ignored by git). For team work, configure a remote backend (for example S3).

## 🔧 Commands

Run `make help` to see the full list.

| Command | What it does |
|---|---|
| `make aws-set` / `make aws-login` | Configures the AWS CLI / logs in to ECR |
| `make aws-push` | Loads the `.tar` from `terraform/artifacts/` and pushes it to ECR |
| `make ecs-validate` | Validates the configuration without touching AWS |
| `make ecs-plan` | Shows the plan without applying it |
| `make ecs-apply` | Deploys all the service infrastructure |
| `make ecs-status` | Lists the resources in the state |
| `make ecs-destroy` | Destroys the service infrastructure |

## 🔐 Parameter Store

A separate flow for batches of parameters that arrive at different times:

```bash
make params-apply    # creates/updates the parameters in parameters.json
make params-clean    # drops them from the state (they stay in AWS); ready for the next batch
```

Others: `params-plan`, `params-status`, `params-destroy`.

`parameters.json` is **ignored by git**; the template is in `example/`. Format: `{ "parameter_name", "parameter_value" }`, each `parameter_name` unique. This flow only supports `String` and `StringList`; secrets, such as the PaaS token, are created separately as `SecureString` (see [Quick start](#-quick-start)).

## 🛡️ Security

- Do not commit real values: account IDs, VPCs, subnets, security groups, tokens or internal names.
- `parameters.json`, `.env`, `*.tfvars`, `*.tfstate` and the `.tar` files in `artifacts/` are ignored by git.
- The OneAgent download verifies TLS. Turn it off (`skip_tls_verify`) only if your endpoint uses a self-signed certificate.

## 🤖 Claude Code

The repository includes configuration for [Claude Code](https://github.com/anthropics/claude-code):

| Path | Purpose |
|---|---|
| `CLAUDE.md` | Project context: architecture, conventions and rules |
| `.claude/settings.json` | Permissions (asks for confirmation on `apply`, `destroy` and `push`) and hooks |
| `.claude/rules/` | Rules per file type: Terraform and JSON configuration |
| `.claude/agents/security-auditor.md` | Subagent that looks for sensitive data before publishing |
| `.claude/hooks/terraform-fmt.sh` | Runs `terraform fmt` on every edited `.tf` file |
| `.claude/hooks/check-sensitive.sh` | Blocks `git commit` / `git push` if it detects sensitive data |

To also block your own terms (your company name, internal domains), create `.claude/sensitive-patterns.local` with one regular expression per line. That file is ignored by git.

## 🤝 Contributing

Issues and pull requests are welcome. Before opening a PR:

- Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, ...).
- Run `terraform fmt -recursive terraform` and `make ecs-validate`.
- Do not include real values in the configuration: placeholders only.

## 📄 License

[MIT](LICENSE)
