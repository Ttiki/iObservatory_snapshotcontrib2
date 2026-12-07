# ==============================================================================
# iObservatory
#
# Installs and maintains the Docker stack, MediaWiki, and Impact Studio.
# Run "make help" to list available commands.
# ==============================================================================

SHELL := /bin/bash

.DEFAULT_GOAL := help

# ==============================================================================
# CONFIGURATION
# ==============================================================================

DC := docker compose
DC_INSTALL := docker compose -f docker-compose.install.yml

MEDIAWIKI_SERVICE := mediawiki

# Match the mediawiki:1.43 image used by the current Dockerfile.
DEFAULT_EXT_VERSION ?= REL1_43

DOCKER_BUILDER ?= observatory-proxy
BUILD_FLAGS ?=

STUDIO_REPOSITORY ?= https://git.univ-pau.fr/thesis-clement-combier/impactauthoringtool.git

ENV_FILES := \
	.env \
	services/cube/.env \
	services/etl/hop-server/.env \
	services/etl/hop-web/.env \
	services/impact-studio/.env \
	services/mariadb/.env \
	services/mediawiki/.env \
	services/minio/.env \
	services/pga/.env \
	services/pma/.env \
	services/postgres/.env \
	services/strapi/.env

# Environment files may not exist until the first installation.
-include $(ENV_FILES)

# Override inconsistent inherited uppercase/lowercase proxy settings.
PROXY_URL ?= http://cache.univ-pau.fr:3128

export HTTP_PROXY := $(PROXY_URL)
export HTTPS_PROXY := $(PROXY_URL)
export http_proxy := $(PROXY_URL)
export https_proxy := $(PROXY_URL)

# ==============================================================================
# TERMINAL OUTPUT
# ==============================================================================

RESET := \033[0m
BOLD := \033[1m

RED := \033[31m
GREEN := \033[32m
YELLOW := \033[33m
BLUE := \033[34m
MAGENTA := \033[35m
CYAN := \033[36m
WHITE := \033[37m

define header
	@printf "\n$(BOLD)$(CYAN)%s$(RESET)\n\n" "$(1)"
endef

define success
	@printf "  $(GREEN)✔$(RESET) %s\n" "$(1)"
endef

define warning
	@printf "  $(YELLOW)⚠$(RESET) %s\n" "$(1)"
endef

define info
	@printf "  $(BLUE)➜$(RESET) %s\n" "$(1)"
endef

# ==============================================================================
# PLATFORM
# ==============================================================================

UNAME_S := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
	SED_INPLACE := sed -i ''
else
	SED_INPLACE := sed -i
endif

# ==============================================================================
# HELP
# ==============================================================================

.PHONY: help

help: ## Show available commands
	$(call header,iObservatory commands)
	@awk 'BEGIN {FS = ":.*## "}; \
		/^[a-zA-Z0-9_-]+:.*## / { \
			printf "  %-24s %s\n", $$1, $$2 \
		}' $(firstword $(MAKEFILE_LIST))
	@printf "\nExamples:\n"
	@printf "  make install BUILD_FLAGS=--no-cache\n"
	@printf "  make build\n"
	@printf "  make rebuild\n"
	@printf "  make logs\n\n"

# ==============================================================================
# FIRST-TIME INSTALLATION
# ==============================================================================

.PHONY: install studio-source

# Preserve existing source files and local changes when installation is retried.
studio-source:
	@mkdir -p services
	@if [ -d services/impact-studio/.git ]; then \
		printf "Impact Studio repository already exists; keeping existing files.\n"; \
	elif [ -d services/impact-studio ] && \
	     [ -f services/impact-studio/Dockerfile ] && \
	     [ -f services/impact-studio/build.sh ]; then \
		printf "Impact Studio source directory already exists; keeping existing files.\n"; \
	else \
		git clone \
			"$(STUDIO_REPOSITORY)" \
			services/impact-studio; \
	fi

install: ## Install the platform
	$(call header,First-time installation)

	$(call info,Preparing Impact Studio source...)
	@$(MAKE) --no-print-directory studio-source

	$(call info,Initialising environment files...)
	@$(MAKE) --no-print-directory init-env

	$(call info,Generating missing credentials...)
	@$(MAKE) --no-print-directory credentials

	$(call info,Installing MediaWiki extensions...)
	@$(MAKE) --no-print-directory extensions

	$(call info,Building containers...)
	@$(MAKE) --no-print-directory DC="$(DC_INSTALL)" build

	$(call info,Starting installation services...)
	@$(MAKE) --no-print-directory DC="$(DC_INSTALL)" up

	$(call info,Waiting for services...)
	@$(MAKE) --no-print-directory DC="$(DC_INSTALL)" wait

	$(call info,Installing MediaWiki...)
	@$(MAKE) --no-print-directory mediawiki-install

	$(call info,Restoring normal MediaWiki configuration...)
	@$(MAKE) --no-print-directory up

	$(call info,Updating MediaWiki...)
	@$(MAKE) --no-print-directory mediawiki-update

	$(call success,Installation completed successfully)

# ==============================================================================
# ENVIRONMENT
# ==============================================================================

.PHONY: init-env

init-env: ## Create missing .env files from .env.example
	$(call info,Initialising environment files...)
	@find . -type f -name '.env.example' -print0 | \
	while IFS= read -r -d '' example; do \
		target="$${example%.example}"; \
		if [ ! -f "$$target" ]; then \
			cp "$$example" "$$target" || exit 1; \
			printf "  Created %s\n" "$$target"; \
		else \
			printf "  Keeping %s\n" "$$target"; \
		fi; \
	done

# ==============================================================================
# CREDENTIALS
# ==============================================================================

.PHONY: credentials

credentials: ## Generate credentials for existing empty environment entries
	$(call info,Checking secure credentials...)
	@set -e; \
	NEW_ADMIN_PWD=$$(openssl rand -hex 16); \
	NEW_HOP_PWD=$$(openssl rand -hex 16); \
	NEW_SECRET_KEY=$$(openssl rand -hex 32); \
	NEW_UPGRADE_KEY=$$(openssl rand -hex 16); \
	NEW_MEDIAWIKI_DB_PWD=$$(openssl rand -hex 16); \
	NEW_MARIADB_ROOT_PWD=$$(openssl rand -hex 16); \
	NEW_POSTGRES_PWD=$$(openssl rand -hex 16); \
	NEW_PGA_PWD=$$(openssl rand -hex 16); \
	NEW_CUBEJS_DB_PASS=$$(openssl rand -hex 16); \
	NEW_CUBEJS_API_SECRET=$$(openssl rand -hex 32); \
	NEW_CUBEJS_SQL_USER=cube; \
	NEW_CUBEJS_SQL_PASSWORD=$$(openssl rand -hex 16); \
	NEW_STUDIO_DB_PASSWORD=$$(openssl rand -hex 16); \
	NEW_STUDIO_DEPLOY_TOKEN=$$(openssl rand -hex 32); \
	\
	if grep -q '^MEDIAWIKI_ADMIN_PWD=$$' services/mediawiki/.env; then \
		$(SED_INPLACE) \
			"s/^MEDIAWIKI_ADMIN_PWD=.*/MEDIAWIKI_ADMIN_PWD=$$NEW_ADMIN_PWD/" \
			services/mediawiki/.env; \
		printf "  MediaWiki admin password generated\n"; \
	fi; \
	\
	if grep -q '^MEDIAWIKI_SECRET_KEY=$$' services/mediawiki/.env; then \
		$(SED_INPLACE) \
			"s/^MEDIAWIKI_SECRET_KEY=.*/MEDIAWIKI_SECRET_KEY=$$NEW_SECRET_KEY/" \
			services/mediawiki/.env; \
		printf "  MediaWiki secret key generated\n"; \
	fi; \
	\
	if grep -q '^MEDIAWIKI_UPGRADE_KEY=$$' services/mediawiki/.env; then \
		$(SED_INPLACE) \
			"s/^MEDIAWIKI_UPGRADE_KEY=.*/MEDIAWIKI_UPGRADE_KEY=$$NEW_UPGRADE_KEY/" \
			services/mediawiki/.env; \
		printf "  MediaWiki upgrade key generated\n"; \
	fi; \
	\
	if grep -q '^HOP_SERVER_PASS=$$' services/etl/hop-server/.env; then \
		$(SED_INPLACE) \
			"s/^HOP_SERVER_PASS=.*/HOP_SERVER_PASS=$$NEW_HOP_PWD/" \
			services/etl/hop-server/.env; \
		printf "  Hop password generated\n"; \
	fi; \
	\
	if grep -q '^MEDIAWIKI_DB_PWD=$$' services/mediawiki/.env; then \
		$(SED_INPLACE) \
			"s/^MEDIAWIKI_DB_PWD=.*/MEDIAWIKI_DB_PWD=$$NEW_MEDIAWIKI_DB_PWD/" \
			services/mediawiki/.env; \
		printf "  MediaWiki database password generated\n"; \
	fi; \
	\
	if grep -q '^MYSQL_PASSWORD=$$' services/mariadb/.env; then \
		$(SED_INPLACE) \
			"s/^MYSQL_PASSWORD=.*/MYSQL_PASSWORD=$$NEW_MEDIAWIKI_DB_PWD/" \
			services/mariadb/.env; \
		printf "  MariaDB user password generated\n"; \
	fi; \
	\
	if grep -q '^MYSQL_ROOT_PASSWORD=$$' services/mariadb/.env; then \
		$(SED_INPLACE) \
			"s/^MYSQL_ROOT_PASSWORD=.*/MYSQL_ROOT_PASSWORD=$$NEW_MARIADB_ROOT_PWD/" \
			services/mariadb/.env; \
		printf "  MariaDB root password generated\n"; \
	fi; \
	\
	if grep -q '^POSTGRES_PASSWORD=$$' services/postgres/.env; then \
		$(SED_INPLACE) \
			"s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$$NEW_POSTGRES_PWD/" \
			services/postgres/.env; \
		printf "  PostgreSQL password generated\n"; \
	fi; \
	\
	if grep -q '^PGADMIN_DEFAULT_PASSWORD=$$' services/pga/.env; then \
		$(SED_INPLACE) \
			"s/^PGADMIN_DEFAULT_PASSWORD=.*/PGADMIN_DEFAULT_PASSWORD=$$NEW_PGA_PWD/" \
			services/pga/.env; \
		printf "  pgAdmin password generated\n"; \
	fi; \
	\
	if grep -q '^CUBEJS_DB_PASS=$$' services/cube/.env; then \
		$(SED_INPLACE) \
			"s/^CUBEJS_DB_PASS=.*/CUBEJS_DB_PASS=$$NEW_CUBEJS_DB_PASS/" \
			services/cube/.env; \
		printf "  Cube database password generated\n"; \
	fi; \
	\
	if grep -q '^CUBEJS_API_SECRET=$$' services/cube/.env; then \
		$(SED_INPLACE) \
			"s/^CUBEJS_API_SECRET=.*/CUBEJS_API_SECRET=$$NEW_CUBEJS_API_SECRET/" \
			services/cube/.env; \
		printf "  Cube API secret generated\n"; \
	fi; \
	\
	if grep -q '^CUBEJS_SQL_USER=$$' services/cube/.env; then \
		$(SED_INPLACE) \
			"s/^CUBEJS_SQL_USER=.*/CUBEJS_SQL_USER=$$NEW_CUBEJS_SQL_USER/" \
			services/cube/.env; \
		printf "  Cube SQL user generated\n"; \
	fi; \
	\
	if grep -q '^CUBEJS_SQL_PASSWORD=$$' services/cube/.env; then \
		$(SED_INPLACE) \
			"s/^CUBEJS_SQL_PASSWORD=.*/CUBEJS_SQL_PASSWORD=$$NEW_CUBEJS_SQL_PASSWORD/" \
			services/cube/.env; \
		printf "  Cube SQL password generated\n"; \
	fi; \
	\
	if grep -q '^STUDIO_DEPLOY_TOKEN=$$' services/impact-studio/.env; then \
		$(SED_INPLACE) \
			"s/^STUDIO_DEPLOY_TOKEN=.*/STUDIO_DEPLOY_TOKEN=$$NEW_STUDIO_DEPLOY_TOKEN/" \
			services/impact-studio/.env; \
		printf "  Studio deployment token generated\n"; \
	fi; \
	\
	if grep -q '^STUDIO_DB_PASSWORD=$$' services/impact-studio/.env; then \
		$(SED_INPLACE) \
			"s/^STUDIO_DB_PASSWORD=.*/STUDIO_DB_PASSWORD=$$NEW_STUDIO_DB_PASSWORD/" \
			services/impact-studio/.env; \
		printf "  Studio database password generated\n"; \
	fi
	$(call success,Credential check complete)

# ==============================================================================
# MEDIAWIKI EXTENSIONS
# ==============================================================================

.PHONY: extensions

extensions: ## Install missing configured MediaWiki extensions
	$(call info,Installing MediaWiki extensions...)
	@mkdir -p services/mediawiki/extensions
	@while read -r type ext url || [ -n "$$type" ]; do \
		[ -z "$$type" ] && continue; \
		case "$$type" in \#*) continue ;; esac; \
		\
		printf "  %-30s " "$$ext"; \
		\
		if [ -d "services/mediawiki/extensions/$$ext" ]; then \
			printf "already exists\n"; \
		elif [ "$$type" = "gerrit" ]; then \
			git clone \
				--depth 1 \
				--branch "$(DEFAULT_EXT_VERSION)" \
				"https://gerrit.wikimedia.org/r/mediawiki/extensions/$$ext" \
				"services/mediawiki/extensions/$$ext" || exit 1; \
			printf "installed\n"; \
		elif [ "$$type" = "github" ]; then \
			git clone \
				--depth 1 \
				"$$url" \
				"services/mediawiki/extensions/$$ext" || exit 1; \
			printf "installed\n"; \
		else \
			printf "unknown extension source: %s\n" "$$type"; \
			exit 1; \
		fi; \
	done < services/mediawiki/extensions.config
	$(call success,Extension installation complete)

# ==============================================================================
# DOCKER BUILDER
# ==============================================================================

.PHONY: ensure-builder

# BuildKit needs its own proxy for registry requests before Dockerfile RUN steps.
ensure-builder:
	@docker buildx inspect "$(DOCKER_BUILDER)" >/dev/null 2>&1 || \
		docker buildx create \
			--name "$(DOCKER_BUILDER)" \
			--driver docker-container \
			--driver-opt default-load=true \
			--driver-opt "env.HTTP_PROXY=$(HTTP_PROXY)" \
			--driver-opt "env.HTTPS_PROXY=$(HTTPS_PROXY)" \
			--driver-opt "env.http_proxy=$(http_proxy)" \
			--driver-opt "env.https_proxy=$(https_proxy)"
	@docker buildx inspect "$(DOCKER_BUILDER)" --bootstrap

# ==============================================================================
# DOCKER LIFECYCLE
# ==============================================================================

.PHONY: build rebuild up down restart logs status pull clean

build: ensure-builder ## Build Docker images
	$(call info,Building Docker images...)
	@$(DC) build \
		--builder "$(DOCKER_BUILDER)" \
		$(BUILD_FLAGS) \
		--build-arg HTTP_PROXY \
		--build-arg HTTPS_PROXY \
		--build-arg http_proxy \
		--build-arg https_proxy
	$(call success,Docker build complete)

rebuild: ensure-builder ## Rebuild Docker images without cache
	$(call info,Rebuilding Docker images...)
	@$(DC) build \
		--builder "$(DOCKER_BUILDER)" \
		--no-cache \
		$(BUILD_FLAGS) \
		--build-arg HTTP_PROXY \
		--build-arg HTTPS_PROXY \
		--build-arg http_proxy \
		--build-arg https_proxy
	$(call success,Docker rebuild complete)

up: ## Start containers
	@$(DC) up -d
	$(call success,Containers started)

down: ## Stop and remove containers
	@$(DC) down
	$(call success,Containers stopped)

restart: ## Restart containers
	@$(DC) restart
	$(call success,Containers restarted)

logs: ## Follow recent container logs
	@$(DC) logs -f --tail=100

status: ## Show container status
	@$(DC) ps

pull: ## Pull Docker images
	@$(DC) pull

clean: ## Stop containers and remove orphaned containers
	@$(DC) down --remove-orphans
	$(call success,Cleanup complete)

# ==============================================================================
# COMPOSER
# ==============================================================================

.PHONY: composer composer-install

# Forward proxies explicitly because exec does not inherit the host shell environment.
composer: ## Update MediaWiki Composer dependencies
	@$(DC) exec -T \
		-e HTTP_PROXY \
		-e HTTPS_PROXY \
		-e http_proxy \
		-e https_proxy \
		$(MEDIAWIKI_SERVICE) \
		composer update \
			--no-interaction \
			--no-dev \
			--prefer-dist \
			--optimize-autoloader \
			--no-scripts
	$(call success,Composer dependencies updated)

composer-install: ## Install MediaWiki Composer dependencies from the lock file
	@$(DC) exec -T \
		-e HTTP_PROXY \
		-e HTTPS_PROXY \
		-e http_proxy \
		-e https_proxy \
		$(MEDIAWIKI_SERVICE) \
		composer install \
			--no-interaction \
			--no-dev \
			--prefer-dist \
			--optimize-autoloader \
			--no-scripts
	$(call success,Composer dependencies installed)

# ==============================================================================
# MEDIAWIKI
# ==============================================================================

.PHONY: mediawiki-install mediawiki-update

mediawiki-install: ## Initialise the MediaWiki database
	$(call info,Installing MediaWiki...)

	@$(MAKE) --no-print-directory \
		DC="$(DC_INSTALL)" \
		composer-install

	@$(DC_INSTALL) exec -T $(MEDIAWIKI_SERVICE) \
		php maintenance/run.php install \
			--confpath=/tmp \
			--dbtype=mysql \
			--dbserver=mariadb \
			--dbname="$(MEDIAWIKI_DB_NAME)" \
			--dbuser="$(MEDIAWIKI_DB_USER)" \
			--dbpass="$(MEDIAWIKI_DB_PWD)" \
			--scriptpath="" \
			--lang=en \
			--pass="$(MEDIAWIKI_ADMIN_PWD)" \
			"$(OBSERVATORY_NAME)" \
			"admin"

	$(call success,MediaWiki database initialised)

mediawiki-update: ## Update the MediaWiki database schema
	@$(DC) exec -T $(MEDIAWIKI_SERVICE) \
		php maintenance/run.php update --quick
	$(call success,MediaWiki database updated)

# ==============================================================================
# MAINTENANCE
# ==============================================================================

.PHONY: update

update: ## Update images, extensions, dependencies, and MediaWiki
	$(call header,Platform update)

	@$(MAKE) --no-print-directory pull
	@$(MAKE) --no-print-directory extensions
	@$(MAKE) --no-print-directory build
	@$(MAKE) --no-print-directory up
	@$(MAKE) --no-print-directory composer
	@$(MAKE) --no-print-directory mediawiki-update

	$(call success,Platform update complete)

# ==============================================================================
# BACKUPS
# ==============================================================================

.PHONY: backup-mariadb backup-postgres

backup-mariadb: ## Back up the MariaDB application database
	@mkdir -p services/mariadb/backups
	@$(DC) exec -T mariadb sh -c \
		'mariadb-dump \
			-u"$${MARIADB_USER:-$$MYSQL_USER}" \
			-p"$${MARIADB_PASSWORD:-$$MYSQL_PASSWORD}" \
			"$${MARIADB_DATABASE:-$$MYSQL_DATABASE}"' \
		> services/mariadb/backups/backup_$$(date +%F_%H-%M-%S).sql
	$(call success,MariaDB backup created)

backup-postgres: ## Back up the PostgreSQL application database
	@mkdir -p services/postgres/backups
	@$(DC) exec -T postgres sh -c \
		'pg_dump \
			-U"$$POSTGRES_USER" \
			-d"$$POSTGRES_DB"' \
		> services/postgres/backups/backup_$$(date +%F_%H-%M-%S).sql
	$(call success,PostgreSQL backup created)

# ==============================================================================
# DEVELOPMENT
# ==============================================================================

.PHONY: shell

shell: ## Open a shell in the MediaWiki container
	@$(DC) exec $(MEDIAWIKI_SERVICE) bash

.PHONY: wait

wait: ## Wait for MariaDB to accept connections from MediaWiki
	@printf "Waiting for MariaDB"
	@for attempt in $$(seq 1 60); do \
		if $(DC) exec -T $(MEDIAWIKI_SERVICE) php -r \
			'$$socket = @fsockopen("mariadb", 3306, $$errno, $$error, 2); \
			if (!$$socket) { exit(1); } \
			fclose($$socket);' >/dev/null 2>&1; then \
			printf " ready\n"; \
			exit 0; \
		fi; \
		printf "."; \
		sleep 2; \
	done; \
	printf "\nMariaDB is not reachable. Recent database logs:\n"; \
	$(DC) logs --tail=60 mariadb; \
	exit 1