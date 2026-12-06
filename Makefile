# Dev shortcuts. After any change: `make install` (the binary lives in $(PREFIX)/bin).

SHELL := /bin/bash

PREFIX ?= $(HOME)/.local
BINDIR := $(PREFIX)/bin
BIN    := bin/ec
PKG    := .
# This machine's /usr/bin/go is a custom build that clashes with the mise GOROOT.
GO_BIN ?= $(shell mise which go 2>/dev/null || command -v go)
GO     ?= env -u GOROOT $(GO_BIN)

# Pinned so local and CI run the same linter (needs Go 1.27 export data support).
GOLANGCI_LINT_VERSION := v2.15.0
# The suite spawns real git in throwaway repos, so the runner's own git config
# must not leak in: an ambient `merge.ff=only` turns the fixture's conflicting
# merge into a refusal (non-zero exit, no conflict stages) and the resolver looks
# broken. Same reason scripts/mutate.sh neutralises it.
GIT_ENV := GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
MUTATE_BASE ?= main
COVER_PROFILE ?= coverage.out

.DEFAULT_GOAL := help
.PHONY: help build install uninstall fmt fmt-check vet lint test check all run fixtures smoke smoke-tui tidy clean pre-push hooks init watch-ci coverage coverage-check

help: ## Shows this help
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-11s\033[0m %s\n", $$1, $$2}'

build: ## Builds the binary at bin/ec
	$(GO) build -o $(BIN) $(PKG)

install: build ## Installs bin/ec into PREFIX/bin (default ~/.local/bin; mandatory after changes)
	install -d $(DESTDIR)$(BINDIR)
	install -m 0755 $(BIN) $(DESTDIR)$(BINDIR)/ec

uninstall: ## Deletes the installed binary from PREFIX/bin
	rm -f $(DESTDIR)$(BINDIR)/ec

fmt: ## Runs gofmt over the tree
	gofmt -w $$(find . -name '*.go' -not -path './bin/*')

fmt-check: ## Checks gofmt without writing
	@out="$$(gofmt -l $$(find . -name '*.go' -not -path './bin/*'))"; \
	if [ -n "$$out" ]; then echo "gofmt pending in:"; echo "$$out"; exit 1; fi

vet: ## go vet
	$(GO) vet ./...

lint: fmt-check ## gofmt + golangci-lint (pinned, always via go run)
	$(GO) run github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION) run

test: ## Runs the suite with -race
	$(GIT_ENV) $(GO) test -race -count=1 ./...

check: build lint test smoke ## build + lint + test + acceptance smoke

all: check vet ## check + vet

run: ## Starts the resolver against the current repo
	$(GO) run .

fixtures: ## Regenerates testdata/playground (a repo with many conflicts)
	./scripts/gen-fixtures.sh

smoke-tui: build ## TUI smoke test in tmux against testdata/playground
	@test -d testdata/playground/.git || { echo "testdata/playground is missing - run 'make fixtures'"; exit 1; }
	@tmux kill-session -t ec-smoke 2>/dev/null || true; \
	tmux new-session -d -s ec-smoke -x 200 -y 50 "cd $(CURDIR)/testdata/playground && $(CURDIR)/$(BIN)"; \
	sleep 2; tmux capture-pane -t ec-smoke -p | head -20; \
	tmux send-keys -t ec-smoke Enter; sleep 1; \
	tmux capture-pane -t ec-smoke -p | head -20; \
	tmux kill-session -t ec-smoke 2>/dev/null || true

# Acceptance stage on the built artifact: the CLI contract, both ways. It never
# compiles anything itself, so CI can run it against the file it just built.
smoke: build ## Runs the acceptance smoke on the built binary
	@scripts/smoke.sh $(BIN)

tidy: ## go mod tidy
	$(GO) mod tidy

clean: ## Deletes the build artefacts in bin/
	rm -rf bin

# The local mirror of the CI commit stage, in CI order.
pre-push: ## Runs the CI commit stage locally (build, lint, suite, smoke, coverage)
	@echo "==> build"
	@$(GO) build -o $(BIN) $(PKG)
	@$(GO) build ./...
	@echo "==> gofmt + vet + lint"
	@out="$$(gofmt -l $$(git ls-files '*.go'))"; if [ -n "$$out" ]; then echo "gofmt pending in:"; echo "$$out"; exit 1; fi
	@$(GO) vet ./...
	@$(GO) run github.com/golangci/golangci-lint/v2/cmd/golangci-lint@$(GOLANGCI_LINT_VERSION) run
	@echo "==> test (race + coverage profile)"
	@$(GO) test -race -count=1 -covermode=atomic -coverprofile=$(COVER_PROFILE) ./...
	@echo "==> acceptance smoke"
	@scripts/smoke.sh $(BIN)
	@echo "==> coverage gate"
	@scripts/diff-coverage.sh "$(COVER_PROFILE)" "$(MUTATE_BASE)"
	@echo "pre-push green: commit stage + acceptance + coverage"

hooks: ## Enables the versioned git hooks (core.hooksPath=.githooks)
	@git config core.hooksPath .githooks
	@echo "hooks: core.hooksPath=$$(git config --get core.hooksPath)"

init: ## Sets up a fresh clone (hooks + toolchain + tools)
	@scripts/init.sh

watch-ci: ## Waits for the remote CI verdict (make watch-ci ARGS=123)
	@scripts/watch-ci.sh $(ARGS)

coverage: ## Coverage profile of the whole suite
	@$(GO) test -count=1 -covermode=atomic -coverprofile=$(COVER_PROFILE) ./... > /dev/null

coverage-check: coverage ## Gate: this change's DIFF at 100% (the total is printed, never enforced)
	@scripts/diff-coverage.sh "$(COVER_PROFILE)" "$(MUTATE_BASE)"
