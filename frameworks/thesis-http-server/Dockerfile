FROM php:8.6-nts-trixie AS extensions

RUN grep -qx "#define HAVE_EPOLL_PWAIT2 1" "$(php-config --include-dir)/main/php_config.h" && docker-php-ext-install pcntl

FROM extensions AS dependencies
COPY --from=composer/composer:2-bin /composer /usr/local/bin/composer
RUN apt-get update && apt-get install -y --no-install-recommends unzip
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --prefer-dist --no-interaction --no-plugins --no-scripts --no-autoloader
COPY src ./src
RUN composer dump-autoload --no-dev --no-plugins --no-scripts --classmap-authoritative --strict-psr

# Match the PHP build's Debian release and keep the compiler and PHP sources out of the runtime.
FROM debian:trixie-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        libargon2-1 libcurl4t64 libreadline8t64 libsodium23 libsqlite3-0 libssl3t64 libxml2 zlib1g \
    && rm -rf /var/lib/apt/lists/*
COPY --from=extensions /usr/local/bin/php /usr/local/bin/php
COPY --from=extensions /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=extensions /usr/local/etc/php/conf.d/ /usr/local/etc/php/conf.d/
WORKDIR /app
COPY --from=dependencies /app/vendor ./vendor
COPY --from=dependencies /app/src ./src
COPY server.php start.sh ./
EXPOSE 8080 8081 9000
CMD ["bash", "start.sh"]
