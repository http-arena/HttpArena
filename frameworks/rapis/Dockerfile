FROM python:3.14-slim
WORKDIR /app
RUN pip install --no-cache-dir "rapis[standard]==0.1.0" "granian==2.8.10" "uvloop==0.24.0" "msgspec==0.23.0"
COPY app.py .
EXPOSE 8080
# Granian limits open connections per worker, including idle keep-alive sockets.
CMD ["sh", "-c", "exec granian --interface rsgi --host 0.0.0.0 --port 8080 --workers $(nproc) --backpressure 2048 app:app"]
