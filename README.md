# MLOps on AWS (free-tier edition)

Iris classifier served by FastAPI on AWS Lambda (container image), deployed with
Terraform and GitHub Actions (OIDC).

## Local development

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m training.train        # writes models/model.joblib
.\.venv\Scripts\pytest.exe
.\.venv\Scripts\ruff.exe check .
.\.venv\Scripts\mypy.exe app training tests
```

Run the API without Docker:

```powershell
.\.venv\Scripts\uvicorn.exe app.main:app --reload
```

## Run the Lambda container locally

```powershell
docker build -t iris-lambda:local .
docker run --rm -p 9000:8080 iris-lambda:local
```

The Lambda runtime emulator listens on `http://localhost:9000/2015-03-31/functions/function/invocations`
and expects a Function URL (payload v2) event.
