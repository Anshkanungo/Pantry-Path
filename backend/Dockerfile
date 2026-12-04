# The Pantry Path app: the backend API, serving the built React app on the same origin
# (one Cloud Run service; backend/deploy/). One image for both modes: PANTRYPATH_MODE picks
# demo (the default) or live at run time. Live mode's packages (requirements-live.txt) and
# its data are in the image; the model server and the store keys come from the service's
# environment. The build context is the repo root, and the DVC data must be pulled first:
#   dvc pull data-pipeline/data/processed/{dish_profiles.json,pantrypath.sqlite,off_products.parquet,llm_cache}.dvc
#   docker build -f backend/Dockerfile -t pantrypath-app .
#
# Inside the image the repo's layout is kept under /app, so every package finds its files
# from its own location (app/settings.py, pantrypath_pipeline.config, pantrypath_ml.config).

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

# Dependencies first, so a code change doesn't reinstall them: the pinned set of the model
# and pipeline packages (a superset of demo mode's requirements.txt)
COPY ml/requirements.txt ml/
RUN pip install -r ml/requirements.txt

# The local packages, editable like requirements-live.txt installs them (it adds psycopg)
COPY shared/ shared/
COPY data-pipeline/pyproject.toml data-pipeline/
COPY data-pipeline/src/ data-pipeline/src/
COPY ml/pyproject.toml ml/
COPY ml/src/ ml/src/
COPY backend/requirements-live.txt backend/
RUN cd backend && pip install -r requirements-live.txt   # its -e paths are relative to here

# What the packages read at run time. Live mode: the pipeline's config, prompt and data
# (dish catalog, allergen snapshot, saved LLM replies) and the champion's configs, prompts
# and record. Demo mode reads ml/configs only.
COPY data-pipeline/config/ data-pipeline/config/
COPY data-pipeline/prompts/ data-pipeline/prompts/
COPY data-pipeline/data/processed/dish_profiles.json data-pipeline/data/processed/pantrypath.sqlite data-pipeline/data/processed/off_products.parquet data-pipeline/data/processed/
COPY data-pipeline/data/processed/llm_cache/ data-pipeline/data/processed/llm_cache/
COPY ml/configs/ ml/configs/
COPY ml/prompts/ ml/prompts/
COPY ml/registry/ ml/registry/
COPY backend/ backend/
COPY --from=frontend /src/frontend/dist frontend/dist

# No root at run time. Chats and results live in memory; the only writes are the model
# reply caches (ml/cache/, the pipeline's llm_cache/), which Cloud Run keeps in memory and
# drops with the instance. Kroger data is never written (A3's replies aren't cached).
RUN useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin pantrypath \
    && mkdir -p ml/cache \
    && chown -R pantrypath ml/cache data-pipeline/data/processed/llm_cache
USER pantrypath
WORKDIR /app/backend

# One worker, always: chats and search jobs live in this process's memory (README, Limits).
# Cloud Run sets PORT and terminates HTTPS; --proxy-headers trusts its X-Forwarded-Proto.
EXPOSE 8080
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8080} --proxy-headers --forwarded-allow-ips '*'"]
