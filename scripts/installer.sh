#!/usr/bin/env bash
# Installe une des deux apps sur l'iPhone.
#
#   scripts/installer.sh prod   # « lalalang » : depuis `main` à jour, sans modification locale
#   scripts/installer.sh dev    # « lalalang β » : depuis la branche courante, telle quelle
#
# La prod se compile en Release, la β dans la configuration Beta (AssimilES-beta.xcconfig :
# autre bundle id, donc ses propres données). Chacune a son dossier de compilation.
# LALALANG_IPHONE change l'appareil (`xcrun devicectl list devices`).
set -euo pipefail

IPHONE="${LALALANG_IPHONE:-F879736B-F338-594C-ABB2-C4049A71076F}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

refuser() { echo "Refusé : $*" >&2; exit 1; }

case "${1:-}" in
prod)
    CONFIGURATION=Release
    DOSSIER=build/prod
    [[ "$(git branch --show-current)" == main ]] || refuser "la prod s'installe depuis main (git switch main)."
    git fetch -q origin main
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] \
        || refuser "main n'est pas à jour avec origin/main (git pull --ff-only)."
    git diff --quiet HEAD || refuser "des modifications locales (git status)."
    # Un fichier non suivi sous AssimilES/ entrerait dans l'app (dossiers synchronisés d'Xcode).
    [[ -z "$(git status --porcelain --untracked-files=all -- AssimilES Resources AssimilES.xcodeproj '*.xcconfig')" ]] \
        || refuser "des fichiers non suivis dans l'app (git status)."
    ;;
dev)
    CONFIGURATION=Beta
    DOSSIER=build/beta
    git diff --quiet HEAD || echo "Note : la β part avec les modifications locales de $(git branch --show-current)."
    ;;
*)
    echo "Usage : scripts/installer.sh prod|dev" >&2
    exit 2
    ;;
esac

echo "Compilation de « $([[ $1 == prod ]] && echo lalalang || echo lalalang β) » ($CONFIGURATION), $(git branch --show-current) @ $(git rev-parse --short HEAD)…"
xcodebuild -project AssimilES.xcodeproj -scheme AssimilES -configuration "$CONFIGURATION" -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath "$DOSSIER" build -quiet

APP="$DOSSIER/Build/Products/$CONFIGURATION-iphoneos/AssimilES.app"
# La connexion à l'iPhone se coupe souvent au premier essai.
for essai in 1 2 3; do
    if xcrun devicectl device install app --device "$IPHONE" "$APP"; then
        echo "Installée."
        exit 0
    fi
    echo "Échec de l'installation (essai $essai/3). L'iPhone doit être déverrouillé." >&2
    sleep 5
done
exit 1
