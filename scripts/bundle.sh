#!/usr/bin/env bash
# Empaqueta TODOS los compose (borde + SLC + SIGNexus) en un solo .tar para copiarlo
# al servidor sin clonar los repos. Usa `git archive` de cada repo (solo lo commiteado:
# sin .env, certificados ni claves). Uso: scripts/bundle.sh  → dist/sig-infra-<version>.tar
#
#   SLC_REPO     (default ../SLC-SIG_platform)
#   NEXUS_REPO   (default ../SIGNexus)
set -euo pipefail
cd "$(dirname "$0")/.."
INFRA="$PWD"
SLC_REPO="$(cd "${SLC_REPO:-../SLC-SIG_platform}" && pwd)"
NEXUS_REPO="$(cd "${NEXUS_REPO:-../SIGNexus}" && pwd)"

VERSION="$(git describe --tags --always --dirty=-wip)"
NAME="sig-infra-${VERSION}"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/$NAME" dist

sha() { printf '%s%s' "$(git -C "$1" rev-parse --short HEAD)" "$([[ -n "$(git -C "$1" status --porcelain)" ]] && echo ' (con cambios sin commitear: NO incluidos)')"; }

# 1) borde (este repo)
git archive --format=tar HEAD edge scripts Makefile README.md docs/runbook.md | tar -x -C "$STAGE/$NAME"

# 2) SLC-SIG_platform: conserva la disposición docker/ (los compose usan ../.env y ./nginx.conf)
mkdir -p "$STAGE/$NAME/slc"
git -C "$SLC_REPO" archive --format=tar HEAD \
  .env.example docker/docker-compose.yml docker/docker-compose.override.yml \
  docker/docker-compose.local.yml docker/docker-compose.dev.yml docker/docker-compose.ssl.yml \
  docker/docker-compose.sigdesk.yml docker/nginx.conf docker/init-db docker/Dockerfile \
  docker/entrypoint.sh | tar -x -C "$STAGE/$NAME/slc"

# 3) SIGNexus: los mismos compose que lleva su paquete de servidor
#    (deploy/windows-server/build-package.ps1, lista $textFiles), con la misma disposición.
mkdir -p "$STAGE/$NAME/signexus"
git -C "$NEXUS_REPO" archive --format=tar HEAD \
  BACKEND/compose.prod.yaml BACKEND/kong.prod.yml \
  deploy/beta/compose.infra.yaml deploy/beta/compose.overlay.yaml deploy/beta/beta.env.example \
  deploy/beta/postgres deploy/beta/edge \
  deploy/windows-server/compose.windows.yaml deploy/windows-server/compose.windows-edge.yaml \
  deploy/windows-server/compose.windows-sin-ia.yaml deploy/windows-server/compose.windows-sin-frontend.yaml \
  deploy/windows-server/nexus.env.example deploy/windows-server/README.md \
  | tar -x -C "$STAGE/$NAME/signexus"

cat > "$STAGE/$NAME/MANIFEST.txt" <<EOM
sig-infra:  $(sha "$INFRA")
slc:        $(sha "$SLC_REPO") ($(git -C "$SLC_REPO" branch --show-current))
signexus:   $(sha "$NEXUS_REPO") ($(git -C "$NEXUS_REPO" branch --show-current))
generado:   $(date -Iseconds)
EOM

cat > "$STAGE/$NAME/BUNDLE.md" <<'EOM'
# Bundle de despliegue SIG

Contiene SOLO los archivos de compose y lo que montan (configs, init de BD). No contiene
código fuente, `.env`, certificados ni claves: se colocan a mano en el servidor.

| Carpeta | Qué es | Archivos que debes crear |
|---|---|---|
| `edge/` | Borde nginx compartido (`make up`) | `edge/.env` (de `.env.example`), certs en `edge/certs/` |
| `slc/` | SLC-SIG_platform (`docker/docker-compose*.yml`) | `slc/.env` (de `.env.example`), `slc/docker/certs/` si usas ssl |
| `signexus/` | SIGNexus (compose de producción, Kong, overlays del servidor Windows) | Ninguno a mano: los crea su instalador (ver abajo) |

## Limitaciones: las imágenes no viajan en este .tar

- **SIGNexus** se instala con SU paquete (`SIGNexus-Servidor-<version>`, generado por
  `SIGNexus/deploy/windows-server/build-package.ps1`), que sí trae las imágenes, genera los
  secretos y hace respaldo antes de actualizar. `signexus/` aquí es la referencia de los
  compose con los que se probó este borde; no lo levantes a mano sobre una instalación viva.

Estos servicios de SLC se CONSTRUYEN desde código fuente. Sin el repo, `docker compose up`
falla en ellos salvo que lleves la imagen ya construida (`docker save` / `docker load`, o un
registry) y la referencies con `image:`:

- SLC: `web` y `poller` (`slc/docker/Dockerfile`, contexto = repo completo).

Lo que sí levanta sin código fuente: el borde y la infraestructura con imágenes públicas.

## Orden sugerido

1. `cd edge && cp .env.example .env` y `make -C .. network` (crea `sig-edge`).
2. SLC con su compose (`web` debe unirse a `sig-edge` como `slc-web`).
3. `make up` (borde): publica el 8091.
4. SIGNexus con `Instalar-Nexus.cmd`. Va DESPUÉS del borde: el instalador busca el contenedor
   que publica el 8091 y une Kong y la web a su red como `signexus-kong` y `signexus-frontend`.
5. `make smoke`. Corte y rollback: `docs/runbook.md`.
EOM

tar -cf "dist/${NAME}.tar" -C "$STAGE" "$NAME"
echo "dist/${NAME}.tar"
