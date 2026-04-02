# katisha — cdn

SeaweedFS-based CDN for the Katisha platform.
Public files served at `https://cdn.katisha.online`.
S3-compatible API used by services for uploads.

---

## Architecture

SeaweedFS runs as four cooperating containers, all on `katisha-net`:

```
seaweed-master   — cluster coordinator          (internal port 9333)
seaweed-volume   — actual file storage          (internal port 8080)
seaweed-filer    — filesystem layer + postgres  (internal port 8888)
cdn              — S3 gateway (public endpoint) (internal port 8333)
cdn-init         — one-shot: creates bucket + CORS (runs then exits)
```

Nginx proxies `cdn.katisha.online` → `cdn:8333`. No S3 port is exposed
directly to the host.

The filer stores file metadata in the shared postgres cluster via **pgbouncer**
(`pgbouncer:6432` on `katisha-net`) in a dedicated `seaweed_metadata` database.
File content lives in the `seaweed-volume` named volume.

---

## Repository layout

```
cdn/
├── docker-compose.yml
├── deploy.sh                       # called by the pipeline via infisical run
├── config/
│   ├── filer.toml.template         # postgres connection — generated at deploy time
│   ├── s3.json.template            # S3 identity/auth  — generated at deploy time
│   └── cors.json                   # static CORS rules for the bucket
├── .env.example
├── actions.env                     # GitHub Actions secrets reference
└── .github/workflows/deploy.yml
```

`config/filer.toml` and `config/s3.json` are in `.gitignore`. They are
generated from their `.template` counterparts by `deploy.sh` at deploy time
using `envsubst`, so credentials never touch the repository.

---

## Secrets — what lives where

### GitHub Actions secrets (this repo)

Only infrastructure secrets that are needed to reach the server and Infisical:

| Secret | Description |
|---|---|
| `SERVER_HOST` | Server IP or hostname |
| `SERVER_USER` | SSH username |
| `SERVER_SSH_KEY` | Private SSH key |
| `INFISICAL_CLIENT_ID` | Infisical Machine Identity client ID |
| `INFISICAL_CLIENT_SECRET` | Infisical Machine Identity client secret |
| `INFISICAL_PROJECT_ID` | Infisical project ID |

### Infisical — `katisha` project → `dev` → `/cdn`

All app credentials live in Infisical. The deploy pipeline fetches them at
runtime via `infisical run`:

| Key | Description | Also stored in? |
|---|---|---|
| `S3_ACCESS_KEY_ID` | S3 admin access key | — |
| `S3_SECRET_ACCESS_KEY` | S3 admin secret key | — |
| `S3_BUCKET` | Bucket name (e.g. `katisha`) | — |
| `SEAWEED_DB_PASSWORD` | Password for the `seaweedfs` postgres user | Also in **db repo** GitHub secrets as `SEAWEED_DB_PASSWORD` |

**Note on `SEAWEED_DB_PASSWORD`**: this password is set in two places:
- **db repo GitHub secret** — used by the db deploy to run `ALTER USER seaweedfs WITH PASSWORD`
- **Infisical `/cdn`** — used by this deploy to generate `filer.toml`

Both must hold the same value. The `seaweedfs` postgres user and database are
created by the **db service** (`db/init/02-seaweedfs.sql`), not by this pipeline.

The username (`seaweedfs`) and database name (`seaweed_metadata`) are fixed and
hardcoded in `config/filer.toml.template` — they are not secrets.

---

## How deploy.sh works

`deploy.sh` is called wrapped in `infisical run`, so all secrets above are in
the environment. It does two things:

### 1. Config generation

```sh
envsubst < config/filer.toml.template > config/filer.toml
envsubst < config/s3.json.template   > config/s3.json
```

Injects credentials into the config files. Generated files are bind-mounted
read-only into the containers.

### 2. `docker compose up -d`

Starts all services. `cdn-init` runs once after the S3 gateway is healthy —
it creates the bucket (idempotent) and applies CORS from `config/cors.json`.

---

## S3 authentication

`s3.json` defines two identities:

| Identity | Permissions |
|---|---|
| `anonymous` | Read-only on the bucket (public CDN reads, no auth required) |
| `admin` | Full read/write/admin (used by services for uploads) |

---

## Deployment

Push to `main`. Ensure the db service has already been deployed (it provisions
the `seaweedfs` postgres user and `seaweed_metadata` database).

**Never run `docker compose up` directly on the server.** Without Infisical
the config templates won't be generated and the filer will fail to connect.

### Running locally

```bash
cp .env.example .env
export $(cat .env | xargs)
envsubst < config/filer.toml.template > config/filer.toml
envsubst < config/s3.json.template   > config/s3.json
docker compose up -d
```

---

## Connecting from services (upload)

```
endpoint:  http://cdn:8333        (on katisha-net)
accessKey: S3_ACCESS_KEY_ID       (from Infisical at /cdn)
secretKey: S3_SECRET_ACCESS_KEY   (from Infisical at /cdn)
bucket:    S3_BUCKET
region:    us-east-1              (required by AWS SDK, ignored by SeaweedFS)
```

Public read (no auth):
```
https://cdn.katisha.online/<bucket>/<path/to/file>
```
