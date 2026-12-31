FROM python:3.12-slim

WORKDIR /app
RUN apt-get update -o Acquire::Retries=3 && apt-get install -y --no-install-recommends git && rm -rf /var/lib/apt/lists/*
ENV PIP_DEFAULT_TIMEOUT=120
ENV PIP_DISABLE_PIP_VERSION_CHECK=1
COPY pyproject.toml ./
COPY app ./app
COPY scripts ./scripts
COPY evaluation ./evaluation
COPY alembic.ini ./
COPY alembic ./alembic
RUN python -m pip install --no-cache-dir --upgrade pip setuptools wheel hatchling \
    && python -m pip install --no-cache-dir --no-build-isolation .

EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
