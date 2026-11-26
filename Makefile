
SHELL := /bin/bash

# Do not print "Entering/Leaving directory" on recursive calls
MAKEFLAGS += --no-print-directory

################################################################################
# terraform-aws-ecs-dynatrace
# Deploys services to AWS ECS Fargate with Dynatrace OneAgent (sidecar)
# Requires: terraform >= 1.3, aws cli v2, docker, jq
################################################################################

.PHONY: help aws-set aws-login aws-push \
        ecs-init ecs-validate ecs-plan ecs-ecr ecs-alb ecs-service ecs-apply ecs-status ecs-destroy \
        params-init params-validate params-plan params-apply params-clean params-status params-destroy

# Colors
RESET   = \033[0m
GREEN   = \033[32m
MAGENTA = \033[35m
CYAN    = \033[36m
BOLD    = \033[1m

# ==============================================================================
# Dynamic config from terraform/config/ecs-fargate-service/service.json
# ==============================================================================
ECS_CONFIG        := terraform/config/ecs-fargate-service/service.json
SERVICE_NAME_FULL := $(shell jq -r '.service_name' $(ECS_CONFIG))
SERVICE_TAG       := $(shell jq -r '.ecr_image_tag' $(ECS_CONFIG))

# Artifacts: Docker image exported with `docker save` (input of aws-push)
ARTIFACTS_DIR := terraform/artifacts
ARTIFACT_TAR  := $(ARTIFACTS_DIR)/$(SERVICE_NAME_FULL)-$(SERVICE_TAG).tar

# Terraform stacks (each one reads its config from terraform/config/ via jsondecode)
ECS_DIR := terraform/stacks/ecs-fargate-service
PS_DIR := terraform/stacks/parameter-store

# AWS
AWS_PROFILE  := default
AWS_REGION   := us-east-1
# Account ID: read from the active credentials, once and only when used.
# Can be set by hand: make aws-push AWS_ACCOUNT_ID=<id>
AWS_ACCOUNT_ID ?= $(eval AWS_ACCOUNT_ID := $(shell aws sts get-caller-identity --query Account --output text))$(AWS_ACCOUNT_ID)
AWS_ECR_HOST  = $(AWS_ACCOUNT_ID).dkr.ecr.$(AWS_REGION).amazonaws.com
AWS_ECR_NAME  = $(AWS_ECR_HOST)/$(SERVICE_NAME_FULL):$(SERVICE_TAG)

# Print helpers (one line per step)
define step
@printf '\n$(BOLD)$(CYAN)==> %s$(RESET)\n' "$(1)"
endef

define ok
@printf '$(BOLD)$(GREEN)OK %s$(RESET)\n' "$(1)"
endef

define success
@printf '\n$(BOLD)$(GREEN)============================================================$(RESET)\n'
@printf '$(BOLD)$(GREEN)  %s$(RESET)\n' "$(1)"
@printf '$(BOLD)$(GREEN)============================================================$(RESET)\n'
endef

help:
	$(call step,terraform-aws-ecs-dynatrace - Infrastructure as Code)
	@printf '  aws-set         - Configures the AWS CLI (interactive)\n'
	@printf '  aws-login       - Logs in to AWS ECR\n'
	@printf '  aws-push        - Loads the .tar from terraform/artifacts and pushes it to ECR\n'
	@printf '  ecs-init        - Initializes Terraform and selects the service workspace\n'
	@printf '  ecs-validate    - Validates the configuration (without touching AWS)\n'
	@printf '  ecs-plan        - Shows the service plan without applying it\n'
	@printf '  ecs-ecr         - Deploys ECR and pushes the image\n'
	@printf '  ecs-alb         - Deploys CloudWatch and ALB (Target Group/Rules)\n'
	@printf '  ecs-service     - Deploys the ECS Fargate service and its Task Definition\n'
	@printf '  ecs-apply       - Deploys ALL the infrastructure in sequence\n'
	@printf '  ecs-status      - Lists the service resources in the state\n'
	@printf '  ecs-destroy     - Destroys all the service infrastructure\n'
	@printf '  params-init     - Initializes Terraform for Parameter Store\n'
	@printf '  params-validate - Validates the Parameter Store configuration\n'
	@printf '  params-plan     - Shows the Parameter Store plan without applying it\n'
	@printf '  params-apply    - Creates/updates the parameters in SSM\n'
	@printf '  params-clean    - Drops the parameters from the state (they stay in AWS)\n'
	@printf '  params-status   - Lists the parameters in the state\n'
	@printf '  params-destroy  - Destroys the parameters managed by Terraform\n'

# ==============================================================================
# AWS Targets
# ==============================================================================
aws-set:
	$(call step,Configuring AWS CLI (interactive))
	@printf "AWS Access Key ID: "; IFS= read KID; test -n "$$KID" || { echo "ERROR: missing AWS Access Key ID"; exit 1; }; \
	printf "AWS Secret Access Key: "; stty -echo; IFS= read SK; stty echo; printf "\n"; test -n "$$SK" || { echo "ERROR: missing AWS Secret Access Key"; exit 1; }; \
	printf "AWS Session Token: "; stty -echo; IFS= read ST; stty echo; printf "\n"; test -n "$$ST" || { echo "ERROR: missing AWS Session Token"; exit 1; }; \
	aws configure set aws_access_key_id     "$$KID" --profile "$(AWS_PROFILE)"; \
	aws configure set aws_secret_access_key "$$SK"  --profile "$(AWS_PROFILE)"; \
	aws configure set aws_session_token     "$$ST"  --profile "$(AWS_PROFILE)"; \
	aws configure set region                "$(AWS_REGION)" --profile "$(AWS_PROFILE)"; \
	aws configure set output                "json"  --profile "$(AWS_PROFILE)"
	$(call step,Checking identity)
	@aws sts get-caller-identity --profile "$(AWS_PROFILE)" --output json || true
	$(call ok,AWS CLI configured)

aws-login:
	$(call step,Logging in to AWS ECR)
	@rm -f ~/.docker/config.json
	@aws ecr get-login-password --region '$(AWS_REGION)' | docker login --username AWS --password-stdin $(AWS_ECR_HOST)
	$(call ok,Login OK)

aws-push:
	@test -f $(ARTIFACT_TAR) || { \
		printf '$(BOLD)$(MAGENTA)ERROR: $(ARTIFACT_TAR) does not exist$(RESET)\n'; \
		printf 'Create it with: docker save -o $(ARTIFACT_TAR) $(SERVICE_NAME_FULL):$(SERVICE_TAG)\n'; \
		exit 1; }
	@$(MAKE) aws-login
	$(call step,Loading artifact $(ARTIFACT_TAR))
	@docker load -i $(ARTIFACT_TAR)
	$(call step,Pushing image to ECR)
	@docker tag $(SERVICE_NAME_FULL):$(SERVICE_TAG) $(AWS_ECR_NAME)
	@aws ecr batch-delete-image --repository-name $(SERVICE_NAME_FULL) --image-ids imageTag=$(SERVICE_TAG) >/dev/null 2>&1 || true
	@docker push $(AWS_ECR_NAME)
	@docker rmi $(AWS_ECR_NAME) --force >/dev/null 2>&1 || true
	$(call ok,Image in ECR)

# ==============================================================================
# ECS Targets
# ==============================================================================
ecs-init:
	$(call step,Initializing Terraform and workspace)
	@cd $(ECS_DIR) && terraform init
	@cd $(ECS_DIR) && terraform workspace select $(SERVICE_NAME_FULL) || terraform workspace new $(SERVICE_NAME_FULL)

ecs-validate: ecs-init
	$(call step,Validating configuration)
	@cd $(ECS_DIR) && terraform validate

ecs-plan: ecs-validate
	$(call step,Service plan (not applied))
	@cd $(ECS_DIR) && terraform plan

ecs-ecr: ecs-validate
	$(call step,Deploying ECR)
	@cd $(ECS_DIR) && terraform apply -target=module.ecr
	@$(MAKE) aws-push
	$(call ok,ECR + image ready)

ecs-alb: ecs-validate
	$(call step,Deploying CloudWatch + ALB (Target Group/Rules))
	@cd $(ECS_DIR) && terraform apply -target=module.cloudwatch -target=module.alb
	$(call ok,CloudWatch + ALB ready)

ecs-service: ecs-validate
	$(call step,Deploying ECS Fargate Service + Task Definition)
	@cd $(ECS_DIR) && terraform apply -target=module.ecs_service
	$(call ok,Service deployed)

ecs-apply: ecs-ecr ecs-alb ecs-service
	$(call step,Resources in the state)
	@cd $(ECS_DIR) && terraform state list
	$(call success,Infrastructure applied successfully)

ecs-status: ecs-init
	$(call step,Resources in the state)
	@cd $(ECS_DIR) && terraform state list

ecs-destroy: ecs-init
	$(call step,DESTROYING all the service infrastructure)
	@cd $(ECS_DIR) && terraform destroy
	$(call ok,Infrastructure destroyed)

# ==============================================================================
# Parameter Store Targets
# ==============================================================================
params-init:
	$(call step,Initializing Terraform (Parameter Store))
	@cd $(PS_DIR) && terraform init

params-validate: params-init
	$(call step,Validating configuration (Parameter Store))
	@cd $(PS_DIR) && terraform validate

params-plan: params-validate
	$(call step,Parameter Store plan (not applied))
	@cd $(PS_DIR) && terraform plan

params-apply: params-validate
	$(call step,Applying parameters in SSM)
	@cd $(PS_DIR) && terraform apply
	$(call step,Parameters in the state)
	@cd $(PS_DIR) && terraform state list
	$(call success,Infrastructure applied successfully)

params-clean: params-init
	$(call step,Dropping parameters from the state (they stay in AWS))
	@cd $(PS_DIR) && \
	if terraform state list | grep -q '^module.parameter_store.aws_ssm_parameter.this'; then \
		terraform state rm 'module.parameter_store.aws_ssm_parameter.this'; \
	else \
		printf 'State already empty, nothing to drop.\n'; \
	fi
	$(call ok,Clean workspace - the parameters in AWS stay intact)

params-status: params-init
	$(call step,Parameters in the state)
	@cd $(PS_DIR) && terraform state list

params-destroy: params-init
	$(call step,DESTROYING the managed parameters)
	@cd $(PS_DIR) && terraform destroy
	$(call ok,Parameters destroyed)
