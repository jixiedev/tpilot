ECR ?= 343388184567.dkr.ecr.us-west-2.amazonaws.com/wish/tahoepilot
VERSION := $(shell git describe --tags --always --abbrev=8 2> /dev/null || echo "unreleased")
IMAGE_VERSION ?= $(VERSION)
# The tahoepilot node group on app-22-tahoe is amd64 (m5.2xlarge).
PLATFORM ?= linux/amd64
# 1 = bake the RAG embedding + rerank models into the image (default);
# 0 = an image ~4 GB smaller that downloads them at startup (see Dockerfile).
RAG_MODELS ?= 1

# The build context is the repo root (Dockerfile copies the whole project).
.PHONY: docker-build
docker-build:
	@docker buildx build --platform $(PLATFORM) --build-arg RAG_MODELS=$(RAG_MODELS) -f Dockerfile -t $(ECR):$(IMAGE_VERSION) .. --load

.PHONY: docker-login
docker-login:
	@aws ecr get-login-password --region us-west-2 | docker login --username AWS --password-stdin 343388184567.dkr.ecr.us-west-2.amazonaws.com

.PHONY: docker-push
docker-push: docker-login
	@docker push $(ECR):$(IMAGE_VERSION)
