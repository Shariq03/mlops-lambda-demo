FROM public.ecr.aws/lambda/python:3.12

# The AWS base image is rebuilt on its own schedule; pick up OS patches published since.
# AL2023 pins repos to the image's release, so ask for the latest explicitly.
RUN dnf -y upgrade --releasever=latest && dnf clean all

COPY requirements.lock .
RUN pip install --no-cache-dir -r requirements.lock

COPY app/ ${LAMBDA_TASK_ROOT}/app/
COPY models/ ${LAMBDA_TASK_ROOT}/models/

ENV MODEL_DIR=${LAMBDA_TASK_ROOT}/models

CMD ["app.handler.handler"]
