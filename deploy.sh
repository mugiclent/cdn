#!/bin/sh
# Called by GitHub Actions via: infisical run -- sh deploy.sh
# All secrets (SEAWEED_DB_USER, SEAWEED_DB_PASSWORD, SEAWEED_DB_NAME,
# S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY, S3_BUCKET) are already in
# the environment, injected by infisical run.
#
# Postgres user and database are created by the db service's init scripts
# (db/init/02-app-users.sh and db/init/03-app-databases.sh).
set -e

# ─── Generate config files from templates ─────────────────────────────────────
# filer.toml and s3.json contain credentials — never committed, always generated.
envsubst < config/filer.toml.template > config/filer.toml
envsubst < config/s3.json.template   > config/s3.json

# ─── Start services ───────────────────────────────────────────────────────────
# Bring up all services. Force-recreate seaweed-filer so it always picks up
# the freshly generated filer.toml — docker compose up -d alone won't restart
# it when only the file content changes (the mount path stays the same).
docker compose up -d --force-recreate seaweed-filer
docker compose up -d
