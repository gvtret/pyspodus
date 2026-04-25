FROM python:3.11-slim

WORKDIR /app

COPY requirements.txt /app/requirements.txt
COPY ../../packages /app/packages
RUN pip install --no-cache-dir -r /app/requirements.txt

COPY app /app/app

ENV PYTHONUNBUFFERED=1

CMD ["python", "-m", "app.main"]
