#!/usr/bin/env bash
# Le serveur dev, pour l'app « lalalang β » : lancé à la main, au premier plan, depuis le
# worktree ~/projects/lalalang-dev (Ctrl-C l'arrête). Le serveur de prod, lui, reste celui
# du lanceur et des boutons Allumer / Arrêter de l'app de prod.
#
#   cd ~/projects/lalalang-dev && git pull && server/scripts/dev.sh
#
# Ses réglages : ~/.config/lalalang/serveur-dev.env (ou ASSIMIL_DEV_ENV), port 6158 par
# défaut. Tailscale le sert en HTTPS sur 8443 (`tailscale serve --bg --https=8443 6158`).
set -euo pipefail

SERVEUR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEPOT="$(git -C "$SERVEUR" rev-parse --show-toplevel)"
PROD="$(cd "${ASSIMIL_PROD_DIR:-$HOME/projects/lalalang}" 2>/dev/null && pwd || true)"
ENV_DEV="${ASSIMIL_DEV_ENV:-$HOME/.config/lalalang/serveur-dev.env}"

if [[ -n "$PROD" && "$DEPOT" == "$PROD" ]]; then
    echo "Ce dossier est celui de la prod ($PROD) : le serveur dev tourne depuis ~/projects/lalalang-dev." >&2
    exit 1
fi
if [[ ! -f "$ENV_DEV" ]]; then
    echo "Pas de réglages dev : crée $ENV_DEV (voir server/README.md, « Le serveur dev »)." >&2
    exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_DEV"
set +a
PORT="${ASSIMIL_PORT:-6158}"
if [[ "$PORT" == 6157 ]]; then
    echo "Le port 6157 est celui de la prod : mets ASSIMIL_PORT=6158 dans $ENV_DEV." >&2
    exit 1
fi
if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
    echo "Le port $PORT est déjà pris : un serveur dev tourne déjà ?" >&2
    exit 1
fi

cd "$SERVEUR"
echo "Serveur dev : branche $(git branch --show-current) ($(git rev-parse --short HEAD)), port $PORT, réglages $ENV_DEV"
exec uv run uvicorn app.main:app --host 127.0.0.1 --port "$PORT"
