FROM php:8.3-fpm-alpine

RUN apk add --no-cache \
    postgresql-dev \
    postgresql-client \
    libzip-dev \
    icu-dev \
    oniguruma-dev \
    curl \
    git \
    unzip \
    && docker-php-ext-install pdo pdo_pgsql pgsql intl mbstring zip bcmath opcache

COPY --from=composer:2.8 /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

COPY composer.json ./
RUN composer install --no-dev --no-scripts --no-autoloader --prefer-dist || true

COPY . .
RUN chown -R www-data:www-data /var/www/html

EXPOSE 9000
CMD ["php-fpm"]
