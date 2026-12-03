# BarberJF — imagem da API (Node + Express + PostgreSQL)
#
# IMPORTANTE: o contexto de build é a RAIZ do repositório, porque o index.html
# da raiz é servido pela própria API (SERVE_FRONT=true).
#
#   docker build -f backend/Dockerfile -t barberjf-api .
#   docker run -p 3000:3000 --env-file backend/.env barberjf-api
#
# No Render isso é automático via render.yaml (dockerContext: .).

# ---------- dependências (só produção) ----------
FROM node:22-alpine AS deps
WORKDIR /app
ENV NODE_ENV=production
COPY backend/package*.json ./
RUN if [ -f package-lock.json ]; then \
      npm ci --omit=dev; \
    else \
      npm install --omit=dev --no-audit --no-fund; \
    fi && npm cache clean --force

# ---------- runtime ----------
FROM node:22-alpine AS runtime
ENV NODE_ENV=production \
    PORT=3000
WORKDIR /app

# roda sem root
RUN addgroup -S app && adduser -S app -G app

COPY --from=deps /app/node_modules ./node_modules
COPY backend/package.json ./
COPY backend/src ./src
COPY backend/scripts ./scripts
COPY index.html ./public/index.html

# o front é servido pela API (um arquivo só)
ENV FRONT_HTML=/app/public/index.html \
    SERVE_FRONT=true

USER app
EXPOSE 3000

# Render também usa /api/health; este HEALTHCHECK serve para docker puro
HEALTHCHECK --interval=30s --timeout=5s --start-period=25s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "src/server.js"]
