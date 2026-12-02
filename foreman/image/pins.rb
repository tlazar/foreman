# Upstream doesn't commit a Gemfile.lock, so a fresh build resolves the latest
# gems. json 3.x drops `quirks_mode`, which ActiveSupport 7.0 still passes.
gem 'json', '< 3'
