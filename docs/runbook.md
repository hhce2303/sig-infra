# Runbook del borde

## Requisitos previos al corte (aplicados el 2026-10-10)

1. **SLC web en `sig-edge` con alias `slc-web`.** En SLC-SIG_platform, el servicio `web` debe unirse a la red externa `sig-edge` con `aliases: [slc-web]` (overlay propio, p. ej. `docker-compose.edge.yml`). Sin esto el borde responde 502 en `api.`.
2. **Volumen de media.** Confirmar el nombre real (`docker volume ls | grep media_data`) y ponerlo en `edge/.env` (`SLC_MEDIA_VOLUME`).
3. **Kong de SIG-Desk** (en retiro) se une a `sig-edge` como `sigdesk-kong` (`SIG-Desk-Backend/compose.edge.yaml`). SIGNexus se une solo, ver su sección.
4. **Django detrás del proxy:** `TRUST_PROXY_HEADERS=true` en SLC solo cuando el borde termine TLS (Fase 3).
5. Certificados manuales (si aplica) en `edge/certs/`; nunca en git.

## Corte (un host a la vez, ventana corta)

1. `make network && cd edge && docker compose config -q` y `make check`.
2. En el servidor, parar el nginx de SLC: `docker compose -f docker/docker-compose.yml stop nginx` (libera el puerto 8091).
3. `make up` en `sig-infra`.
4. `make smoke`. Verificar además: `/media/` de un plano indoor, un stream SSE de `/api/`, login de SIGNexus.
5. Observar una semana antes de borrar el nginx de SLC (Fase 2 → cierre).

## Rollback

1. `cd edge && docker compose down`.
2. En SLC: `docker compose -f docker/docker-compose.yml up -d nginx` (con los mismos overlays de antes).
3. `curl -I http://localhost:8091/api/v1/health/` para confirmar.

Tiempo esperado: menos de un minuto; el nginx de SLC no se borra hasta cerrar la observación.

## Operación

- Cambiar un vhost: PR → `make check` en CI → merge → en el servidor `git pull && make reload`.
- Si `nginx -t` falla en `make reload`, nginx sigue con la config anterior (no hay corte).
- Certificados manuales: reemplazar archivos en `edge/certs/` y `make reload`.

## Fase 3 — 8091 pasa a HTTPS (+ nexus.sig.systems)

Cambio con impacto: todo cliente que use `http://…:8091` recibe un 308 a `https://`. Los navegadores lo
siguen solos; los clientes de API que no siguen redirecciones deben cambiar su URL. Los que entran **por IP**
(`https://192.168.1.69:8091`) verán un aviso de certificado (el wildcard solo cubre `*.sig.systems`).

Previo:
1. Certificado en `edge/certs/sig_systems_cert.pem` (cert + intermedios) y `edge/certs/sig_systems_key.pem`.
   Verificar: `openssl x509 -in edge/certs/sig_systems_cert.pem -noout -subject -enddate` y que cert y clave coincidan.
2. `make check` en verde.

Corte (ventana corta, solo afecta a `sig-edge-nginx`):
1. `cd edge && docker compose up -d` (recrea el contenedor con el puerto 8091→443 y el mount de `sites/`).
2. `make smoke` (ya en HTTPS; verifica el certificado real).

Después, en SLC (su propio PR y ventana): `TRUST_PROXY_HEADERS=true` y añadir los orígenes `https://…:8091`
a `CSRF_TRUSTED_ORIGINS`, para que Django reconozca las peticiones como HTTPS.

Rollback: `git checkout <commit anterior> -- edge scripts && cd edge && docker compose up -d` (vuelve a HTTP en el 8091).

## Corte de nexus.sig.systems a SIGNexus (ADR-0002)

Solo cambia un archivo de vhost y se recarga: `api.` y `desk.` no se tocan. No mueve datos de SIG-Desk.

Previo (solo lectura):
1. ¿Quién publica el 8091? `docker ps --filter publish=8091 --format '{{.Names}}'` debe decir
   `sig-edge-nginx`. Si dice `SIGplatform-nginx`, el corte de la Fase 2 no está vigente en ese servidor:
   detente, este runbook no aplica.
2. SIGNexus instalado y sano, y unido a la red del borde. Los dos comandos deben responder:
   ```bash
   docker exec sig-edge-nginx wget -qO- http://signexus-kong:8000/auditoria/health
   docker exec sig-edge-nginx wget -qO- http://signexus-frontend:8080/healthz
   ```
   Si no resuelven, ejecutar `Iniciar-Nexus.cmd` con el borde encendido (ahí se une a la red).
3. Anotar el commit actual (`git rev-parse --short HEAD`): es el punto de rollback.

Corte:
1. `git pull`, `make check` y `make reload`. No hay que recrear el contenedor.
2. `make smoke`. Además, a mano: login, un ticket, adjunto y avisos en vivo; y una llamada con `API_KEY`.
3. Deshabilitar la publicación estática, que ya no tiene efecto:
   `Disable-ScheduledTask -TaskName SIGNexus-Deploy`.

Rollback: `git checkout <commit anterior> -- edge/nginx && make reload`. El build estático sigue en
`edge/sites/nexus/`. Lo que se haya creado en SIGNexus después del corte se queda en SIGNexus.

No ejecutar `Conectar-Dominio.cmd` en este borde: se niega, porque el sitio ya existe. El vhost se cambia en la
plantilla de SIGNexus y se trae aquí por PR.

**Retirar el alias `/desk-api/`** cuando esto lleve una semana en cero:
`docker logs --since 168h sig-edge-nginx 2>&1 | grep '"nexus.sig.systems"' | grep -c ' /desk-api/'`

## Retiro de SIG-Desk (después de observar el corte)

Cada paso lo aprueba Héctor. Los datos no se borran hasta el último.
1. Confirmar que nadie usa `desk.sig.systems` (mismo `grep`, con ese host).
2. Decidir qué datos de SIG-Desk se migran y cuáles se archivan. Respaldar sus bases y **probar la restauración**.
3. PR que borra `conf.d/desk.sig.systems.conf` y `orchestration/sigdesk/`; `make reload`.
4. Detener los servicios `SIGDesk-*` y el compose de SIG-Desk (`down`, **sin** `-v`).
5. Pasado el plazo de retención acordado, eliminar volúmenes y archivar el repo en GitHub.

## Certificado: cadena con firma cruzada (obligatorio al renovar)

El wildcard de GoDaddy cuelga de **GoDaddy TLS Root CA - R1**, una raíz nueva que no está en todos los
almacenes (Mozilla/Chrome en algunos equipos; Windows sí la trae). Si el borde sirve solo hoja + intermedio,
esos navegadores marcan "Not secure" y **bloquean las llamadas a `api.sig.systems`** (el login de SIGNexus
falla con "Preflight request failed" sin que la petición llegue al borde).

`edge/certs/sig_systems_cert.pem` debe contener, en este orden:
1. el certificado `*.sig.systems`;
2. `GoDaddy TLS Intermediate CA DV - R1v1`;
3. `GoDaddy TLS Root CA - R1` **firmada por `Go Daddy Root Certificate Authority - G2`** (firma cruzada).

2 y 3 vienen en el bundle público `https://certs.godaddy.com/repository/gd_bundle_dv-r1-g2.crt.pem`
(sus dos primeros certificados; el tercero es la raíz G2, que no hace falta servir). Verificar contra el
almacén de Mozilla antes de `make reload`:

```bash
openssl verify -CAfile /etc/ssl/certs/ca-certificates.crt -untrusted cadena.pem hoja.pem   # → OK
```
