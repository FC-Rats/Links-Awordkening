FROM php:8.3-apache-bookworm AS python-builder

ARG PYTHON_VERSION=3.12.14
ARG WEBSOCKETS_VERSION=13.1

WORKDIR /usr/src

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential wget ca-certificates \
        zlib1g-dev libncurses-dev libgdbm-dev libssl-dev \
        libreadline-dev libffi-dev libsqlite3-dev libbz2-dev \
    && wget -q "https://www.python.org/ftp/python/${PYTHON_VERSION}/Python-${PYTHON_VERSION}.tgz" \
    && tar xf "Python-${PYTHON_VERSION}.tgz" \
    && cd "Python-${PYTHON_VERSION}" \
    && ./configure --prefix=/opt/python --with-ensurepip=install \
    && make -j "$(nproc)" \
    && make install \
    && cd /usr/src && rm -rf "/usr/src/Python-${PYTHON_VERSION}"* \
    && /opt/python/bin/python3 -m pip install --no-cache-dir --upgrade pip \
    && /opt/python/bin/python3 -m pip install --no-cache-dir "websockets==${WEBSOCKETS_VERSION}" \
    && /opt/python/bin/python3 -m pip uninstall -y pip setuptools \
    && rm -rf /opt/python/lib/python3.12/config-3.12-* \
              /opt/python/lib/python3.12/idlelib \
              /opt/python/lib/python3.12/ensurepip \
              /opt/python/lib/python3.12/turtledemo \
              /opt/python/lib/python3.12/tkinter \
    && find /opt/python -name '*.a' -delete \
    && find /opt/python -name '__pycache__' -type d -prune -exec rm -rf {} + \
    && find /opt/python -name 'test' -type d -prune -exec rm -rf {} +


FROM node:20-bookworm-slim AS front-builder

ARG REACT_APP_API_URL
ARG REACT_APP_WS_URL
ENV REACT_APP_API_URL=${REACT_APP_API_URL} \
    REACT_APP_WS_URL=${REACT_APP_WS_URL} \
    CI=false \
    GENERATE_SOURCEMAP=false

WORKDIR /src
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci
COPY frontend/ ./
RUN npx react-scripts build


FROM composer:2 AS php-deps

WORKDIR /src
COPY api/composer.json api/composer.lock ./
RUN composer install --no-dev --no-scripts --no-interaction --optimize-autoloader


FROM debian:bookworm-slim AS c-builder

RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY Game/C/headers/ ./headers/
COPY Game/C/sourcefiles/ ./sourcefiles/
RUN mkdir -p /out \
    && gcc -O2 ./sourcefiles/new_game.c ./sourcefiles/functions.c -I./headers -lm -o /out/new_game \
    && gcc -O2 ./sourcefiles/add_word.c ./sourcefiles/functions.c -I./headers -lm -o /out/add_word


FROM debian:bookworm-slim AS jre-builder

RUN apt-get update && apt-get install -y --no-install-recommends openjdk-17-jdk-headless binutils \
    && rm -rf /var/lib/apt/lists/*

COPY Game/Java/target/ChainEngine-3.0.jar /tmp/app.jar
RUN MODULES="$(jdeps --print-module-deps --ignore-missing-deps /tmp/app.jar)" \
    && echo "modules: ${MODULES}" \
    && jlink --add-modules "${MODULES}" --strip-debug --no-header-files --no-man-pages \
             --compress=2 --output /opt/jre \
    && /opt/jre/bin/java --version


FROM php:8.3-apache-bookworm AS runtime

RUN docker-php-ext-install pdo_mysql opcache \
    && mv "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini" \
    && printf '%s\n' \
        'expose_php=Off' \
        'opcache.enable=1' \
        'opcache.memory_consumption=128' \
        'opcache.max_accelerated_files=10000' \
        'opcache.validate_timestamps=0' \
        > "$PHP_INI_DIR/conf.d/z-app.ini"

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl locales \
        libssl3 libffi8 libsqlite3-0 libbz2-1.0 libreadline8 libncursesw6 libgdbm6 \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

RUN sed -i 's/^# *\(fr_FR.UTF-8\)/\1/' /etc/locale.gen \
    && locale-gen
ENV LANG=fr_FR.UTF-8 \
    LANGUAGE=fr_FR:fr \
    LC_ALL=fr_FR.UTF-8

COPY --from=python-builder /opt/python /opt/python
COPY --from=jre-builder    /opt/jre    /opt/jre
ENV PATH="/opt/python/bin:/opt/jre/bin:${PATH}" \
    PYTHONUNBUFFERED=1 \
    JAVA_TOOL_OPTIONS="-XX:TieredStopAtLevel=1 -XX:+UseSerialGC -Xms16m -Xmx128m"
RUN a2enmod rewrite headers \
    && printf '%s\n' \
        '<Directory /var/www/html>' \
        '    AllowOverride All' \
        '    Require all granted' \
        '</Directory>' \
        'PassEnv DB_HOST DB_NAME DB_USER DB_PASS' \
        'PassEnv JWT_SECRET JWT_DOMAIN' \
        'PassEnv MAIL_ADDRESS MAIL_PASSWORD' \
        'PassEnv APP_HOST APP_API_URL' \
        'ServerTokens Prod' \
        'ServerSignature Off' \
        'TraceEnable Off' \
        > /etc/apache2/conf-available/z-app.conf \
    && a2enconf z-app

WORKDIR /var/www/html

COPY --from=front-builder /src/build/                    /var/www/html/
COPY --from=php-deps      /src/vendor/                   /var/www/html/api/vendor/
COPY --from=c-builder     /out/                          /var/www/html/Game/C/executables/
COPY api/                                                /var/www/html/api/
COPY Data/                                               /var/www/html/data/
COPY Game/server/                                        /var/www/html/Game/server/
COPY Game/Java/target/ChainEngine-3.0.jar                /var/www/html/Game/Java/target/
COPY Game/C/datafiles/dic.lex Game/C/datafiles/words.bin /var/www/html/Game/C/datafiles/
COPY devops_config/.htaccess                             /var/www/html/.htaccess
COPY devops_config/configuration.docker.php              /var/www/html/configuration.php
COPY --chmod=755 devops_config/game-server.sh            /usr/local/bin/game-server.sh

ARG WS_BIND_HOST=0.0.0.0
ARG WS_PATH=/game
RUN grep -q 'WebsocketServer("localhost", 8765)' Game/server/main.py \
    && sed -i "s|WebsocketServer(\"localhost\", 8765)|WebsocketServer(\"${WS_BIND_HOST}\", 8765)|" Game/server/main.py \
    && grep -q 'websocket.path == "/game"' Game/server/classes/client.py \
    && sed -i "s|websocket.path == \"/game\"|websocket.path == \"${WS_PATH}\"|" Game/server/classes/client.py \
    && mkdir -p Game/Java/src/files/input Game/Java/src/files/output Game/Java/src/files/save

RUN find /usr/local /opt/python /opt/jre -type f -executable -exec ldd '{}' ';' 2>/dev/null \
        | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) next; if (index(so, "/opt/") == 1) next; print so }' \
        | sort -u \
        | xargs -r dpkg-query --search 2>/dev/null \
        | cut -d: -f1 \
        | sort -u \
        | xargs -r apt-mark manual \
    && apt-get purge -y --auto-remove $PHPIZE_DEPS binutils libc6-dev linux-libc-dev \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
              /usr/share/doc/* /usr/share/man/* /usr/share/info/* \
              /usr/share/i18n /usr/include


FROM scratch

COPY --from=runtime / /

ENV PATH="/opt/python/bin:/opt/jre/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    PHP_INI_DIR=/usr/local/etc/php \
    APACHE_CONFDIR=/etc/apache2 \
    APACHE_ENVVARS=/etc/apache2/envvars \
    LANG=fr_FR.UTF-8 \
    LANGUAGE=fr_FR:fr \
    LC_ALL=fr_FR.UTF-8 \
    PYTHONUNBUFFERED=1 \
    JAVA_TOOL_OPTIONS="-XX:TieredStopAtLevel=1 -XX:+UseSerialGC -Xms16m -Xmx128m"

WORKDIR /var/www/html
STOPSIGNAL SIGWINCH
EXPOSE 80 8765
ENTRYPOINT ["docker-php-entrypoint"]
CMD ["apache2-foreground"]
