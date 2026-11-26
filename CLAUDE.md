# CLAUDE.md

Terraform to deploy services to **AWS ECS Fargate** (existing clusters) with **Dynatrace OneAgent** injected by a sidecar container. One service per run. Full usage is in `README.md`.

**Public** repository: every example value is a placeholder.

## Architecture

- `terraform/config/`: JSON configuration, no code. The stacks read it with `jsondecode(file(...))`; `.tfvars` are not used.
  - `common.json`: tags for every resource.
  - `ecs-fargate-service/service.json`: active service, copied from `examples/`.
  - `ecs-fargate-service/clusters.json`: cluster catalog. `cluster_to_use` picks one (`back/<x>`, `front/<x>`).
  - `ecs-fargate-service/namespaces.json`: Cloud Map namespace per cluster (back only).
  - `ecs-fargate-service/dynatrace.json`: installer image and shared Dynatrace SSM names.
  - `parameter-store/parameters.json`: ignored by git; template in `example/`.
- `terraform/stacks/<stack>/`: root modules. They read the config and compose the modules.
- `terraform/modules/<module>/`: reusable. They do not read JSON files; everything comes through variables.
- `Makefile`: entry point (`make help`). The Terraform workspace is the `service_name`.

`make ecs-apply` applies in order: `module.ecr` + image push, then `module.cloudwatch` + `module.alb`, then `module.ecs_service`.

## Conventions

- `service.json` keys have a layer prefix: `td_` task definition, `tg_` target group, `alb_` listener rule, `srv_` ECS service. No prefix: identity and image.
- `service_name`: `ms-<name>-<org>` (backend) or `mfe-<name>-<org>` (frontend). AWS resources use fixed prefixes: `tg-`, `td-`, `srv-`, `sd-`, `container-`.
- SSM values in the config are parameter names (they start with `/`). The module builds the ARN with the current account and `aws_region`; do not hardcode account IDs or regions.
- `td_main_cpu + td_dynatrace_cpu <= td_task_cpu`: a `precondition` checks it.
- Everything is in English (code, `description`, comments and docs) except `README.es.md`, the Spanish translation of `README.md`. Keep both READMEs in sync.

## Commands

- `terraform fmt -recursive terraform`: formatting. The `terraform-fmt.sh` hook runs it on every edited `.tf` file.
- `make ecs-validate` / `make params-validate`: validation without changes in AWS.
- `make ecs-plan` / `make params-plan`: plan against AWS (needs credentials).

## Rules

- Do not run `terraform apply`, `terraform destroy`, `terraform state rm`, `make aws-push` or `git push` without explicit confirmation from the user.
- Never write real data: account IDs, VPC/subnet/SG IDs, internal cluster or ALB names, domains, emails or tokens. Use the repo placeholders: `corporation`, `vpc-xxxxxxxxxxxxxxxxx`, `/corporation/...`, `<your-...>`.
- Commits follow Conventional Commits in English (`feat:`, `fix:`, `docs:`, `refactor:`, `build:`, `chore:`): atomic, imperative, subject of 72 characters at most.
- Before publishing, run the `security-auditor` subagent. The `check-sensitive.sh` hook blocks `git commit` and `git push` if it detects sensitive data.
