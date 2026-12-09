# Pin base image for assessment reproducibility.
FROM python:3.12.8-slim-bookworm

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY exporter.py .

ENV EXPORTER_PORT=9487
EXPOSE 9487
# Needs docker.sock access (group perms vary on Desktop); keep process minimal.
CMD ["python", "-u", "exporter.py"]
