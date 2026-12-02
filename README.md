# Foreman + OIDC (docker compose)

Local evaluation stack for [Foreman](https://docs.theforeman.org/) with single sign-on
through any OpenID Connect provider (Entra ID, Okta, Keycloak, Google, …).

> Upstream doesn't support compose for production. For a real install, use
> `foreman-installer` or `foremanctl` (podman quadlets). This stack also has no
> smart-proxy, so DHCP/DNS/TFTP provisioning won't work.

## How it works

```
browser ──► proxy (Apache + mod_auth_openidc, :8080) ──► foreman (Puma, :3000, not published)
                     │                                       ├─ orchestrator / worker (dynflow)
                     └── OIDC ◄──► your IdP                  └─ postgres, redis ×2
```

Foreman's UI has no native OIDC login. It uses **login delegation** instead:

1. Foreman sends unauthenticated users to `/users/extlogin`.
2. Apache runs the OIDC flow on that path. It then forwards `REMOTE_USER`, email,
   first name, last name, and `REMOTE_USER_GROUPS` (colon-separated) as headers.
3. Foreman auto-creates the user under the `External` auth source and syncs their
   user groups from `REMOTE_USER_GROUPS`. After that, Foreman's own session takes over.

Foreman trusts those headers, so the proxy strips every client-supplied copy of
them on every request. The Foreman container is not published on any host port.
**Keep it that way.**

## Setup

1. **Register a client at your IdP** (confidential / web app, authorization code flow):
   - Redirect URI: `http://localhost:8080/users/extlogin/redirect_uri`
   - Post-logout redirect URI (if the IdP asks): `http://localhost:8080/logged-out.html`
   - Make sure a `groups` claim is emitted (see the IdP notes below).

2. **Configure `.env`.** Run `cp .env.example .env`, generate each secret with
   `openssl rand -hex 32`, choose an admin password, then fill in `OIDC_ISSUER`,
   `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `OIDC_ADMIN_GROUPS`, and `OIDC_REQUIRE`.
   `OIDC_REQUIRE` limits who can log in. By default anyone your IdP
   authenticates gets a Foreman account, which with Google means *any* Google account.
   Set it to something like `claim groups:foreman-users`, and/or turn on "assignment
   required" for the app in Entra or Okta.
   `.env` holds secrets and is git-ignored; never commit it.

3. **Start it:**
   ```sh
   docker compose up -d --build
   docker compose logs -f init      # migrate + seed + OIDC bootstrap (first run takes minutes)
   ```
   Then browse to <http://localhost:8080>.

The first `up` builds Foreman from the upstream source tag (`FOREMAN_VERSION`) using
`foreman/image/Dockerfile`, which is upstream's Dockerfile plus small fixes (listed at its
top). The build takes 20–40 minutes, then it's cached. It runs natively on amd64 and arm64.
The published `quay.io/foreman/foreman` image is amd64-only and hangs under QEMU on arm64.

If a future `FOREMAN_VERSION` fails at startup with a gem error, a dependency has
probably drifted (upstream ships no `Gemfile.lock`). Pin it in `foreman/image/pins.rb`.

## Groups → roles

`OIDC_ADMIN_GROUPS` (comma-separated) is synced on every `up`. Each IdP group listed
there gets a Foreman user group `idp-<name>` with admin rights, linked as an external
group of the `External` auth source. If you remove a group from the list, its `idp-` user
group is deleted, so its members lose admin. Don't create other user groups with the `idp-` prefix.

Group membership is re-read from the token at every login. If the groups claim is
missing (an Entra group overage, or an Okta scope without `groups`), the user logs in
with no mapped groups, which means no admin.

For finer-grained access, create a user group under *Administer → User Groups*
and assign its roles. Then, on the **External groups** tab, add the IdP group name with
auth source `External`. Membership syncs on each login.

## IdP notes

| IdP | `OIDC_ISSUER` | Username claim | Groups |
|---|---|---|---|
| Entra ID | `https://login.microsoftonline.com/<tenant>/v2.0` | `preferred_username` (UPN) | Token configuration → add groups claim. Values are **object IDs**, so put GUIDs in `OIDC_ADMIN_GROUPS`. If a user is in more than 200 groups, Entra sends an overage link instead and the groups claim is missing. |
| Okta | `https://<org>.okta.com/oauth2/default` | `preferred_username` | Add a `groups` claim to the auth server (filter e.g. regex `.*`) and add `groups` to `OIDC_SCOPES`. |
| Keycloak | `https://<host>/realms/<realm>` | `preferred_username` | Client scope mapper "Group Membership", claim `groups`, full path **off**. |
| Google | `https://accounts.google.com` | `email` | No groups claim; map roles by hand in Foreman. Set `OIDC_REQUIRE=claim hd:<your-domain>`. |

**About the username claim:** Foreman matches returning users by login only. If a
username (e.g. an Entra UPN) gets renamed or reused, the new holder inherits the old
Foreman account's directly assigned roles and API tokens. Admin granted through groups is
safe, because groups re-sync at login. For a stable but unreadable login, use
`OIDC_USERNAME_CLAIM=oid` (Entra) or `sub`.

## Limits of login delegation

- **The IdP is only consulted at login.** After that, Foreman's own session applies
  (the idle timeout is 60 minutes by default; change `idle_timeout` under *Administer → Settings*).
  Disabling a user or removing them from a group in the IdP takes effect at their next login.
- **Group names must not contain `:`.** Foreman splits the group list on `:`, so an IdP
  group named `x:foreman-admins` would count as `foreman-admins`. That's only a risk
  if users can create their own groups at your IdP; map by group ID where you can.

## Break-glass admin

Once delegation is on, `/users/login` redirects to the IdP. The local `admin` user
(password `FOREMAN_ADMIN_PASSWORD`, set on first seed only) still works for the API:

```sh
curl -u admin:<FOREMAN_ADMIN_PASSWORD> http://localhost:8080/api/v2/current_user
```

This bypasses the IdP and its MFA, so use a strong password (the stack refuses to start
with `change-me`) and keep the proxy bound to localhost.

To turn SSO off temporarily (it comes back on with the next `docker compose up`):

```sh
docker compose exec foreman bundle exec rails runner 'Setting[:authorize_login_delegation] = false'
```

## Going beyond localhost

- Set `FOREMAN_URL` to the real `https://` URL, set `FORWARDED_PROTO=https`, update the
  IdP redirect URIs, and put TLS in front of (or into) the proxy.
- Pin `FOREMAN_VERSION`. Back up the `db` volume **and** `ENCRYPTION_KEY`; without that key,
  stored credentials can't be decrypted.
