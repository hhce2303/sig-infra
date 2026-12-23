# ADR-0002: nexus.sig.systems apunta a SIGNexus y SIG-Desk entra en retiro

- Estado: Propuesto (2026-12-23)
- Decide: Héctor Cruz (dueño del borde)
- Relacionado: ADR-0001 (capas nginx → Kong, un vhost por consumidor, un host a la vez)

## Contexto

SIGNexus es el sucesor de SIG-Desk y trae su propio stack: Kong (`signexus-kong`), web
(`signexus-frontend`) y un instalador para el servidor Windows. Este repo seguía apuntando al anterior:

- `nexus.sig.systems` servía un build estático y mandaba `/desk-api/` a `sigdesk-kong`;
- `make bundle` empaquetaba `SIG-Desk-Backend`;
- `orchestration/sigdesk/` instala los `.exe` del backend viejo.

Mientras tanto, los clientes de SIGNexus (Site Watch, ATLAS, KameeBridge) tienen documentada la URL
`https://nexus.sig.systems:8091/sigdesk-api/…`, que el borde no atendía. Su arc42/07 §7.3 ya dibuja
`/` → `signexus-frontend` y `/sigdesk-api/*` → `signexus-kong`.

SIGNexus también trae el vhost: una plantilla canónica (`deploy/windows-server/nexus.sig.systems.conf`,
commit `cbe62e0`) y `Conectar-Dominio.cmd`, que lo escribe en el nginx que publica el 8091. Eso resuelve los
servidores donde ese nginx es `SIGplatform-nginx`. En `sig-edge-nginx` el script se niega, porque este repo
ya tiene un sitio `nexus.sig.systems` sin sus marcas.

## Decisión

1. `nexus.sig.systems` manda `/sigdesk-api/*` a `signexus-kong:8000` y `/` a `signexus-frontend:8080`.
   Web y API salen de la misma versión del paquete y se actualizan y revierten juntas.
2. **El contrato del vhost es de SIGNexus.** Su plantilla es la canónica; aquí solo vive la adaptación para
   `sig-edge-nginx`, que toma TLS y cabeceras de `snippets/`. Un cambio se hace primero en la plantilla y
   después se trae por PR. El archivo lleva el texto `Kamee Nexus (signexus)` para que `nexus.ps1` lo dé
   por publicado.
3. `/desk-api/` se acepta como alias temporal del mismo Kong. Se retira cuando deje de aparecer en el log.
4. `desk.sig.systems` y `orchestration/sigdesk/` quedan **en retiro**: sin cambios y solo como rollback
   durante la observación. Después se borran junto con el stack `sigdesk-*`.
5. `make bundle` empaqueta los compose de SIGNexus en lugar de los de SIG-Desk. Las imágenes y la
   instalación siguen siendo del paquete de SIGNexus.

## Alternativas consideradas

- **Seguir con la web estática en `edge/sites/nexus`.** Publica en segundos, pero la web y la API se
  versionan por separado, y el build incluye URLs absolutas. Queda solo como rollback.
- **Dejar que `Conectar-Dominio.cmd` administre el vhost también en `sig-edge-nginx`.** Evita la copia, pero
  edita archivos de este checkout en el servidor, sin PR ni CI, y el siguiente `git pull` choca con ellos.
  Sigue siendo el camino cuando el 8091 lo publica `SIGplatform-nginx`.
- **Repuntar también `desk.sig.systems` a SIGNexus.** Quitaría el rollback y va contra "un host a la vez".

## Consecuencias

- Solo aplica donde `sig-edge-nginx` publica el 8091. Si lo publica otro nginx, este cambio no hace falta.
- Hay dos copias del vhost y nada comprueba que sigan iguales: depende de la revisión del PR.
- `/` pasa a depender del stack de SIGNexus: si está apagado, 502 en ese host. `api.` no se afecta.
- La tarea `SIGNexus-Deploy` (publica estáticos) deja de tener efecto y hay que deshabilitarla en el corte.
- **Este cambio no mueve datos.** SIGNexus arranca con su propia base: lo que solo exista en SIG-Desk hay
  que migrarlo o descartarlo explícitamente antes de borrar su stack.
- La CSP limita al navegador al mismo origen. SIGNexus no llama a SIGTools desde el navegador (su
  ADR-0077); un build viejo que sí lo haga no podrá iniciar sesión a través de este vhost.
