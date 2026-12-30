unexport NAV_TARGET RUN_KIND
compose := docker compose -f docker/compose.yaml
service := anthropic-adapted-navigation
.DEFAULT_GOAL := help
.PHONY: help build replay live logs shell down test check clean clean-all
help:
	@echo 'See README.md for available commands and usage examples.'
build:
	$(compose) build $(service)
replay:
	env -u ANTHROPIC_API_KEY MODE=replay INTERNAL=false $(compose) up --build -d --wait $(service)
	@echo "Open http://127.0.0.1:$${ADAPTED_NAVIGATION_PORT:-8080} for manual control or Run Demo."
live:
	@test -n "$$ANTHROPIC_API_KEY" || { echo 'Export ANTHROPIC_API_KEY before make live.'; exit 1; }
	@echo 'WARNING: Live incidents can automatically trigger paid Anthropic API requests. Starting Live replaces the current session.'
	@printf '%s\n' 'services:' '  $(service):' '    environment:' '      - ANTHROPIC_API_KEY' | MODE=live INTERNAL=false $(compose) -f - up --build -d --wait $(service)
logs:
	$(compose) logs -f $(service)
shell:
	@$(compose) exec $(service) sh || { echo 'Start make replay or make live first.'; exit 1; }
down:
	$(compose) rm -sfv $(service)
test check:
	env -u ANTHROPIC_API_KEY NAV_TARGET=tests RUN_KIND=test MODE=replay INTERNAL=true \
	    $(compose) -p $${COMPOSE_PROJECT_NAME:-scalicon-erlang-ai-cookbook}-navigation-tests \
	    run --build --rm --no-deps -T $(service) sh $(if $(filter check,$@),check,start).sh
clean clean-all: down
	@for tag in runtime tests; do \
	    image=scalicon/$(service):$$tag; \
	    if docker image inspect --format '{{.Id}}' $$image >/dev/null 2>&1; then docker image rm $$image || exit 1; fi; \
	done
