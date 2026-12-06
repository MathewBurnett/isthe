#!/usr/bin/env bash
# Push the app code to the live box and restart the service. Never touches
# data/ (items.json + token.json stay as they are on the server).
#
# Files are staged in the user's home folder over scp, then sudo-installed into
# the folder the service actually runs from (owned by the service user).
#
# Usage:  deploy/push.sh
# Override: ISTHE_HOST / ISTHE_STAGE / ISTHE_APP / ISTHE_SERVICE / ISTHE_USER
set -euo pipefail

HOST="${ISTHE_HOST:-proto@isthe.event.liab}"
STAGE="${ISTHE_STAGE:-/home/users/proto/isthe}"   # scp target (writable by us)
APP="${ISTHE_APP:-/opt/isthe}"                    # the unit's WorkingDirectory
SERVICE="${ISTHE_SERVICE:-isthe}"
OWNER="${ISTHE_USER:-isthe}"                      # the unit's User/Group

# An explicit list, so nothing stray in public/ becomes publicly served.
FILES=(server.js public/index.html public/admin.html public/style.css)

cd "$(dirname "$0")/.."
node --check server.js   # don't ship something that won't start

echo "-> staging to $HOST:$STAGE"
ssh "$HOST" "mkdir -p '$STAGE/public'"
scp server.js "$HOST:$STAGE/"
scp public/index.html public/admin.html public/style.css "$HOST:$STAGE/public/"

echo "-> installing into $APP and restarting $SERVICE"
# -t so sudo can prompt for a password.
ssh -t "$HOST" "cd '$STAGE' \
  && for f in ${FILES[*]}; do sudo install -o '$OWNER' -g '$OWNER' -m 644 \"\$f\" '$APP/'\"\$f\"; done \
  && sudo systemctl restart '$SERVICE' && sleep 1 \
  && systemctl --no-pager --lines=5 status '$SERVICE'"

echo "-> live check"
code=$(curl -s -m 8 -o /dev/null -w '%{http_code}' "http://${HOST#*@}/api/healthchecks" || true)
[ "$code" = 401 ] && echo "OK: new server is live" || echo "WARN: /api/healthchecks returned $code (expected 401)"
