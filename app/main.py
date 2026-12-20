from typing import Annotated

from fastapi import Depends, FastAPI
from pydantic import BaseModel, Field

from app.model import ModelService, get_service

app = FastAPI(title="Iris classifier")


class IrisFeatures(BaseModel):
    sepal_length: float = Field(gt=0, le=20)
    sepal_width: float = Field(gt=0, le=20)
    petal_length: float = Field(gt=0, le=20)
    petal_width: float = Field(gt=0, le=20)


class Prediction(BaseModel):
    prediction: str
    probabilities: dict[str, float]
    model_version: str


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/predict")
def predict(
    body: IrisFeatures, service: Annotated[ModelService, Depends(get_service)]
) -> Prediction:
    label, probs = service.predict(
        [body.sepal_length, body.sepal_width, body.petal_length, body.petal_width]
    )
    return Prediction(prediction=label, probabilities=probs, model_version=service.version)
