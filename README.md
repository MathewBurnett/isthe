# Is the …

A tiny status board. The landing page asks **“Is the …”**; each item is a yes/no
thing (e.g. the fridge) that an admin toggles between two states, each with its
own word and background colour. Visiting `/<slug>` (e.g. `/fridgeclosed`) shows
that word full-screen on the chosen colour.

- **Zero dependencies** — pure Node.js (built-in `http`), no `npm install`, no build step.
- **Shared state** — everyone sees the same status; persisted to one JSON file.
- **Ships as a container** — a prebuilt image on GHCR + `docker compose up` (recommended),
  or run it bare-metal behind nginx.

## Layout

```
server.js                     the whole backend (~250 lines, no deps)
data/items.json               persisted state (created/updated at runtime)
public/
  index.html                  landing page ("Is the …") + item grid
  admin.html                  password-gated management UI
  style.css                   shared styles
deploy/
  isthe.nginx.conf            nginx site config
  isthe.service               systemd unit
Dockerfile                    container image (node:22-alpine, non-root)
docker-compose.yml            pulls the GHCR image and runs it
.env.example                  template for .env (holds ADMIN_PASSWORD)
.github/workflows/            builds + publishes the image to GHCR
```

## Run locally

```bash
ADMIN_PASSWORD=secret node server.js
# -> http://127.0.0.1:9000   (admin at /admin)
```

### Environment variables

| Var              | Default             | Meaning                          |
| ---------------- | ------------------- | -------------------------------- |
| `PORT`           | `9000`              | Port to listen on                |
| `HOST`           | `0.0.0.0`           | Bind address                     |
| `ADMIN_PASSWORD` | `changeme`          | Password for `/admin` and writes |
| `DATA_FILE`      | `./data/items.json` | Where state is stored            |
| `TOKEN_FILE`     | `./data/token.json` | Where the API token is stored    |

## Deploy with Docker (recommended)

A GitHub Actions workflow (`.github/workflows/docker-publish.yml`) builds the
image and pushes it to the GitHub Container Registry on every push to `main`
(and on `v*` tags). The included `docker-compose.yml` **pulls** that image, so
the host never builds anything.

On the host (needs only `docker-compose.yml` and `.env.example` from this repo):

```bash
cp .env.example .env          # then edit .env — set a strong ADMIN_PASSWORD
docker compose pull
docker compose up -d
# -> http://<host>:9000        (admin at /admin)
```

- **Config** — the admin password lives in `.env` (git-ignored); other settings
  (`PORT`, `DATA_FILE`, …) are in the `environment:` block of `docker-compose.yml`.
- **State persists** in the named `isthe-data` volume, so the board *and* the
  auto-minted API token survive `docker compose down && up` — handed-out webhook
  URLs keep working. Back it up by archiving that volume, or swap it for a bind
  mount (`./data:/app/data`) if you'd rather keep the files on the host.
- The container binds `0.0.0.0:9000` and runs as a **non-root** user.

The GHCR package is **private by default**. Either make it public in the repo's
Packages settings, or run `docker login ghcr.io` on the host with a token that
has `read:packages` before `docker compose pull`.

Prefer to build locally instead of pulling? `docker build -t isthe . && docker
run -d -p 9000:9000 -e ADMIN_PASSWORD=secret -v isthe-data:/app/data isthe`.

## Deploy bare-metal (nginx + systemd)

Prefer Docker (above). If you'd rather run directly on the host:

1. Copy the app to the server:
   ```bash
   sudo mkdir -p /opt/isthe
   sudo cp -r server.js public data /opt/isthe/
   sudo useradd --system --home /opt/isthe isthe || true
   sudo chown -R isthe:isthe /opt/isthe
   ```
2. Install the service (edit `ADMIN_PASSWORD` in the file first!):
   ```bash
   sudo cp deploy/isthe.service /etc/systemd/system/isthe.service
   sudo systemctl daemon-reload
   sudo systemctl enable --now isthe
   journalctl -u isthe -f     # check it started
   ```
3. Install the nginx site for **isthe.domain**:
   ```bash
   sudo cp deploy/isthe.nginx.conf /etc/nginx/sites-available/isthe
   sudo ln -s /etc/nginx/sites-available/isthe /etc/nginx/sites-enabled/
   sudo nginx -t && sudo systemctl reload nginx
   ```
4. Make sure `isthe.domain` resolves to the server (DNS or `/etc/hosts`), then
   visit `http://isthe.domain/` and manage items at `http://isthe.domain/admin`.

## How it works

- **Landing** (`/`) fetches `/api/items` and renders a card per item, coloured by
  its current state.
- **Item page** (`/<slug>`) is server-rendered so the colour fills the screen with
  no white flash. Slugs are `[a-z0-9]` only, derived from the label unless overridden.
- **Order** is the order of `items.json`, used everywhere. Drag an item's ≡
  handle in the admin (or focus it and press ↑/↓) to change it.
- **Admin** (`/admin`) is a static page gated by the admin password. The password
  is sent as an `x-admin-token` header and held in `sessionStorage` for the tab.
  All write endpoints (`POST`/`PUT`/`DELETE`/toggle) require it; reads are public.

### Data model

```json
[
  {
    "slug": "fridgeclosed",
    "label": "fridge",
    "active": 1,
    "options": [
      { "word": "Open", "bg": "#16a34a" },
      { "word": "Closed", "bg": "#dc2626" }
    ]
  }
]
```

`active` is the index (0 or 1) of the currently shown option; toggling flips it.
Text colour (black/white) is chosen automatically for contrast against `bg`.

An item may also carry an optional `healthcheck` block (see
[URL health checks](#url-health-checks)). It is admin-only: public reads strip it.

### API

| Method + path                          | Auth     | Purpose                          |
| -------------------------------------- | -------- | -------------------------------- |
| `GET /api/items`                       | no       | List all items                   |
| `GET /api/items/:slug`                 | no       | One item                         |
| `POST /api/auth`                       | password | Verify the admin password        |
| `POST /api/items`                      | password | Create an item                   |
| `PUT /api/items/:slug`                 | password | Update an item                   |
| `POST /api/items/:slug/toggle`         | password | Flip its state                   |
| `DELETE /api/items/:slug`              | password | Delete an item                   |
| `PUT /api/order`                       | password | Reorder items (`{ "slugs": [...] }`) |
| `GET /api/token`                       | password | Read the automation token        |
| `GET /api/items/:slug/state?active=0\|1` | token  | Set its state (idempotent)       |
| `PUT /api/items/:slug/healthcheck`     | password | Save its URL health check        |
| `POST /api/items/:slug/healthcheck/test` | password | Run a check once, change nothing |
| `GET /api/healthchecks`                | password | Last result of every check       |

"Auth: password" = the admin password in the `x-admin-token` header. "Auth: token" =
the automation token in the `?token=` query string (see below).

## Automated state updates (the API token)

To let a third party flip an item's state without giving them admin rights, the
app mints an **API token** on first boot and stores it in `data/token.json`
(mode `0600`, git-ignored). That token can do exactly one thing: **set an item's
state** — it cannot create, edit, delete, or toggle anything, and it is never
returned by any public endpoint.

Hand out a ready-made URL — fetching it (a plain `GET`) sets the state:

```bash
curl "http://isthe.domain/api/items/fridgeclosed/state?token=<TOKEN>&active=1"
```

`active` must be `0` or `1` (the option index); the call is idempotent, so retries
and repeats are safe. It returns the updated item as JSON.

Grab the token and copy-ready per-item URLs from **/admin** — click the key icon
in the top bar to reveal a link for each item + state. Break-glass rotation:
stop the service, delete `data/token.json`, restart (a fresh token is minted).

## URL health checks

Instead of waiting for someone to call a webhook, an item can be driven by a URL
the server polls itself. In **/admin → key icon**, expand an item and switch on
**URL health check**:

- **URL**: fetched with a plain `GET` (10 s timeout).
- **Returns 200 → *option***: a `200` sets the item to that option. Anything
  else (another status, a timeout, a connection error, a failed match) sets the
  *other* option, but only after that many consecutive misses (**Advanced**,
  default 2), so one blip doesn't flip the board.
- **Advanced → JSON field / equals** (optional): also require a field in the
  JSON response to equal a value, e.g. `door.state` = `open`. Dotted paths walk
  objects and arrays (`sensors.0.ok`); values compare as text, so `true`
  matches JSON `true`.
- **Advanced → Check every**: seconds between checks (10–86400, default 60).
  Checks run on a 5 s scheduler tick, so timing is approximate.

The check is **authoritative**: every check re-asserts its result, so a manual
toggle or webhook call only lasts until the next check. Items under a check show
an **auto** tag in the admin. **Test** runs the check once with the form's
current values and shows what it would set, plus the start of the response body
when a JSON match fails.

```json
"healthcheck": {
  "enabled": true,
  "url": "http://door-sensor.lan/status",
  "okState": 0,
  "intervalSec": 60,
  "retries": 2,
  "match": { "field": "door.state", "equals": "open" }
}
```

Checks need Node 18+ (built-in `fetch`). Under Docker the request comes from the
container, so `localhost` means the container itself. Use the host's LAN IP for
anything running on the host.

## Notes / security

- The admin password is a shared secret sent over the connection — fine on a
  trusted LAN. If you expose this beyond your network, terminate **TLS** in nginx
  (a commented HTTPS block is in the site config) and/or restrict `/admin` by IP
  (also commented in the config).
- The **API token travels in the URL query string**, so it lands in nginx
  `access.log`, browser history, and `Referer` headers. That's an accepted
  trade for a LAN toy (dumb clients only need to fetch a link); don't expose the
  token URLs to the public internet.
- **Health checks make outbound requests** to whatever URL an admin enters, from
  wherever the server runs. Only admins can set or test them, but treat the
  admin password accordingly.
- State is a single JSON file written atomically (temp file + rename), so a crash
  mid-write won't corrupt it. Back it up by copying `data/items.json`.
