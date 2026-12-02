FROM debian:trixie-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends apache2 libapache2-mod-auth-openidc ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && a2enmod auth_openidc proxy proxy_http headers \
 && a2dissite 000-default \
 && ln -sf /dev/stdout /var/log/apache2/access.log \
 && ln -sf /dev/stderr /var/log/apache2/error.log

COPY foreman.conf /etc/apache2/sites-available/foreman.conf
COPY logged-out.html /var/www/foreman-static/logged-out.html
RUN a2ensite foreman

EXPOSE 80
# envvars sets APACHE_* without clearing ours; config reads OIDC_* via ${VAR}.
CMD ["/bin/sh", "-c", ". /etc/apache2/envvars && mkdir -p \"$APACHE_RUN_DIR\" \"$APACHE_LOCK_DIR\" && exec apache2 -DFOREGROUND"]
