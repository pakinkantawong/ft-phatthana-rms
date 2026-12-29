# syntax=docker/dockerfile:1
# F.T. Phatthana Cloud RMS: one service that hands out the web pages and answers the API.
# Built from the root of the deployment repository (ft-phatthana-rms): package.json, backend/, web/.
FROM node:24-bookworm-slim AS dependencies
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && node --input-type=module -e "import argon2 from 'argon2'; const hash = await argon2.hash('build-check'); if (!await argon2.verify(hash, 'build-check')) process.exit(1);" && npm cache clean --force

FROM node:24-bookworm-slim AS runtime
ENV NODE_ENV=production HOST=0.0.0.0 PORT=3200 REQUIRE_CLOUD=true WEB_DIR=/app/web
WORKDIR /app
COPY --from=dependencies --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node backend/*.mjs backend/schema.sql ./backend/
COPY --chown=node:node backend/migrations ./backend/migrations
COPY --chown=node:node backend/views ./backend/views
# The fonts of the label and receipt files (Thai letters in a PDF).
COPY --chown=node:node backend/assets ./backend/assets
# The built web pages (flutter build web), staged by prepare-deploy.mjs.
COPY --chown=node:node web ./web
USER node
EXPOSE 3200
HEALTHCHECK --interval=60s --timeout=20s --start-period=30s --retries=3 CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/health',{signal:AbortSignal.timeout(15000)}).then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "backend/server.mjs"]
