# Phase 1: App and model

Goal: a model served by an HTTP API, packaged as a container that runs exactly as it will on
AWS Lambda, tested locally.

## What was built

```
MLOps/
├── app/
│   ├── main.py        FastAPI app: GET /health, POST /predict (validated input)
│   ├── model.py       loads the model once and caches it (reused across Lambda invocations)
│   └── handler.py     Mangum adapter, the Lambda entry point
├── training/train.py  trains the model, writes model.joblib and metrics.json
├── tests/
│   ├── conftest.py    trains a throwaway model per test session, wires it into the app
│   ├── test_api.py    health, prediction, input validation (422 on bad input)
│   └── test_model_quality.py   accuracy gate: fails if accuracy < 0.90
├── models/            training output (git-ignored, only .gitkeep is committed)
├── Dockerfile         AWS Lambda Python 3.12 base image, model baked in
├── requirements.txt   runtime dependencies
├── requirements-dev.txt  adds pytest, httpx, ruff, mypy, pre-commit
└── pyproject.toml     ruff, mypy (strict) and pytest config
```

## Steps and commands

All commands run from `C:\Users\Setup\Desktop\MLOps` in PowerShell.

### 1. Virtualenv and dependencies

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
```

### 2. Quality checks

```powershell
.\.venv\Scripts\ruff.exe check .               # lint
.\.venv\Scripts\ruff.exe format --check .      # formatting
.\.venv\Scripts\mypy.exe app training tests    # static types (strict)
.\.venv\Scripts\pytest.exe                     # unit tests + accuracy gate
```

Result: all pass, 5 tests.

### 3. Train the model

```powershell
.\.venv\Scripts\python.exe -m training.train --version local
```

Writes `models/model.joblib` and `models/metrics.json`
(accuracy 0.967, `model_version`, `sklearn_version`).

### 4. Build the image

```powershell
docker build -t iris-lambda:local .
```

`-t iris-lambda:local` names the image `iris-lambda` with tag `local`.
Size on disk is about 1.14 GB (uncompressed; ECR stores it compressed).

### 5. Run the container

```powershell
docker run -d --name iris-test -p 9000:8080 iris-lambda:local
```

- `-d` runs in the background
- `--name iris-test` names the container so it can be removed later
- `-p 9000:8080` maps port 9000 on your PC to port 8080 in the container

### 6. Invoke it

The Lambda Runtime Interface Emulator (built into the AWS base image) listens inside the
container on 8080. From your PC it is:

```
http://localhost:9000/2015-03-31/functions/function/invocations
```

This is the Lambda **Invoke API** path, not your app's routes. Every call is a POST to this
one URL, and the body is a JSON event that describes an HTTP request. The route you want is
inside the event.

Health check:

```powershell
$uri = 'http://localhost:9000/2015-03-31/functions/function/invocations'
$health = '{"version":"2.0","rawPath":"/health","requestContext":{"http":{"method":"GET","path":"/health","sourceIp":"1.1.1.1"}},"headers":{},"isBase64Encoded":false}'
Invoke-RestMethod -Method Post -Uri $uri -Body $health | ConvertTo-Json -Compress
```

Prediction:

```powershell
$bodyJson = '{\"sepal_length\":6.7,\"sepal_width\":3.0,\"petal_length\":5.2,\"petal_width\":2.3}'
$predict = '{"version":"2.0","rawPath":"/predict","requestContext":{"http":{"method":"POST","path":"/predict","sourceIp":"1.1.1.1"}},"headers":{"content-type":"application/json"},"body":"' + $bodyJson + '","isBase64Encoded":false}'
Invoke-RestMethod -Method Post -Uri $uri -Body $predict | ConvertTo-Json -Compress
```

Observed results:

| Request | Result |
|---|---|
| `GET /health` | `statusCode` 200, body `{"status":"ok"}` |
| `POST /predict` (6.7, 3.0, 5.2, 2.3) | 200, `virginica` at 0.907, `model_version: "local"` |

The event shape is a Lambda **Function URL** event (payload format 2.0). Mangum converts it to
a normal ASGI request for FastAPI and converts the response back to
`statusCode`/`body`/`headers`.

### 7. Clean up

```powershell
docker rm -f iris-test
```

## Where the API runs

| Mode | URL | How to call it |
|---|---|---|
| Docker (Lambda emulator) | `localhost:9000/2015-03-31/functions/function/invocations` | POST a Function URL event |
| Plain server | `localhost:8000/health` | Normal HTTP request |
| AWS (Phase 4) | `https://<id>.lambda-url.ap-southeast-2.on.aws/health` | Normal HTTP request |

Plain server (no Docker, no Lambda), with docs UI at `http://localhost:8000/docs`:

```powershell
.\.venv\Scripts\uvicorn.exe app.main:app --reload
```

This needs a trained model in `models/` first (step 3).

## Design decisions

| Decision | Reason |
|---|---|
| Model is a build artifact, not committed | CI trains it, gates it, and bakes it into the image. Code and model get split in Phase 7. |
| Accuracy test as a CI gate | A model below 0.90 must not ship. This is the ML-specific check on top of ordinary tests. |
| `metrics.json` records `model_version` and `sklearn_version` | A pickled model must load under the same scikit-learn version that trained it. Same `requirements.txt` for training and serving. Exact pins come in CI. |
| Model loaded once via `lru_cache` | Lambda reuses a warm container, so later requests skip the load. |
| Strict input validation (Pydantic) | Bad input returns 422 and never reaches the model. |
| Lambda container image, not zip | scikit-learn plus numpy and scipy are large, and the image is identical locally and in AWS. |
| Mangum | Lets one FastAPI codebase run both as a normal server and as a Lambda. |

## Done criteria

- [x] ruff, mypy and pytest pass
- [x] Model trains and reports accuracy
- [x] Docker image builds
- [x] `/health` and `/predict` return 200 through the Lambda emulator

## Known follow-ups

- Pin exact dependency versions for reproducible builds (Phase 2).
- Add an ECR lifecycle rule to keep only the last 2-3 images (Phase 3).
- Replace print-style output with structured JSON logs (Phase 6).
- `TestClient` shows a deprecation warning about `httpx`; harmless for now.
