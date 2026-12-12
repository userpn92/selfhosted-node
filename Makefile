# Shortcuts for the server. `make help` lists them.
SHELL := /bin/bash
COMPOSE := docker compose
-include .env
export

.PHONY: help up down pull update ps logs serve restic-user snapshot backup check nc-occ unlock disks

unlock:          ## After a reboot: passphrase, mount the pool, start docker and the services
	./scripts/unlock.sh

disks:           ## Disk health table (ZFS and SMART)
	./scripts/disk-health.sh --report

help:            ## List the commands
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

up:              ## Start all services
	$(COMPOSE) up -d

down:            ## Stop all services
	$(COMPOSE) down

pull:            ## Pull new images
	$(COMPOSE) pull

update: pull     ## Update = snapshot, pull, up (rollback: zfs rollback)
	./scripts/zfs-snapshot.sh pre-update || true
	$(COMPOSE) up -d
	docker image prune -f

ps:              ## Container status
	$(COMPOSE) ps

logs:            ## Logs (make logs S=nextcloud)
	$(COMPOSE) logs -f --tail=100 $(S)

serve:           ## Apply tailscale serve (HTTPS on the tailnet)
	./scripts/tailscale-serve.sh

restic-user:     ## New rest-server user: make restic-user NAME=laptop
	@test -n "$(NAME)" || (echo "NAME=?"; exit 1)
	@mkdir -p $(DATA_ROOT)/restic
	@if [ -f $(DATA_ROOT)/restic/.htpasswd ]; then htpasswd -B $(DATA_ROOT)/restic/.htpasswd $(NAME); \
	 else htpasswd -B -c $(DATA_ROOT)/restic/.htpasswd $(NAME); fi
	@echo "-> repository URL for the client: rest:http://$(NAME):<pass>@$(TS_HOST):8000/$(NAME)"

snapshot:        ## ZFS snapshot now (make snapshot NAME=manual)
	./scripts/zfs-snapshot.sh $(or $(NAME),manual)

backup:          ## Back up the server's own data (DB dumps + restic to the second destination)
	./scripts/server-backup.sh

check:           ## restic check on every repository of the rest-server
	./scripts/restic-maintenance.sh check

nc-occ:          ## Nextcloud occ: make nc-occ ARGS="status"
	$(COMPOSE) exec -u www-data nextcloud php occ $(ARGS)
