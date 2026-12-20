from fastapi.testclient import TestClient

SETOSA = {"sepal_length": 5.1, "sepal_width": 3.5, "petal_length": 1.4, "petal_width": 0.2}


def test_health(client: TestClient) -> None:
    resp = client.get("/health")
    assert resp.status_code == 200
    assert resp.json() == {"status": "ok"}


def test_predict_setosa(client: TestClient) -> None:
    resp = client.post("/predict", json=SETOSA)
    assert resp.status_code == 200
    body = resp.json()
    assert body["prediction"] == "setosa"
    assert body["model_version"] == "test"
    assert abs(sum(body["probabilities"].values()) - 1.0) < 1e-6


def test_predict_rejects_negative_values(client: TestClient) -> None:
    resp = client.post("/predict", json={**SETOSA, "sepal_length": -1})
    assert resp.status_code == 422


def test_predict_rejects_missing_field(client: TestClient) -> None:
    resp = client.post("/predict", json={"sepal_length": 5.1})
    assert resp.status_code == 422
