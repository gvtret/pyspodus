COMPOSE = docker compose -f infra/docker-compose.yml --env-file infra/.env

.PHONY: up down restart logs build test shell-% ps

up: submodules
	$(COMPOSE) up -d

down:
	$(COMPOSE) down

restart:
	$(COMPOSE) restart

logs:
	$(COMPOSE) logs -f

logs-%:
	$(COMPOSE) logs -f $*

build:
	$(COMPOSE) build

build-%:
	$(COMPOSE) build $*

ps:
	$(COMPOSE) ps

test:
	cd packages/spodes-contracts && pip install -e . -q && pytest tests/ -v

submodules:
	git submodule update --init --recursive

env:
	@test -f infra/.env || (cp infra/env.example infra/.env && echo "Created infra/.env from env.example — fill in the values")
