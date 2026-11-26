---
paths:
  - "terraform/**/*.tf"
---

# Terraform rules

- Each module has exactly `main.tf`, `variables.tf`, `outputs.tf` and `versions.tf`.
- `versions.tf`: `required_version = ">= 1.3.0"` and provider `hashicorp/aws` `>= 4.0.0`. The `provider` block goes only in the stacks.
- Every variable and every output has a `description` in English. Variables have a `type`.
- Modules do not read files: they get everything through variables. Reading `terraform/config/*.json` happens only in `terraform/stacks/`.
- No hardcoded account IDs, regions or ARNs: use `data.aws_caller_identity`, `var.aws_region` and SSM parameter names (the module builds the ARN).
- AWS resource names derive from `service_name` with the existing prefixes: `tg-`, `td-`, `srv-`, `sd-`, `container-`.
- A new key in `service.json` is read in the stack (`local.config["..."]`) and passed to the module as a variable. Use `try(..., default)` if it is optional.
- Check assumptions with `validation` or `precondition` instead of comments.
- After editing, the code must pass `terraform fmt` and `terraform validate`.
