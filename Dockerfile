FROM python:3.12-slim

WORKDIR /app

RUN useradd --system --uid 10001 --home-dir /app --shell /usr/sbin/nologin palbot

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY palstatus ./palstatus

USER palbot
CMD ["python", "-m", "palstatus"]
