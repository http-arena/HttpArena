# HttpArena entry for ninots (srdproject).
# Installs the published framework package (srdproject 0.2.1, MIT) from npm,
# pinned by the exact version in package.json and by bun.lock.
FROM oven/bun:1.5.0

WORKDIR /app

COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production

COPY server.ts ./

EXPOSE 8080 8081

CMD ["bun", "run", "server.ts"]
