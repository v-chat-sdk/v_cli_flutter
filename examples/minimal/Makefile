# Use make run-dev DEVICE=<id> or make run-dev DEVICE=web-server.
# Export the literal value; expanding it in a recipe would parse it as code.
override DEVICE := $(value DEVICE)
export DEVICE

.PHONY: run-dev run-staging run-prod build-web-dev build-web-staging build-web-prod

run-dev run-staging run-prod:
	@if [ -z "$$DEVICE" ]; then \
	  printf '%s\n' 'Set DEVICE to one exact ID from flutter devices --machine, or use DEVICE=web-server.' >&2; \
	  exit 64; \
	fi
	vf run $(@:run-%=%) --device="$$DEVICE"

build-web-dev:
	vf build web --env=dev

build-web-staging:
	vf build web --env=staging

build-web-prod:
	vf build web --env=prod
