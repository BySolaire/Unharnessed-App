#!/bin/bash
# Prépare le moteur dans un dossier : scripts/moteur.sh <dossier>. Avec dist/engine, dist/atelier s'en sert aussi.
# Rien n'est utilisé sans correspondre à l'empreinte de moteur.txt. Les archives restent dans dist/moteur.
set -euo pipefail
[[ $1 == /* ]] && dest=$1 || dest=$PWD/$1
cd "$(dirname "$0")/.."
keep=dist/moteur
mkdir -p "$keep"
rm -rf -- "${dest:?}"
grep -v '^#' scripts/moteur.txt | while read -r name hash url; do
  file="$keep/$hash-${url##*/}"
  if ! echo "$hash  $file" | shasum -a 256 -c --status 2>/dev/null; then
    echo "Téléchargement : ${url##*/}"
    curl -fL --proto '=https' --retry 3 -sS -o "$file.part" "$url"
    echo "$hash  $file.part" | shasum -a 256 -c --status || { echo "Empreinte inattendue : $url" >&2; exit 1; }
    mv -f "$file.part" "$file"
  fi
  mkdir -p "$dest/$name"
  tar -xzf "$file" -C "$dest/$name" --strip-components 1
done
rm -f -- "$dest/uv/uvx"
cp assets/LICENSE-uv "$dest/uv/LICENSE"
"$dest/cli/unharnessed" --version >/dev/null
"$dest/uv/uv" --version >/dev/null
