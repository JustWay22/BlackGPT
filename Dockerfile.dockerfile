FROM python:3.12-slim

WORKDIR /app

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

COPY requirements.txt .

RUN pip install \
    --no-cache-dir \
    -r requirements.txt

RUN useradd \
    --create-home \
    --uid 10001 \
    blackgpt

COPY app.py .
COPY templates ./templates
COPY static ./static

RUN mkdir -p /app/data \
    && chown -R blackgpt:blackgpt /app/data

USER blackgpt

EXPOSE 8000

CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "1", "--threads", "8", "--timeout", "140", "app:app"]
