# Idempotent post-seed configuration: turn on login delegation (the proxy
# authenticates via OIDC and passes REMOTE_USER* headers) and map IdP groups
# listed in OIDC_ADMIN_GROUPS to a Foreman admin user group.

AUTH_SOURCE = 'External'.freeze
GROUP_PREFIX = 'idp-'.freeze # user groups with this prefix are managed here
foreman_url = ENV.fetch('FOREMAN_URL').chomp('/')

# Foreman logout -> mod_auth_openidc logout (clears the proxy session and, if the
# IdP advertises end_session_endpoint, the IdP session) -> static logged-out page.
logout_url = "#{foreman_url}/users/extlogin/redirect_uri?logout=" +
             CGI.escape("#{foreman_url}/logged-out.html")

User.as_anonymous_admin do
  Setting[:foreman_url] = foreman_url
  Setting[:authorize_login_delegation] = true
  Setting[:authorize_login_delegation_api] = false
  Setting[:authorize_login_delegation_auth_source_user_autocreate] = AUTH_SOURCE
  Setting[:login_delegation_logout_url] = logout_url

  auth_source = AuthSourceExternal.find_by(name: AUTH_SOURCE) ||
                AuthSourceExternal.create!(name: AUTH_SOURCE)

  admin_groups = ENV.fetch('OIDC_ADMIN_GROUPS', '').split(',').map(&:strip).reject(&:empty?)

  # Groups dropped from OIDC_ADMIN_GROUPS lose admin: remove the user groups we created.
  Usergroup.where('name LIKE ?', "#{GROUP_PREFIX}%").each do |usergroup|
    next if admin_groups.include?(usergroup.name.delete_prefix(GROUP_PREFIX))
    usergroup.destroy!
    puts "bootstrap: removed '#{usergroup.name}' (no longer in OIDC_ADMIN_GROUPS)"
  end

  admin_groups.each do |idp_group|
    usergroup = Usergroup.find_or_create_by!(name: "#{GROUP_PREFIX}#{idp_group}") { |ug| ug.admin = true }
    usergroup.update!(admin: true) unless usergroup.admin
    ExternalUsergroup.find_or_create_by!(name: idp_group, auth_source: auth_source, usergroup: usergroup)
    puts "bootstrap: IdP group '#{idp_group}' -> Foreman admin user group '#{usergroup.name}'"
  end
end

puts "bootstrap: login delegation enabled for #{foreman_url}"
