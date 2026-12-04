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
and it is retrained and scored on held-out data every time the Docker image is built.

**Live demo:** https://ai-weather-forecast-app.onrender.com (free tier: the first request after idle time can take about a minute)

<p align="center">
  <img src="docs/screenshots/web-dashboard.png" alt="Dashboard showing current weather, the next 24 hours and the ML rain estimate" width="85%">
</p>

| City search | ML estimate and its scores | Mobile |
|---|---|---|
| <img src="docs/screenshots/web-search.png" alt="City search suggestions for Delhi" width="420"> | <img src="docs/screenshots/web-model.png" alt="Model estimate panel with held-out scores" width="240"> | <img src="docs/screenshots/web-mobile.png" alt="Mobile layout" width="160"> |

## Highlights

- **Honest ML.** Chronological train/test split with a one-day purge gap, a quality gate that fails the build if the model is not good enough, and the real held-out scores (including the "always say no rain" baseline and a confusion matrix) served at `/model`.
- **Sensible city search.** Autocomplete, and ambiguity handling: "Delhi" means Delhi, India rather than Delhi, Canada, while "London" asks you to choose.
- **Frugal with the upstream API.** One WeatherAPI call per search, a 10-minute forecast cache, a 24-hour search cache and a per-IP rate limit.
- **Production habits.** Multi-stage non-root Docker image with a health check, Prometheus metrics, SHA-pinned GitHub Actions, `pip-audit` and Trivy scans, and Dependabot.
- **Tested.** 102 offline tests (no network or API key needed) covering the API, error mapping, caching, rate limiting, city resolution and the ML pipeline.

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
    OM[Open-Meteo archive<br/>2 years, 12 cities] -.->|at image build| PKL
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
| Quality gate | Training raises an error, and the Docker build fails, if the held-out ROC AUC is below `MIN_ROC_AUC` (default 0.65). | `src/model/train.py` |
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

Open http://localhost:8000 (interactive API docs at `/docs`). The first build downloads the training data and trains the model, so it needs internet and takes a couple of minutes.

- Port 8000 busy? `$env:HOST_PORT = "8002"; docker compose up --build -d`
- Logs: `docker compose logs -f`. Stop: `docker compose down`.

### Without Docker

```powershell
py -3.12 -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements-dev.txt
python -m src.model.data             # downloads data/weather_history.csv
python -m src.model.train            # writes rain_model.pkl and model_metrics.json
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
pytest                      # 102 tests, all WeatherAPI calls mocked
ruff check .                # lint
```

## CI/CD

- **`ci.yml`** (pull requests and pushes to `main`): `ruff` -> `pytest` + `pip-audit` -> Docker build (downloads data, trains, applies the quality gate) -> Trivy scan (fails on fixable CRITICAL/HIGH). Pushes to `main` also publish the image to GHCR and trigger a Render deploy.
- **`weekly-retrain.yml`** (Mondays, or manually): rebuilds without cache so the model is retrained on fresh data, scans, publishes and redeploys.
- Every action is pinned to a commit SHA; Dependabot proposes weekly updates for pip, Actions and the base image.

To deploy your own copy: create a Render *Docker* web service, set `WEATHER_API_KEY` (and optionally `PREFERRED_COUNTRY`), turn auto-deploy off, and add the service's deploy-hook URL as the `RENDER_DEPLOY_HOOK` GitHub Actions secret.

## Project structure

```
src/
  main.py             FastAPI app, routes, error handlers
  weather/client.py   WeatherAPI client, city resolution, parsing, error mapping
  weather/scenes.py   Weather condition -> background scene
  model/data.py       Download and label Open-Meteo history
  model/train.py      Train, evaluate on held-out dates, quality gate
  model/predict.py    Live features -> rain probability
  cache.py            In-memory TTL cache
  ratelimit.py        Per-IP sliding-window rate limit
  metrics.py          Prometheus request metrics
static/               Front end (plain HTML, CSS, JavaScript) and self-hosted fonts
tests/                pytest suite (offline)
docs/screenshots/     README images
Dockerfile            Multi-stage build; trains the model at build time
docker-compose.yml    Local run
.github/              CI, weekly retrain, Dependabot
```

## Known limitations

- **Modest model skill.** ROC AUC 0.806 versus 0.794 for a plain logistic regression on the same features. Skill varies by city: strong for Mumbai, Patna and Kolkata (AUC 0.89-0.94), weak for New York, Sydney, Singapore and Chennai (0.59-0.64). It uses one hour of conditions, with no radar or pressure trend, so it will not match a real forecast model. Use WeatherAPI's chance of rain for planning.
- **Training vs. serving data.** The model learns from ERA5 reanalysis but is fed WeatherAPI's live readings, which can differ slightly.
- **No location feature.** Month is a feature, latitude is not, so the same month in the northern and southern hemisphere looks alike. With only 12 training cities, latitude would mostly act as a city label.
- **Forecast length depends on your WeatherAPI plan.** The API accepts `days` up to 14, but the free plan returns 3 days.
- **Training needs internet** (Open-Meteo) and runs during the image build.
- **Rate limit and proxies.** The container trusts `X-Forwarded-For` (`FORWARDED_ALLOW_IPS="*"`) so the per-IP limit works behind Render's proxy. Only expose it directly behind a trusted proxy.
- **Pinned transitive dependency.** `opentelemetry-api` is pinned because 1.46.0 breaks FastAPI 0.143.1 (every request returned HTTP 500). Run the tests and a Docker build before bumping it.

## Credits and license

Weather data: [WeatherAPI.com](https://www.weatherapi.com/). Training data: [Open-Meteo](https://open-meteo.com/) (CC BY 4.0), based on Copernicus ERA5 reanalysis. Fonts: Bricolage Grotesque and Figtree (SIL Open Font License, in `static/fonts/`).

Released under the [MIT License](LICENSE). Built by [Ujjwal Raj](https://github.com/Ujjwalraj1808).
