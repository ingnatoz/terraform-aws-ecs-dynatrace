---
paths:
  - "terraform/config/**/*.json"
---

# JSON configuration rules

- Placeholders only. Never real values from an account or company.
  - Organization: `corporation` (`ms-<name>-corporation`, `cluster-corporation-back`, `/corporation/...`).
  - AWS IDs with `x`: `vpc-xxxxxxxxxxxxxxxxx`, `subnet-xxxxxxxxxxxxxxxx1`, `sg-xxxxxxxxxxxxxxxx1`. A hexadecimal ID is treated as real and the hook blocks it.
  - Per-environment values with `<...>`: `<your-environment-id>.live.dynatrace.com`, `<your-network-zone>`, `<db-host>`.
  - Domains: `corporation.local`.
- `service.json` keys have a layer prefix: `td_`, `tg_`, `alb_`, `srv_`. No prefix: identity and image.
- `service.json` and `examples/backend-service.json` have the same keys. If you add a key, add it to both examples.
- `cluster_to_use` must exist in `clusters.json`. With `srv_discovery: true`, also in `namespaces.json`.
- SSM parameters: absolute name starting with `/`. Secrets (tokens) do not go in `parameter-store/example/parameters.json`; they are created separately as `SecureString`.
- Keep the JSON valid (no comments or trailing commas) and indented with 2 spaces.
