FROM public.ecr.aws/lambda/python:3.12

COPY requirements.lock .
RUN pip install --no-cache-dir -r requirements.lock

COPY app/ ${LAMBDA_TASK_ROOT}/app/
COPY models/ ${LAMBDA_TASK_ROOT}/models/

ENV MODEL_DIR=${LAMBDA_TASK_ROOT}/models

CMD ["app.handler.handler"]
