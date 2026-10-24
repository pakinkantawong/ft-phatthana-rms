# syntax=docker/dockerfile:1
# F.T. Phatthana Cloud RMS: one service that hands out the web pages and answers the API.
FROM node:24-bookworm-slim AS dependencies
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && node --input-type=module -e "import argon2 from 'argon2'; const hash = await argon2.hash('build-check'); if (!await argon2.verify(hash, 'build-check')) process.exit(1);" && npm cache clean --force

FROM node:24-bookworm-slim AS runtime
ENV NODE_ENV=production HOST=0.0.0.0 PORT=3200 REQUIRE_CLOUD=true WEB_DIR=/app/web
WORKDIR /app
COPY --from=dependencies --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json server.mjs app.mjs database.mjs migrate.mjs schema.sql migration-runner.mjs catalog.mjs operations.mjs exchanges.mjs labels.mjs payments.mjs suppliers.mjs claims.mjs gateway.mjs omise.mjs weekly.mjs automation.mjs agent-tools.mjs gemini.mjs line-agent.mjs line-access.mjs shop-insights.mjs ./
COPY --chown=node:node migrations ./migrations
COPY --chown=node:node views ./views
# The font of the label file (Thai letters in a PDF).
COPY --chown=node:node assets ./assets
# The built web pages (flutter build web), staged by scripts/prepare-deploy.mjs.
COPY --chown=node:node web ./web
USER node
EXPOSE 3200
HEALTHCHECK --interval=60s --timeout=20s --start-period=30s --retries=3 CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/health',{signal:AbortSignal.timeout(15000)}).then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "server.mjs"]
