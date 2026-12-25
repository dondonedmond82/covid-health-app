FROM python:3.13-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
RUN useradd --create-home appuser && mkdir /data && chown appuser /data
COPY app.py db.py importer.py charts.py invoice_pdf.py world.txt ./
USER appuser
EXPOSE 5006
CMD ["sh", "-c", "HOST=$(printf %s \"$APP_HOST\" | tr A-Z a-z); exec panel serve app.py --address 0.0.0.0 --port 5006 --index app --liveness --basic-auth /config/users.json --cookie-secret \"$COOKIE_SECRET\" --allow-websocket-origin localhost:$APP_PORT --allow-websocket-origin 127.0.0.1:$APP_PORT --allow-websocket-origin \"$HOST:$APP_PORT\""]
