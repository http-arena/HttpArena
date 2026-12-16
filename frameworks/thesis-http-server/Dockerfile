FROM php:8.6-nts-trixie AS base

FROM base AS extensions
RUN grep -qx "#define HAVE_EPOLL_PWAIT2 1" "$(php-config --include-dir)/main/php_config.h" && docker-php-ext-install pcntl

FROM extensions AS dependencies
COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer
RUN apt-get update && apt-get install -y --no-install-recommends unzip
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --prefer-dist --no-interaction --no-plugins --no-scripts --no-autoloader
COPY src ./src
RUN composer dump-autoload --no-dev --no-plugins --no-scripts --classmap-authoritative --strict-psr

FROM base
COPY --from=extensions /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=extensions /usr/local/etc/php/conf.d/docker-php-ext-pcntl.ini /usr/local/etc/php/conf.d/
WORKDIR /app
COPY --from=dependencies /app/vendor ./vendor
COPY --from=dependencies /app/src ./src
COPY server.php start.sh ./
EXPOSE 8080 8081 9000
CMD ["bash", "start.sh"]
