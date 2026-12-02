# Replaces the image's baked-in (public) secret_key_base, which would let
# anyone forge Foreman session cookies.
Foreman::Application.config.secret_key_base = ENV.fetch('SECRET_KEY_BASE')
