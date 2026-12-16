# AI Weather Forecast

[![CI](https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App/actions/workflows/ci.yml/badge.svg)](https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App/actions/workflows/ci.yml)
![Python 3.12](https://img.shields.io/badge/python-3.12-3776AB?logo=python&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white)
![Docker](https://img.shields.io/badge/docker-ready-2496ED?logo=docker&logoColor=white)
![scikit-learn](https://img.shields.io/badge/scikit--learn-F7931E?logo=scikitlearn&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

A containerised **FastAPI** weather app with a **machine-learning "will it rain tomorrow?" estimate**.
Live conditions and forecasts come from [WeatherAPI.com](https://www.weatherapi.com/). The rain model is a
random forest trained on two years of real hourly observations from [Open-Meteo](https://open-meteo.com/),
The trained model is committed to the repository, so building the Docker image needs no data download or training; you retrain and re-score it on held-out data with one command whenever you want to refresh it.

**Live demo:** https://ai-weather-forecast-app.onrender.com (free tier: the first request after idle time can take about a minute)

<p align="center">
  <img src="docs/screenshots/web-dashboard.png" alt="Dashboard showing current weather, the next 24 hours and the ML rain estimate" width="85%">
</p>

| City search | ML estimate and its scores | Mobile |
|---|---|---|
| <img src="docs/screenshots/web-search.png" alt="City search suggestions for Delhi" width="420"> | <img src="docs/screenshots/web-model.png" alt="Model estimate panel with held-out scores" width="240"> | <img src="docs/screenshots/web-mobile.png" alt="Mobile layout" width="160"> |

## Highlights

- **Honest ML.** Chronological train/test split with a one-day purge gap, a quality gate that rejects a model that is not good enough, a build-time check that the committed model can be served, and the real held-out scores (including the "always say no rain" baseline and a confusion matrix) served at `/model`.
- **Sensible city search.** Autocomplete, and ambiguity handling: "Delhi" means Delhi, India rather than Delhi, Canada, while "London" asks you to choose.
- **Frugal with the upstream API.** One WeatherAPI call per search, a 10-minute forecast cache, a 24-hour search cache and a per-IP rate limit.
- **Production habits.** Multi-stage non-root Docker image with a health check, Prometheus metrics, SHA-pinned GitHub Actions, `pip-audit` and Trivy scans, and Dependabot.
- **Kubernetes and Terraform.** A Helm chart (probes, resource limits, HPA, ConfigMap, Secret kept out of Git) that CI deploys to a kind cluster on every pull request, and Terraform for an AWS EC2 host, checked with `validate` and `tflint` in CI.
- **Tested.** 105 offline tests (no network or API key needed) covering the API, error mapping, caching, rate limiting, city resolution and the ML pipeline.

## How it works

```mermaid
flowchart LR
    U[Browser<br/>static HTML, CSS, JS] --> RL

    subgraph C[Docker container - python:3.12-slim - non-root]
        RL[rate limit<br/>60 req/min per IP] --> API[FastAPI<br/>src/main.py]
        API --> W[src/weather<br/>client, city choice, scenes]
        W --> CACHE[(TTL cache<br/>forecast 10 min<br/>search 24 h)]
        API --> M[src/model<br/>random forest]
        M --> PKL[(rain_model.pkl<br/>model_metrics.json)]
    end

    CACHE -->|cache miss, HTTPS| WAPI[WeatherAPI.com]
    OM[Open-Meteo archive<br/>2 years, 12 cities] -.->|when you retrain<br/>python -m src.model.train| PKL
    P[Prometheus] -->|GET /metrics| API
    D[Docker HEALTHCHECK] -->|GET /health| API
```

### The ML pipeline

| Step | What happens | Code |
|---|---|---|
| Data | Two years of hourly ERA5 data for 12 cities with different climates (Delhi, Mumbai, Kolkata, Chennai, Bengaluru, Patna, London, Paris, Stockholm, New York, Singapore, Sydney). Every third hour is one sample. | `src/model/data.py` |
| Label | Did the **next local calendar day** have at least 1 mm of precipitation? | `src/model/data.py` |
| Features | Humidity, wind speed, temperature, sea-level pressure, cloud cover, month as sine and cosine. These are the same quantities WeatherAPI reports for current conditions. | `src/model/train.py` |
| Model | scikit-learn `RandomForestClassifier`, class-balanced, fixed seed. | `src/model/train.py` |
| Evaluation | The newest 20% of dates are the test set. One day between train and test is dropped so no training label comes from the test period. | `src/model/train.py` |
| Quality gate | Training raises an error and saves nothing if the held-out ROC AUC is below `MIN_ROC_AUC` (default 0.65). | `src/model/train.py` |
| Build check | The Docker build runs `python -m src.model.check`, which fails if the committed model is missing, was trained for other features, was pickled with another scikit-learn version, or is below the gate. | `src/model/check.py` |
| Serving | The API loads the model at startup and builds features from live WeatherAPI conditions. | `src/model/predict.py` |

Latest held-out results (2026-07-04 to 2026-11-26, 14,016 samples; they change whenever the model is retrained, and `/model` always shows the current ones):

| Accuracy | Precision | Recall | F1 | ROC AUC | "Always no rain" accuracy |
|---|---|---|---|---|---|
| 0.727 | 0.714 | 0.765 | 0.738 | 0.806 | 0.495 |

Confusion matrix: 4776 true negatives, 2168 false positives, 1664 false negatives, 5408 true positives.

The estimate is a separate, experimental feature. See [Known limitations](#known-limitations) before relying on it.

## Quick start

You need a free [WeatherAPI key](https://www.weatherapi.com/).

### Docker (recommended)

```powershell
git clone https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App.git
cd AI-Weather-Forecast-App
Copy-Item .env.example .env          # then put your key in .env
docker compose up --build -d
docker compose ps                    # wait for STATUS "healthy"
```

Open http://localhost:8000 (interactive API docs at `/docs`). The build only installs dependencies and copies the committed model, so it needs no Open-Meteo access and takes about a minute.

- Port 8000 busy? `$env:HOST_PORT = "8002"; docker compose up --build -d`
- Logs: `docker compose logs -f`. Stop: `docker compose down`.

### Without Docker

```powershell
py -3.12 -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements-dev.txt
# rain_model.pkl and model_metrics.json are already in the repository. Only retrain to refresh them:
# python -m src.model.data && python -m src.model.train
$env:WEATHER_API_KEY = "your_key"
uvicorn src.main:app --reload
```

The app reads settings from environment variables only (Docker Compose loads `.env` for you).

## Configuration

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `WEATHER_API_KEY` | yes | none | WeatherAPI key. Read from the environment only; never logged or returned. |
| `PREFERRED_COUNTRY` | no | `India` | Tie-breaker when a bare city name exists in several countries |
| `HOST_PORT` | no | `8000` | Docker Compose only: port published on your machine |
| `PORT` | no | `8000` | Port the container listens on |
| `RATE_LIMIT_PER_MINUTE` | no | `60` | Requests per minute per client IP on the weather endpoints |
| `MIN_ROC_AUC` | no | `0.65` | Minimum held-out ROC AUC; training fails below it |
| `MODEL_PATH`, `METRICS_PATH` | no | `rain_model.pkl`, `model_metrics.json` | Where the model and its scores are saved and loaded |
| `TRAINING_DATA_PATH` | no | `data/weather_history.csv` | Where downloaded history is written |

Never commit `.env`; it is listed in `.gitignore` and `.dockerignore`.

## API

`city` accepts free text (`Delhi, India`), a WeatherAPI place id (`id:2801268`) or coordinates (`28.61,77.21`).

| Endpoint | Description |
|---|---|
| `GET /dashboard?city=&days=` | Current conditions, hourly, daily forecast and rain estimate from **one** WeatherAPI call (what the page uses) |
| `GET /weather?city=` | Current conditions and the background scene |
| `GET /forecast?city=&days=` | Daily forecast (`days` 1-14) and the next 24 hours |
| `GET /predict-rain?city=` | ML estimate for tomorrow |
| `GET /search?q=` | Place suggestions (id, name, region, country, lat, lon) |
| `GET /resolve?q=` | Free text to one exact place |
| `GET /model` | Training data range, sample counts, held-out scores and confusion matrix |
| `GET /health` | Liveness probe used by the Docker `HEALTHCHECK` |
| `GET /metrics` | Prometheus metrics (`http_requests_total`, `http_request_duration_seconds`) |

```console
$ curl "http://localhost:8000/predict-rain?city=Patna"
{"location":"Patna","rain_expected":false,"probability":0.079}
```

| Status | Meaning |
|---|---|
| 404 | Place not found |
| 409 | Several places match; the response lists `candidates` |
| 422 | Invalid parameter (missing city, `days` out of range, query too short) |
| 429 | This app's per-IP rate limit (with `Retry-After`) or WeatherAPI's quota |
| 502 / 504 | WeatherAPI returned an error / did not answer in time |
| 503 | API key missing or rejected by WeatherAPI |

## Testing and quality

```powershell
pip install -r requirements-dev.txt
pytest                      # 105 tests, all WeatherAPI calls mocked
ruff check .                # lint
```

## CI/CD

- **`ci.yml`** (pull requests and pushes to `main`): `ruff` -> `pytest` + `pip-audit` -> Docker build (installs dependencies, copies the committed model and runs the model check) -> Trivy scan (fails on fixable CRITICAL/HIGH). Pushes to `main` also publish the image to GHCR and trigger a Render deploy.
  - **`k8s-e2e`**: builds the image from the commit, starts a throwaway [kind](https://kind.sigs.k8s.io/) cluster, installs the Helm chart, waits for the rollout and calls `/health` through the Kubernetes Service. The Render deploy waits for it to pass.
  - **`terraform`**: `terraform fmt -check`, `terraform validate` and `tflint` (with the AWS ruleset) on `deploy/terraform`. It has no AWS credentials and never plans or applies.
- **`weekly-retrain.yml`** (Mondays, or manually): downloads fresh data and retrains on the GitHub runner (quality gate included), then builds, scans and publishes a GHCR image with that model. It does not redeploy Render, which serves the model committed to the repository.
- Every action is pinned to a commit SHA; Dependabot proposes weekly updates for pip, Actions and the base image.

## Deploying to Render

Render builds the repository's `Dockerfile` directly. The build installs dependencies and copies the committed `rain_model.pkl` and `model_metrics.json`; it does **not** download data or train, so it does not depend on Open-Meteo and finishes quickly.

1. Create a **Web Service**, choose the *Docker* runtime and point it at this repository (branch `main`, root directory empty, `Dockerfile` path `./Dockerfile`).
2. Under *Environment*, set `WEATHER_API_KEY` (required) and optionally `PREFERRED_COUNTRY`. Do not set `PORT`; Render provides it and the container listens on it.
3. Set the health check path to `/health`.
4. Turn *Auto-Deploy* off if you want deployments to come only from CI, then copy the service's *Deploy Hook* URL into the GitHub Actions secret `RENDER_DEPLOY_HOOK`.
5. Deploy. Check `https://<your-service>.onrender.com/health` and `/model`; `/model` shows the `trained_at` and scores of the model being served.

If a Render build fails at the `python -m src.model.check` step, the committed model does not match the code or the pinned scikit-learn version. Retrain it as described below and commit the new files.

## Monitoring and alerts

Prometheus scrapes `/metrics`, Grafana shows a provisioned dashboard and Alertmanager sends alerts to a small logger that stands in for Slack or email.

```bash
docker compose -f docker-compose.yml -f monitoring/docker-compose.yml up -d --build
```

Dashboard: http://localhost:3000/d/weather-app (read-only, no login). Prometheus is on port 9090 and Alertmanager on 9093, all bound to 127.0.0.1.

| Alert | Fires when |
|---|---|
| `AppDown` | Prometheus cannot scrape the app for 1 minute |
| `HighErrorRate` | more than 5% of requests return 5xx for 1 minute |
| `HighLatency` | p95 latency is above 1 second for 2 minutes |

Failure drill: add `-f monitoring/demo-errors.yml` to run the app without an API key, so weather requests return 503 without calling WeatherAPI, then send some requests to `/weather?city=London`. Run `up -d web` without that file to recover, and read the notifications with `logs alert-logger`.

Drill result (local Docker Compose): `HighErrorRate` and `AppDown` both fired and resolved; `HighLatency` has not been triggered live. The rules are unit-tested with `promtool test rules alerts.test.yml`.

![Grafana during the failure drill](docs/grafana-alert-drill.jpg)

## Load test

k6 ramps up to 30 virtual users on `/predict-rain`. A small stub replaces WeatherAPI, so the test spends no API quota; the per-client rate limit is raised for the run.

```bash
F="-f docker-compose.yml -f monitoring/docker-compose.yml -f loadtest/docker-compose.yml"
docker compose $F up -d --build
docker compose $F run --rm k6
```

One run on one container limited to 0.5 CPU and 512 MiB (a laptop, Docker Desktop, 4 minutes):

| Requests | Rate | Failed | Median | p95 | Max |
|---|---|---|---|---|---|
| 3,983 | 16.6/s | 0% | 1.00 s | 2.01 s | 2.7 s |

The p95 threshold of 1 s was crossed and the `HighLatency` alert fired. ### Autoscaling on kind

`bash loadtest/kind-hpa.sh` deploys the chart to a local kind cluster with metrics-server, runs the same k6 script against the Service (without connection reuse, so new pods get traffic) and prints the HPA. Pod limit: 0.5 CPU, CPU target 70%.

| Setup | Requests in 4 min | Rate | Failed | Median | p95 |
|---|---|---|---|---|---|
| 1 pod, HPA off | 1,225 | 5.1/s | 0% | 2.91 s | 8.06 s |
| HPA 1 to 3 pods | 2,543 | 10.6/s | 0% | 0.42 s | 6.7 s |

The HPA went from 1 to 3 pods about a minute into the test and CPU stayed above the target, so 3 replicas were not enough. One run of each, on a laptop where k6 and all pods share one node: compare the two rows with each other, not with the Docker run above. The p95 target of 1 s was not met.

## Kubernetes (Helm) and Terraform

Two more ways to run the same GHCR image, both built only with free tools.

### Helm chart: `deploy/k8s/weather-app`

| Object | What it does |
|---|---|
| Deployment | Rolling update (`maxUnavailable: 0`), readiness and liveness probes on `/health`, CPU and memory requests and limits, non-root user, read-only root filesystem, all Linux capabilities dropped |
| Service | `ClusterIP` on port 80 -> container port 8000 |
| HorizontalPodAutoscaler | 1 to 3 pods at 70% CPU (needs `metrics-server` in the cluster to actually scale) |
| ConfigMap | Non-secret settings: `PREFERRED_COUNTRY`, `RATE_LIMIT_PER_MINUTE` |
| Secret | **Not in the chart.** You create `weather-app-secrets` from your local, gitignored `.env`; the pod reads only `WEATHER_API_KEY` from it |

#### Run it on your machine with kind

You need Docker Desktop, [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation), [Helm](https://helm.sh/docs/intro/install/) and `kubectl` (Docker Desktop ships `kubectl`). Run these in **Git Bash** from the repository root:

```bash
docker build -t weather-app:e2e .
KEEP_CLUSTER=1 bash deploy/k8s/e2e.sh     # creates the cluster, deploys, checks /health
kubectl -n weather port-forward svc/weather-app 8080:80
```

Open http://localhost:8080. The script builds the Secret from `.env` if it exists (otherwise from the `.env.example` placeholders, which is enough for `/health` but not for weather lookups). Delete everything with `kind delete cluster --name weather-e2e`.

Doing it step by step instead:

```bash
kind create cluster --name weather-e2e
kind load docker-image weather-app:e2e --name weather-e2e
kubectl create namespace weather
kubectl -n weather create secret generic weather-app-secrets --from-env-file=.env
helm upgrade --install weather-app deploy/k8s/weather-app -n weather \
  --set image.repository=weather-app --set image.tag=e2e --set image.pullPolicy=Never
kubectl -n weather rollout status deployment/weather-app
```

Leave out the three `--set` flags to pull the published `ghcr.io/ujjwalraj1808/ai-weather-forecast-app:latest` image instead.

### Terraform: `deploy/terraform` (AWS EC2, free-tier sized)

Creates a VPC with one public subnet, an internet gateway and route table, a security group that only opens port 80 (no SSH; shell access is through AWS Systems Manager Session Manager), an IAM role that may read one Parameter Store value, and one Amazon Linux 2023 instance (`t3.micro` by default, IMDSv2 only, encrypted disk). Its user-data installs Docker and runs the GHCR image on port 80.

The WeatherAPI key never goes into Terraform code, variables or state: you store it once in SSM Parameter Store and the instance reads it at boot.

CI runs `fmt`, `validate` and `tflint`. The configuration was also applied once to a real AWS account and destroyed again (results under [What was measured](#what-was-measured)). To apply it yourself (you need an AWS account, the [AWS CLI](https://aws.amazon.com/cli/) and Terraform):

```powershell
aws configure                       # your own access key; stored in ~/.aws, never in this repository
aws ssm put-parameter --region ap-south-1 --name /weather-app/WEATHER_API_KEY --type SecureString --value "<your WeatherAPI key>"

# Once per account: the state bucket and the GitHub OIDC role (see "Remote state and GitHub OIDC")
cd deploy/terraform-bootstrap
terraform init
terraform apply
$bucket = terraform output -raw state_bucket

cd ../terraform
Copy-Item terraform.tfvars.example terraform.tfvars   # optional: region, instance type, your IP
terraform init "-backend-config=bucket=$bucket" "-backend-config=region=ap-south-1"
terraform plan
terraform apply                     # prints app_url; give the first boot a few minutes
terraform destroy                   # when you are done, so nothing keeps running
```

Check that the instance type is *Free tier eligible* for your account before applying (`aws ec2 describe-instance-types --filters Name=free-tier-eligible,Values=true`); free-tier rules depend on when the account was created (on an account created in 2026, `t3.micro` was eligible in `ap-south-1` and `t2.micro` was not), and a public IPv4 address can be billed outside the free tier. `terraform.tfvars` and `*.tfstate` are gitignored.

#### Remote state and GitHub OIDC

- **State** is kept in a versioned, encrypted, non-public S3 bucket, locked with S3's own lock file (`use_lockfile`), so no DynamoDB table is needed. If you have an older local `terraform.tfstate`, add `-migrate-state` to `terraform init` once.
- **CI credentials:** the [Terraform plan](.github/workflows/terraform-plan.yml) workflow (manual run, `main` only) exchanges GitHub's OIDC token for short-lived AWS credentials. No access key is stored in GitHub. The role trusts only this repository's `main` branch and can read what `plan` needs; it cannot create or delete infrastructure.
- **To switch it on:** add the repository variables `AWS_ROLE_ARN` (output `plan_role_arn`) and `TF_STATE_BUCKET` (output `state_bucket`). Until then the job is skipped.

Tried on AWS (ap-south-1) on 2026-12-16:

| Check | Result |
|---|---|
| Bootstrap `apply` | 8 resources created: the bucket with versioning, encryption, public access block and TLS-only policy, the OIDC provider, the role and its policy |
| Lock | two `terraform plan` runs at once: the second stopped with `Error acquiring the state lock`, the first finished |
| [Terraform plan](https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App/actions/runs/49869531891) on `main` | assumed the role through OIDC, read the S3 backend, took and released the lock, `Plan: 13 to add` (nothing is deployed now); job took 23 s |
| Role permissions (`aws iam simulate-principal-policy`) | allowed: `ec2:DescribeInstances`, `iam:GetRole`; denied: `ec2:RunInstances`, `ec2:TerminateInstances`, `iam:CreateRole`, `s3:DeleteBucket` |

The bucket holds no state object yet, because nothing is deployed; the first `apply` writes it. The bootstrap module keeps its own small state on the machine that applied it (gitignored), and the bucket has `prevent_destroy`.

### What was measured

Measured on 2026-12-08 on a Windows 11 laptop with Docker Desktop (not on a server):

| Measurement | Result |
|---|---|
| Container memory at idle (`docker stats`) | 175 MiB; the chart requests 256Mi and limits to 512Mi |
| Image size (`docker images`, Docker Desktop) | 754 MB |
| kind e2e script (`deploy/k8s/e2e.sh`) | Passed; 105 s and 92 s in two full runs, from cluster creation to cluster deletion (kind node image already downloaded) |
| Rollout time in kind, `helm upgrade --install` to all pods ready | 6 s to 12 s over three runs |
| HPA scaling under load | Measured later with `loadtest/kind-hpa.sh`; see [Load test](#load-test) |
| CPU and memory under real traffic | Not measured |
| Terraform on AWS (applied once on 2026-12-09, `ap-south-1`, `t3.micro`) | `apply` created 13 resources in 36 s; `/health` answered 138 s after `apply` started; a city lookup returned live weather with the key read from Parameter Store; port 22 did not answer; `destroy` removed all 13 in 52 s and no instance, VPC, volume or address was left |
| Cost of that AWS run | Not measured (the instance ran about 4 minutes on Free plan credits) |

Each pod keeps its own rate-limit counters and cache in memory, so with several pods a client can make up to `pods x RATE_LIMIT_PER_MINUTE` requests per minute and each pod calls WeatherAPI for its own cache misses.

## GitOps with Argo CD

[`deploy/argocd/application.yaml`](deploy/argocd/application.yaml) tells Argo CD to keep the cluster equal to the Helm chart on `main`, with automatic sync, pruning and self-heal. To release a version, set `image.tag` to a commit SHA in `values.yaml` and merge; a moving tag such as `latest` changes nothing in the manifest.

`bash deploy/argocd/drill.sh` tries this on a local kind cluster, with a git server inside the cluster standing in for GitHub. One run (git polled every 30 s):

| Step | Result |
|---|---|
| First sync | Synced and Healthy after 20 s |
| `replicaCount` 1 to 2 pushed to git | 2 pods ready after 56 s, no `kubectl` used |
| `kubectl scale --replicas=4` by hand | put back to 2 after 4 s |
| Release with an image tag that does not exist | the new pod never started; 2 old pods stayed ready and `/health` answered; Argo CD showed `Progressing` |
| `git revert` of that release | Synced and Healthy on the good image after 41 s |

With auto-sync on, the rollback is a `git revert`: git stays the record of what runs.

## Refreshing the model

The model is retrained on your machine (or the weekly workflow), not during the Docker build:

```powershell
python -m src.model.data      # downloads data/weather_history.csv from Open-Meteo
python -m src.model.train     # trains, scores on held-out dates, writes rain_model.pkl and model_metrics.json
python -m src.model.check     # confirms the new model can be served
pytest
git add rain_model.pkl model_metrics.json
```

Commit the two files and merge to `main`; the next Render deploy serves the new model. Retrain whenever you change `FEATURES` in `src/model/train.py` or bump `scikit-learn` in `requirements.txt`, because a pickled model only loads cleanly with the scikit-learn version that created it. Each retrain adds about 24 MB to the Git history, so refresh deliberately rather than on a schedule.

## Project structure

```
src/
  main.py             FastAPI app, routes, error handlers
  weather/client.py   WeatherAPI client, city resolution, parsing, error mapping
  weather/scenes.py   Weather condition -> background scene
  model/data.py       Download and label Open-Meteo history
  model/train.py      Train, evaluate on held-out dates, quality gate
  model/check.py      Build-time check that the committed model can be served
  model/predict.py    Live features -> rain probability
  cache.py            In-memory TTL cache
  ratelimit.py        Per-IP sliding-window rate limit
  metrics.py          Prometheus request metrics
static/               Front end (plain HTML, CSS, JavaScript) and self-hosted fonts
tests/                pytest suite (offline)
docs/screenshots/     README images
Dockerfile            Multi-stage build; installs dependencies and copies the committed model
rain_model.pkl        Trained model served by the API (committed; see "Refreshing the model")
model_metrics.json    Its held-out scores, served at /model (committed)
docker-compose.yml    Local run
.github/              CI, weekly retrain, Dependabot
deploy/k8s/           Helm chart (weather-app/) and the kind end-to-end test script (e2e.sh)
deploy/terraform/     AWS EC2 host: VPC, security group, IAM role, instance with user-data
deploy/terraform-bootstrap/  S3 state bucket and the GitHub OIDC role
deploy/argocd/        Argo CD Application and the GitOps drill
monitoring/           Prometheus, Alertmanager and Grafana (Docker Compose)
loadtest/             k6 script, stub weather API and the kind autoscaling test
```

## Known limitations

- **Modest model skill.** ROC AUC 0.806 versus 0.794 for a plain logistic regression on the same features. Skill varies by city: strong for Mumbai, Patna and Kolkata (AUC 0.89-0.94), weak for New York, Sydney, Singapore and Chennai (0.59-0.64). It uses one hour of conditions, with no radar or pressure trend, so it will not match a real forecast model. Use WeatherAPI's chance of rain for planning.
- **Training vs. serving data.** The model learns from ERA5 reanalysis but is fed WeatherAPI's live readings, which can differ slightly.
- **No location feature.** Month is a feature, latitude is not, so the same month in the northern and southern hemisphere looks alike. With only 12 training cities, latitude would mostly act as a city label.
- **Forecast length depends on your WeatherAPI plan.** The API accepts `days` up to 14, but the free plan returns 3 days.
- **Retraining needs internet** (Open-Meteo) and is a deliberate step you run yourself; the Docker build does not train.
- **The model is a committed binary** (about 24 MB). It must be retrained and re-committed after changing the features or the scikit-learn version; `src.model.check` and the tests fail if it is stale.
- **Rate limit and proxies.** The container trusts `X-Forwarded-For` (`FORWARDED_ALLOW_IPS="*"`) so the per-IP limit works behind Render's proxy. Only expose it directly behind a trusted proxy.
- **Pinned transitive dependency.** `opentelemetry-api` is pinned because 1.46.0 breaks FastAPI 0.143.1 (every request returned HTTP 500). Run the tests and a Docker build before bumping it.

## Credits and license

Weather data: [WeatherAPI.com](https://www.weatherapi.com/). Training data: [Open-Meteo](https://open-meteo.com/) (CC BY 4.0), based on Copernicus ERA5 reanalysis. Fonts: Bricolage Grotesque and Figtree (SIL Open Font License, in `static/fonts/`).

Released under the [MIT License](LICENSE). Built by [Ujjwal Raj](https://github.com/Ujjwalraj1808).
