# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Qué es

Configuración (Docker Compose + Traefik v3) de un VPS Hostinger KVM 2 que sirve `lsuarez-tools.com`: un panel de demos en `/demos` y cada demo en `/demos/<slug>`. Cada demo es un repo y un contenedor aparte; este repo solo contiene el proxy, el panel y la plantilla que copian las demos. La puesta en marcha paso a paso y la tabla de seguridad están en [README.md](README.md).

## Reglas

- **Antes de tocar el servidor, mostrame el comando y esperá mi OK.** Vale para todo lo que corra por SSH en el KVM.
- No hacer `git push` sin que te lo pida.
- Ningún contenedor publica puertos salvo Traefik (80/443); todo lo demás entra por la red Docker externa `proxy`.
- Prioridades de routers: demos `priority=100`, panel `priority=10`. No cambiarlas.
- Secretos (`.env`, `traefik/dynamic/users.htpasswd`, `traefik/letsencrypt/`) nunca van a git; ya están en `.gitignore`.

## Comandos

No hay build, lint ni tests. Para validar un cambio en local sin levantar nada:

```bash
docker compose -f traefik/docker-compose.yml config
docker compose -f landing/docker-compose.yml config
DEMO_SLUG=x APP_PORT=3000 docker compose -f demo-template/docker-compose.yml config
bash -n scripts/harden.sh
```

En el servidor el repo vive en `/srv/infra` y se actualiza con `git pull`. Qué hace falta después depende de lo que cambió:

| Cambio | Para aplicarlo |
|---|---|
| `landing/site/*` (incluye `demos.json`) | nada: es un bind mount de solo lectura en nginx |
| `traefik/dynamic/*.yml` | nada: el file provider tiene `watch=true` |
| labels o `command` de cualquier compose | `docker compose up -d` en esa carpeta (recrea el contenedor) |

Verificación tras un cambio de ruteo: `https://lsuarez-tools.com/demos` abre el panel, `https://lsuarez-tools.com` redirige a `/demos/`, `curl -I http://lsuarez-tools.com` redirige a HTTPS.

## Arquitectura

**Dos fuentes de configuración dinámica en Traefik.** Los routers y servicios salen de las *labels* de cada contenedor (provider Docker); los middlewares compartidos y las opciones TLS salen de [traefik/dynamic/middlewares.yml](traefik/dynamic/middlewares.yml) (provider file). Por eso los middlewares compartidos se referencian con sufijo `@file` (`demo-ratelimit@file`, `demo-auth@file`) y los definidos por labels van sin sufijo (`landing-strip`, `${DEMO_SLUG}-strip`).

**Traefik no monta el socket de Docker.** Lee los contenedores a través de `socket-proxy` (solo `CONTAINERS=1`, `POST=0`) por la red interna `socket`. Con `exposedbydefault=false`, un contenedor solo se enruta si lleva `traefik.enable=true`, y tiene que estar en la red `proxy`.

**Lo que aplica a todo sin declararlo.** El entrypoint `websecure` lleva `secure-headers@file` y `global-ratelimit@file`, así que toda respuesta sale con HSTS, `frameDeny`, `X-Robots-Tag: noindex` y límite de 100 req/s por IP. Una demo que necesite ser embebida en un iframe o indexada choca con esto. La opción TLS `modern` usa `sniStrict: true`: un host sin certificado emitido no responde.

**Panel vs. demos.** El router `landing` matchea `/demos` y `/demos/*` con prioridad 10; el de cada demo matchea `/demos/<slug>` con prioridad 100 y le gana. Ambos hacen `stripprefix`, así que el contenedor cree que está en `/`:

- El panel (nginx sin privilegios, puerto 8080) sirve `landing/site/` y por eso sus archivos se referencian con ruta absoluta `/demos/...` (`/demos/app.js`, `/demos/demos.json`). Su CSP es `default-src 'self'`: nada de scripts o estilos inline ni CDNs. `app.js` arma las cards solo con `textContent`.
- El router `landing` solo matchea el host sin `www`; `www.lsuarez-tools.com` únicamente tiene el redirect de `/` (router `root-redirect` sobre `noop@internal`).
- En las demos, los frameworks que manejan su propio base path (Next.js con `basePath`, Fastify/Express con `prefix`) deben **quitar** el `stripprefix` del compose; Vite usa `base` + `basename` y lo conserva. La salida alternativa es rutear por subdominio con `Host(...)`, sin `stripprefix` ni `priority`.

**Plantilla de demo** ([demo-template/](demo-template/)). `DEMO_SLUG` se usa a la vez como segmento de la URL y como nombre del router, del servicio y del middleware, así que tiene que ser único entre demos. El orden de middlewares es prefijo → rate limit → basic auth; `demo-auth` se saca si la app trae login propio. El contenedor es `read_only` con `tmpfs` en `/tmp`: si la app escribe en otro lado hay que agregar un tmpfs o volumen.

**Deploy de demos.** El workflow de la plantilla entra por SSH como `deploy` y hace `git reset --hard origin/main` + `docker compose up -d --build` en `/srv/demos/<nombre del repo en GitHub>`. El directorio es el nombre del repo, no el slug, y el `.env` de la demo sobrevive porque no está versionado.

**Variante en uso para repos privados** (`lsuarez112/demo-rag`, en `/demos/rag`). Su workflow no clona en el servidor: hace `rsync` del checkout a un `APP_DIR` fijo (`/srv/demos/rag-ingenieria`), escribe el `.env` del servidor a partir de los secrets del repo y recién ahí hace `docker compose up -d --build`. Así el KVM no necesita una deploy key por repo y las claves de la app viven solo en GitHub. Secrets de conexión: `KVM_HOST`, `KVM_USER`, `KVM_SSH_KEY` (clave `tools_deploy`, compartida por todas las tools y distinta de la de ServiRepo) y `KVM_KNOWN_HOSTS`. Para una demo nueva conviene copiar ese workflow antes que el de la plantilla.

**Agregar una card al panel**: una entrada en [landing/site/demos.json](landing/site/demos.json) con `name`, `desc`, `path` y opcionalmente `status` y `tags`. `path` puede ser una ruta (`/demos/rag/`) o una URL completa para demos en subdominio.

## Detalles que rompen fácil

- En labels de compose, `$` se escapa como `$$` (ver el `redirectregex` del panel).
- `scripts/harden.sh` deshabilita el login de root y por password: aborta si `deploy` no tiene clave, y hay que probar `ssh deploy@IP` en otra terminal antes de cerrar la sesión de root.
- `acme.json` debe existir con `chmod 600` antes del primer `up`, o Traefik no guarda certificados.
- El KVM 2 es chico: respetar `mem_limit`/`cpus` de la plantilla al sumar demos.
