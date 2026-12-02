# The Pantry Path app: the backend API, serving the built React app on the same origin
# (one Cloud Run service; backend/deploy/). Demo mode: no model server, store keys or DVC
# data. The build context is the repo root, since the backend reads shared/ and ml/configs/:
#   docker build -f backend/Dockerfile -t pantrypath-app .
#
# Inside the image the repo's layout is kept under /app (app/settings.py finds the repo
# root, frontend/dist and ml/configs from backend/'s location).

# ---- The React app: static files only, the API is the relative path /api ----
FROM node:22-bookworm-slim AS frontend
WORKDIR /src/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY frontend/ ./
RUN npm run build

# ---- The API ----
FROM python:3.12-slim-bookworm
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PANTRYPATH_MODE=demo
WORKDIR /app

# Dependencies first, so a code change doesn't reinstall them
COPY shared/ shared/
COPY backend/requirements.txt backend/
RUN cd backend && pip install -r requirements.txt   # its -e ../shared is relative to here

# What demo mode reads outside backend/: A3's substitutes table and answer warnings
COPY ml/configs/ ml/configs/
COPY backend/ backend/
COPY --from=frontend /src/frontend/dist frontend/dist

# No root at run time. Nothing is written to disk: chats and results live in memory.
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin pantrypath
USER pantrypath
WORKDIR /app/backend

# One worker, always: chats and search jobs live in this process's memory (README, Limits).
# Cloud Run sets PORT and terminates HTTPS; --proxy-headers trusts its X-Forwarded-Proto.
EXPOSE 8080
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8080} --proxy-headers --forwarded-allow-ips '*'"]
