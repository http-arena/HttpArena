FROM php:8.6-nts AS extensions
RUN docker-php-ext-install pcntl sockets

FROM extensions AS dependencies
COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer
RUN apt-get update && apt-get install -y --no-install-recommends unzip patch
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --prefer-dist --no-interaction --no-plugins --no-scripts --classmap-authoritative
COPY control.patch ./
RUN patch --batch --fuzz=0 -p1 < control.patch

FROM php:8.6-nts
COPY --from=extensions /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=extensions /usr/local/etc/php/conf.d/docker-php-ext-pcntl.ini /usr/local/etc/php/conf.d/
COPY --from=extensions /usr/local/etc/php/conf.d/docker-php-ext-sockets.ini /usr/local/etc/php/conf.d/
WORKDIR /app
COPY --from=dependencies /app/vendor ./vendor
COPY server.php cluster.php start.sh ./
EXPOSE 8080 8081 9000
CMD ["bash", "start.sh"]
