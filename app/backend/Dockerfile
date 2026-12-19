# Backend Flask do jogo de adivinhação (Python 3.12), servido pelo Gunicorn.
ARG PYTHON_VERSION=3.12
FROM python:${PYTHON_VERSION}-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    FLASK_APP=run.py

WORKDIR /app

# Dependências primeiro, para aproveitar o cache de camadas
COPY requirements.txt .
ARG GUNICORN_VERSION=23.0.0
RUN pip install --no-cache-dir -r requirements.txt gunicorn==${GUNICORN_VERSION}

COPY run.py ./
COPY guess ./guess
COPY repository ./repository

# Usuário sem privilégios (o Kubernetes também exige runAsNonRoot)
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app
USER 10001

EXPOSE 5000

# As variáveis FLASK_DB_* vêm do ConfigMap e do Secret do Kubernetes.
# Workers e threads podem ser ajustados sem rebuild pela variável GUNICORN_CMD_ARGS.
ENV GUNICORN_CMD_ARGS="--workers=2 --threads=2 --timeout=30 --access-logfile=- --worker-tmp-dir=/tmp"
CMD ["gunicorn", "--bind=0.0.0.0:5000", "run:app"]
