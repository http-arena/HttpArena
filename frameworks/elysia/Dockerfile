# https://elysiajs.com/patterns/deploy.html#deploy-to-production
FROM oven/bun:1.5.0 AS build

WORKDIR /app

# Cache packages installation
COPY package.json package.json
COPY bun.lock bun.lock

RUN bun install --production --frozen-lockfile

COPY server.ts .
# The fortunes template is imported as text and embedded into the binary, so it
# has to be present when bun build runs.
COPY views ./views

ENV NODE_ENV=production

RUN bun build \
	--compile \
	--minify \
	--target bun \
	--outfile server \
	server.ts

FROM gcr.io/distroless/base-debian12@sha256:fabbf1c0c357a3d42550111351daed089b20a2c954df13ee2fcff60602515e84

WORKDIR /app

COPY --from=build /app/server server

ENV NODE_ENV=production

CMD ["./server"]

EXPOSE 8080 8081
