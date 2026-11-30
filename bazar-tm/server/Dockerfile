# Build stage: install everything, compile TypeScript, then drop dev dependencies.
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev

# Runtime stage: only compiled code and production dependencies, runs as a non-root user.
FROM node:22-alpine
ENV NODE_ENV=production HOST=0.0.0.0 PORT=3000 MEDIA_DIR=/var/lib/bazar-tm/media CHAT_MEDIA_DIR=/var/lib/bazar-tm/chat-media
WORKDIR /app
COPY --from=build /app/package.json ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
# Product photos live here; docker-compose mounts a volume so they survive updates.
RUN mkdir -p /var/lib/bazar-tm/media /var/lib/bazar-tm/chat-media && chown node:node /var/lib/bazar-tm/media /var/lib/bazar-tm/chat-media && chmod 700 /var/lib/bazar-tm/chat-media
USER node
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s CMD wget -qO- http://127.0.0.1:3000/api/v1/health || exit 1
CMD ["node", "dist/main.js"]
