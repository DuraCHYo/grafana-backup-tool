# Makefile
.PHONY: build package shell backup restore test logs update_version helm-lint helm-template helm-package

IMAGE_NAME := grafana-backup-tool
IMAGE_TAG := v2.0.0
GRAFANA_URL := http://localhost:3000
GRAFANA_TOKEN := SA_TOKEN
NEW_VERSION := v2.0.0

build:
	docker build -t $(IMAGE_NAME):$(IMAGE_TAG) .

package:
	uv build

shell:
	docker run -it --rm $(IMAGE_NAME):$(IMAGE_TAG) sh

backup:
	docker run --rm \
		-e GRAFANA_URL=$(GRAFANA_URL) \
		-e GRAFANA_TOKEN=$(GRAFANA_TOKEN) \
		-e VERIFY_SSL=False \
		-v $(PWD)/backups:/opt/grafana-backup-tool/_OUTPUT_ \
		$(IMAGE_NAME):$(IMAGE_TAG) save

restore:
	docker run --rm \
		-e GRAFANA_URL=$(GRAFANA_URL) \
		-e GRAFANA_TOKEN=$(GRAFANA_TOKEN) \
		-e VERIFY_SSL=False \
		-v $(PWD)/backups:/opt/grafana-backup-tool/_OUTPUT_ \
		$(IMAGE_NAME):$(IMAGE_TAG) restore $(FILE)

test:
	docker run --rm $(IMAGE_NAME):$(IMAGE_TAG) --help

logs:
	docker run --rm -e LOG_LEVEL=DEBUG $(IMAGE_NAME):$(IMAGE_TAG) save

helm-lint:
	helm lint charts/grafana-backup-tool

helm-template:
	helm template grafana-backup-tool charts/grafana-backup-tool

helm-package:
	helm package charts/grafana-backup-tool -d dist

update_version:
	sed -i '' 's/$(IMAGE_TAG)/$(NEW_VERSION)/g' VERSION
	sed -i '' 's/^version: .*/version: $(NEW_VERSION:v%=%)/' charts/grafana-backup-tool/Chart.yaml
	sed -i '' 's/^appVersion: .*/appVersion: "$(NEW_VERSION)"/' charts/grafana-backup-tool/Chart.yaml
	sed -i '' 's/^| Chart version | `.*` |/| Chart version | `$(NEW_VERSION:v%=%)` |/' charts/grafana-backup-tool/README.md
	sed -i '' 's/^| App version | `.*` |/| App version | `$(NEW_VERSION)` |/' charts/grafana-backup-tool/README.md
	sed -i '' 's/$(IMAGE_TAG)/$(NEW_VERSION)/g' README.md
	sed -i '' 's/^version = ".*"/version = "$(NEW_VERSION:v%=%)"/' pyproject.toml
