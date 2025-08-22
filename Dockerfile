FROM php:8.4-fpm

# System-Abhängigkeiten installieren
RUN apt-get update && apt-get install -y \
    git \
    unzip \
    libpng-dev \
    libonig-dev \
    libxml2-dev \
    zip \
    curl \
    sqlite3 \
    libsqlite3-dev

# PHP-Erweiterungen inkl. SQLite installieren
RUN docker-php-ext-install pdo pdo_sqlite mbstring exif pcntl bcmath gd

# Composer installieren
COPY --from=composer:2.5 /usr/bin/composer /usr/bin/composer

# Arbeitsverzeichnis setzen
WORKDIR /var/www

# Application-Inhalte kopieren
COPY ./container_src /var/www

# Laravel-Abhängigkeiten installieren
RUN composer install --no-dev --optimize-autoloader

# Falls npm/vite nötig ist (für Assets!)
RUN curl -fsSL https://deb.nodesource.com/setup_20.x | bash - && \
    apt-get install -y nodejs && \
    npm install && npm run build

# Rechte setzen für Laravel-Ordner
RUN chown -R www-data:www-data /var/www/storage /var/www/bootstrap/cache

EXPOSE 8080

CMD ["php", "artisan", "serve", "--host=0.0.0.0", "--port=8080"]
