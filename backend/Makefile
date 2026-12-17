.PHONY: build-WarmRouteApiFunction

# SAM invokes this target from CodeUri with ARTIFACTS_DIR set.
build-WarmRouteApiFunction:
	GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -tags lambda.norpc -o "$(ARTIFACTS_DIR)/bootstrap" ./cmd/api

.PHONY: build-WarmRouteReconcileFunction

build-WarmRouteReconcileFunction:
	GOOS=linux GOARCH=arm64 CGO_ENABLED=0 go build -trimpath -tags lambda.norpc -o "$(ARTIFACTS_DIR)/bootstrap" ./cmd/reconcile
