# AI Weather Forecast App

[![CI](https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App/actions/workflows/ci.yml/badge.svg)](https://github.com/Ujjwalraj1808/AI-Weather-Forecast-App/actions/workflows/ci.yml)

**Live demo:** https://ai-weather-forecast-app.onrender.com


A containerised FastAPI web app showing live weather from [WeatherAPI.com](https://www.weatherapi.com/):
current conditions, the next 24 hours, a multi-day forecast and an experimental ML rain estimate.
Tested, containerised and continuously deployed: every push is linted, tested, security-scanned, built into a Docker image, pushed to GHCR and deployed to Render.
The rain model is trained from two years of real hourly observations (Open-Meteo) every time the image is built, and its held-out scores are published at `/model`.

## Screenshots

| Dashboard | City search |
|---|---|
| ![Dashboard](docs/screenshots/web-dashboard.png) | ![City search](docs/screenshots/web-search.png) |

| Forecast and ML rain estimate | Model scores (`/model`) |
|---|---|
| ![Forecast](docs/screenshots/web-forecast.png) | ![Model](docs/screenshots/web-model.png) |

## Architecture

```mermaid
flowchart LR
    U[Browser<br/>static/index.html + app.js] -->|/search /resolve<br/>/dashboard /model| RL

    subgraph C[Docker container · python:3.12-slim · non-root]
        RL[rate limit<br/>60 req/min per IP] --> API[FastAPI<br/>src/main.py]
        API --> W[src/weather<br/>client · city choice · scenes]
        W --> CACHE[(TTL cache<br/>forecast 10 min<br/>search 24 h)]
        API --> M[src/model<br/>random forest]
        M --> PKL[(rain_model.pkl +<br/>model_metrics.json)]
    end

    CACHE -->|miss · HTTPS · key from WEATHER_API_KEY| WAPI[WeatherAPI.com]
    OM[Open-Meteo archive<br/>2 years · 12 cities] -.->|at image build| PKL
    P[Prometheus or any scraper] -->|GET /metrics| API
    D[Docker HEALTHCHECK] -->|GET /health| API
```

## Features

- **City search with suggestions** showing city, region and country. Typing "Delhi" gives Delhi, India, not Delhi, Canada (see [How a city is chosen](#how-a-city-is-chosen)). When a name is still ambiguous, the app asks you to choose.
- **Use my location** and **Open in Google Maps** (exact coordinates).
- **Current weather, a 24-hour strip and a multi-day forecast** with temperature-range bars.
- **Backgrounds that follow the real sky:** clear day or night, golden hour, cloudy, rain, storm, snow and fog.
- **ML rain estimate** for tomorrow with its probability, trained on real historical observations and shown apart from WeatherAPI's forecast, with the model's held-out scores on the page.
- **Clear errors** for unknown places, invalid keys, quota limits, timeouts and network failures.
- **Responsive and accessible** from 320px phones to desktops, with keyboard support and reduced motion.
- **Observability:** `/health` for container health checks, `/metrics` for Prometheus, `/model` for model provenance and scores.
- **Cost control:** one WeatherAPI call per search (`/dashboard`), a 10-minute forecast cache, and a per-IP rate limit.

## Tech stack

| Area | Tools |
|---|---|
| Backend | Python 3.12, FastAPI, Uvicorn, Requests |
| ML | scikit-learn (random forest), pandas, joblib; training data from Open-Meteo |
| Front end | Plain HTML, CSS and JavaScript (no frameworks) |
| Quality | pytest, ruff |
| Containers | Docker (multi-stage, non-root, HEALTHCHECK), Docker Compose |
| CI/CD | GitHub Actions (SHA-pinned), pip-audit, Trivy, Dependabot, GitHub Container Registry (GHCR), Render |
| Monitoring | prometheus-client |

## Run locally

### With Docker (recommended)

```powershell
Copy-Item .env.example .env      # then put your WeatherAPI key in .env
docker compose up --build -d
docker compose ps                 # wait for STATUS "healthy"
```

Open http://localhost:8000. During the build the image downloads two years of hourly history from Open-Meteo and trains the model, so no data or `.pkl` is committed. The build needs internet and fails if the model does not pass its quality gate.

If port 8000 is already used on your machine, publish on another port (the app inside the container still listens on 8000):

```powershell
$env:HOST_PORT = "8002"; docker compose up --build -d     # then open http://localhost:8002
```

Stop it with `docker compose down`; follow logs with `docker compose logs -f`.

### Without Docker

```powershell
py -3.12 -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements-dev.txt
python -m src.model.data          # downloads data/weather_history.csv from Open-Meteo
python -m src.model.train         # creates rain_model.pkl and model_metrics.json
$env:WEATHER_API_KEY = "your_key"
uvicorn src.main:app --reload
```

The app does not read `.env` itself (Docker Compose does). To reuse your `.env` in PowerShell:

```powershell
Get-Content .env | Where-Object { $_ -match '^\s*[A-Z_]+=' } | ForEach-Object { $n,$v = $_ -split '=',2; Set-Item "env:$($n.Trim())" $v.Trim() }
```

### Tests

```powershell
pytest                            # all WeatherAPI calls are mocked; no key or network needed
ruff check .
docker compose config --quiet     # validates compose without printing your key
```

## CI/CD

```mermaid
flowchart LR
    PR[Pull request] --> L
    PM[Push to main] --> L
    L[lint<br/>ruff] --> T[test<br/>pytest + pip-audit] --> B[build<br/>docker build · trains model<br/>Trivy scan]
    B -->|push to main only| G[(GHCR<br/>:sha and :latest)]
    B -->|push to main only,<br/>after lint + test + build pass| R[deploy<br/>Render deploy hook]
    S[Weekly schedule<br/>Mon 03:17 UTC] --> T2[test] --> RB[rebuild without cache<br/>fresh data · retrain · Trivy] --> G2[(GHCR<br/>:weekly-YYYYMMDD and :latest)] --> R2[deploy<br/>Render]
    DB[Dependabot<br/>weekly] -.->|PRs for pip, actions, docker| PR
```

- **`.github/workflows/ci.yml`**
  - Runs on every pull request and push to `main`, in the order lint → test → build.
  - `test` also runs `pip-audit` against `requirements.txt`, so a dependency with a known vulnerability fails the build.
  - `build` builds the image (which downloads data and trains the model), then scans it with Trivy; any fixable CRITICAL or HIGH finding fails the build.
  - On a push to `main`, it pushes the image to `ghcr.io/ujjwalraj1808/ai-weather-forecast-app` (tagged with the commit SHA and `latest`) and calls the Render deploy hook.
- **`.github/workflows/weekly-retrain.yml`**
  - Runs every Monday, and can also be started by hand from the Actions tab.
  - Rebuilds the image without cache, so the model is retrained on the latest two years of Open-Meteo data, prints the new scores, scans, pushes to GHCR and triggers a Render deploy.
- **Supply chain:** every action is pinned to a full commit SHA, and Dependabot opens weekly PRs for Python packages, actions and the base image.

### One-time setup

1. **Render:** create a Web Service from this repo with the *Docker* runtime.
   - Set `WEATHER_API_KEY` (and optionally `PREFERRED_COUNTRY`) under Environment.
   - Turn auto-deploy off, so deploys come only from CI after the checks pass.
   - Render sets `PORT`; the container listens on it.
2. **Render → Settings → Deploy Hook:** copy the URL.
3. **GitHub → Settings → Secrets and variables → Actions:** add a secret named `RENDER_DEPLOY_HOOK` with that URL.
4. Replace the live demo link at the top of this README with your Render URL.

## Configuration

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `WEATHER_API_KEY` | yes | none | WeatherAPI key. Read only from the environment; never logged or returned. |
| `PREFERRED_COUNTRY` | no | `India` | Tie-breaker when a bare city name matches places in several countries |
| `PORT` | no | `8000` | Port the container listens on |
| `HOST_PORT` | no | `8000` | Docker Compose only: host port the container is published on |
| `MODEL_PATH` | no | `rain_model.pkl` | Where the model is saved and loaded |
| `METRICS_PATH` | no | `model_metrics.json` | Model provenance and scores, served at `/model` |
| `RATE_LIMIT_PER_MINUTE` | no | `60` | Requests per minute per client IP on the weather endpoints |
| `MIN_ROC_AUC` | no | `0.65` | Training fails (and nothing deploys) if the held-out ROC AUC is below this |
| `TRAINING_DATA_PATH` | no | `data/weather_history.csv` | Where `src.model.data` writes the downloaded history |

Never commit `.env`; it is in `.gitignore` and `.dockerignore`.

## API

| Endpoint | Description |
|---|---|
| `GET /health` | Health check used by Docker's `HEALTHCHECK` |
| `GET /metrics` | Prometheus metrics: `http_requests_total` and `http_request_duration_seconds`, labelled by method and route |
| `GET /model` | How the model was trained (data range, cities, sample counts) and its held-out scores |
| `GET /dashboard?city=&days=` | Current conditions, hourly, daily and the rain estimate from **one** WeatherAPI call (what the page uses) |
| `GET /search?q=` | Place suggestions (id, name, region, country, lat, lon) |
| `GET /resolve?q=` | Free text to one exact place (`409` with candidates if ambiguous) |
| `GET /weather?city=` | Current conditions plus the background scene |
| `GET /forecast?city=&days=` | Daily forecast (1–14 days) and the next 24 hours |
| `GET /predict-rain?city=` | ML rain estimate for tomorrow: `rain_expected` and `probability` |

`city` accepts free text ("Delhi, India"), a place id from `/search` (`id:123`) or coordinates (`28.61,77.21`).

Error status codes:

| Status | Meaning |
|---|---|
| 404 | Place not found |
| 409 | Several places match; the response lists them |
| 429 | This app's per-IP rate limit (`Retry-After` header), or WeatherAPI's quota |
| 502 | WeatherAPI error |
| 503 | API key missing or rejected |
| 504 | WeatherAPI timed out |

## How a city is chosen

WeatherAPI's search does not always list every place with a name. On 2026-10-15, searching "Delhi" returned only Delhi, Ontario, Canada, while "Delhi, India" returned Delhi, India. So the app:

1. Searches the name. If nothing in `PREFERRED_COUNTRY` comes back, it also searches "name, PREFERRED_COUNTRY" and merges the results.
2. With a qualifier ("Delhi, India", "London, UK", "Springfield, Missouri"), searches the full text and the name, and keeps matches for that country or region.
3. Prefers exact name matches, and lets `PREFERRED_COUNTRY` break a tie.
4. Asks you to choose if it is still ambiguous ("London", "Springfield").

All requests for one search then use that place's id, so the weather, forecast and ML estimate describe the same place.

## Dynamic backgrounds

`src/weather/scenes.py` maps WeatherAPI's condition code and day/night flag to a scene. Clear skies within 45 minutes of local sunrise or sunset become "golden".

- **Gradients:** each scene is a CSS gradient with CSS-drawn rain, snow, fog or stars. Animation stops when the system asks for reduced motion.
- **Photos (optional):** add licensed photos as `static/img/<scene>.webp` (see `static/img/README.md`). The gradient stays if a photo is missing or fails to load.
- **Fonts:** Bricolage Grotesque and Figtree are self-hosted in `static/fonts/` under the SIL Open Font License.

## The ML estimate

**Question the model answers:** given the weather right now, will at least 1 mm of rain fall tomorrow (the next local calendar day)?

**Data:** `src/model/data.py` downloads two years of hourly observations for 12 cities with different climates (Delhi, Mumbai, Kolkata, Chennai, Bengaluru, Patna, London, Paris, Stockholm, New York, Singapore, Sydney) from the [Open-Meteo historical archive](https://open-meteo.com/en/docs/historical-weather-api) (ERA5 reanalysis, CC BY 4.0). Every third hour becomes one sample; its label is whether the following day's precipitation reached 1 mm.

**Features:** humidity, wind speed, temperature, sea-level pressure, cloud cover and the month (as sine/cosine). These are exactly the values WeatherAPI reports for current conditions, so the live app feeds the model the same kind of input it was trained on.

**Model:** a scikit-learn random forest (`src/model/train.py`), class-balanced, with a fixed seed.

**Honest evaluation:** the newest 20% of dates are held out, so the model is scored on weather it has never seen and on a later period than it trained on. A one-day gap is dropped between the two sets, because the last training day's label is the first test day's rain. The scores and the confusion matrix are written to `model_metrics.json` and served at `/model`; they also include the "always say no rain" baseline so the lift is visible. If the held-out ROC AUC is below `MIN_ROC_AUC`, training raises an error, the Docker build fails and nothing deploys.

**Limits:** it uses one hour's conditions in one place, with no radar, no pressure trend and no forecast model behind it, so it will never match WeatherAPI's forecast. The page labels it as a separate estimate and points to WeatherAPI's chance of rain for planning.

## Known limitations

- **Modest model skill.** In the last audit (held-out 2026-07-04 to 2026-11-26) the random forest scored ROC AUC 0.806 and accuracy 0.727, against 0.495 for "always say no rain". A plain logistic regression on the same features scored 0.794, so most of the signal is simple. Skill varies by city: strong for Mumbai, Patna and Kolkata (AUC 0.89–0.94), weak for New York, Sydney, Singapore and Chennai (AUC 0.59–0.64). Treat it as an experimental estimate. Retraining changes these numbers; `/model` always shows the current ones.
- **Training data is reanalysis, not station readings.** The model learns from ERA5 values but is fed WeatherAPI's live readings, which can differ slightly.
- **No location feature.** The month is a feature but latitude is not, so the same month in the northern and southern hemisphere looks alike to the model. With only 12 training cities, latitude would mostly act as a city label, so it was left out.
- **Training needs internet.** The Docker build downloads data from Open-Meteo, so it cannot run offline.
- **Rate limit trusts proxy headers.** `FORWARDED_ALLOW_IPS="*"` lets the per-IP limit see real client IPs behind Render's proxy, but a client talking to the container directly could spoof `X-Forwarded-For`. Only expose the container behind a trusted proxy.
- **Pinned transitive dependency.** `opentelemetry-api` is pinned in `requirements.txt` because version 1.46.0 breaks FastAPI 0.143.1 (every request returned HTTP 500). Re-run the tests and a Docker build before bumping it.

## Project layout

```
src/main.py              FastAPI app and endpoints
src/metrics.py           Prometheus request metrics
src/cache.py             In-memory TTL cache
src/ratelimit.py         Per-IP rate limit middleware
src/weather/client.py    WeatherAPI client, city choice, parsing, error mapping, caching
src/weather/scenes.py    Condition -> background scene
src/model/data.py        Downloads and labels Open-Meteo history
src/model/train.py       Trains, evaluates on held-out dates, quality gate
src/model/predict.py     Builds features from live conditions and predicts
static/                  index.html, app.js, style.css, fonts/, img/
tests/                   pytest suite (no network)
docs/screenshots/        Screenshots (web app, plus the original desktop version)
.github/                 ci.yml, weekly-retrain.yml, dependabot.yml
Dockerfile               Multi-stage image; downloads data and trains at build time
docker-compose.yml       Local run, reads .env
```

## Project history

<details>
<summary>Version 1 (archived): Tkinter desktop app</summary>

The first version was a Python Tkinter desktop application packaged as a Windows .exe with PyInstaller.
It had the API key hard-coded, no tests, no CI and a rain model trained on 20 invented rows.
It was fully replaced by the web service above; these screenshots are kept only for reference.

| | |
|---|---|
| ![Desktop app 1](docs/screenshots/desktop-app-1.png) | ![Desktop app 2](docs/screenshots/desktop-app-2.png) |
| ![Desktop app 3](docs/screenshots/desktop-app-3.png) | ![Desktop app 4](docs/screenshots/desktop-app-4.png) |

</details>

## Developed by

Ujjwal Raj
