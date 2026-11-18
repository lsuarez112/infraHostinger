# Cómo subir una demo nueva al KVM

## La respuesta corta

Una demo **no parte de la infra**. Es un repo propio, con su propio contenedor, que se desarrolla como cualquier app. Lo único que tiene que hacer es respetar un contrato para que el Traefik del KVM la encuentre y la publique en `https://lsuarez-tools.com/demos/<slug>`.

El repo `infraHostinger` solo se toca en un lugar: agregar la card en `landing/site/demos.json`. Traefik, el DNS y los certificados no se tocan.

De `infraHostinger` se copian dos archivos al repo de la demo y se adaptan:

- `demo-template/docker-compose.yml`
- `demo-template/.github/workflows/deploy.yml`

Como referencia de una demo ya funcionando: `lsuarez112/demo-rag` (Node + React, en `/demos/rag`).

## El contrato: qué tiene que respetar la demo

| # | Regla | Por qué |
|---|---|---|
| 1 | Tiene un `Dockerfile` y la app escucha en un puerto dentro del contenedor. | El KVM solo corre contenedores. |
| 2 | El compose **no publica puertos** (sin `ports:`) y el servicio está en la red externa `proxy`. | Todo el tráfico entra por Traefik. |
| 3 | El **slug** es único en el KVM, en minúsculas, solo letras, números y guiones. | Es la ruta pública y también el nombre del router en Traefik; dos demos con el mismo slug se pisan. |
| 4 | Las labels de Traefik son las de la plantilla: `priority=100`, entrypoint `websecure`, certresolver `le`. | La prioridad 100 es lo que hace que la demo le gane al panel, que usa 10. |
| 5 | La app funciona colgada de `/demos/<slug>/` y no de `/` (ver "Base path"). | Es lo que más se rompe: assets y llamadas a la API con rutas absolutas. |
| 6 | Tiene un endpoint `/health` que responde 200 sin gastar créditos ni depender de servicios externos. | Lo usa el healthcheck; Traefik no manda tráfico a un contenedor que no está sano. |
| 7 | El contenedor corre sin root, con `read_only`, `cap_drop: ALL` y `mem_limit`. | Es lo que trae la plantilla. Si la app necesita escribir, se agrega un `tmpfs` o un volumen. |
| 8 | Tiene acceso restringido: `demo-auth@file` (basic auth de Traefik) o login propio. `demo-ratelimit@file` va siempre. | Cada pedido puede gastar créditos de API. |
| 9 | Las claves van en los **Secrets** de GitHub Actions del repo, nunca en el código ni en *Variables*. | El workflow escribe el `.env` del servidor a partir de ellos. |

Dos cosas que Traefik aplica a todas las demos y no se pueden apagar desde la demo:

- `X-Frame-Options: DENY`: la demo no se puede embeber en un iframe.
- `X-Robots-Tag: noindex`: Google no la indexa.

## Paso a paso

### 1. En el repo de la demo

1. **Elegí el slug** (por ejemplo `facturas`) y fijate que no esté usado en `landing/site/demos.json`.
2. **`Dockerfile`** multi-stage, con `USER` no-root al final. Agregá un `.dockerignore` con `node_modules`, `.env`, `.git` y lo que no haga falta en la imagen.
3. **`docker-compose.yml`**: copiá el de `demo-template/`. Revisá:
   - `mem_limit`: la plantilla trae 512 MB. Medí cuánto usa tu app (`docker stats`) y dejá margen; `demo-rag` necesitó 1 GB.
   - Middlewares: si la app tiene login propio, sacá `demo-auth@file` de la lista.
   - Si el framework maneja su propio base path (Next.js, Express con prefijo), sacá el middleware `-strip`.
4. **Base path**: configuralo según la tabla de abajo.
5. **`/health`**: agregalo.
6. **`.github/workflows/deploy.yml`**: copiá el de `demo-template/` y cambiá lo marcado con `CAMBIAR`: el slug, el puerto y la lista de secrets de la app (aparece tres veces en el paso "Escribir .env").
7. **`.env.example`** con los nombres de las variables, sin valores. Y `.env` en `.gitignore`.

### 2. En GitHub

1. Creá el repo vacío. El nombre del repo define la carpeta en el servidor: `/srv/demos/<nombre-del-repo>`.
2. Cargá los secrets en Settings → Secrets and variables → Actions → **Secrets**.

Los de conexión son los mismos en todas las demos:

| Secret | Valor |
|---|---|
| `KVM_HOST` | la IP del KVM |
| `KVM_USER` | `deploy` |
| `KVM_SSH_KEY` | el contenido completo de `C:\Users\Usuario\.ssh\tools_deploy` |
| `KVM_KNOWN_HOSTS` | la línea `known_hosts` del KVM (la misma que en `demo-rag`) |

Para copiar la clave privada al portapapeles, en PowerShell:

```powershell
Get-Content $HOME\.ssh\tools_deploy -Raw | Set-Clipboard
```

Más los propios de la app (`ANTHROPIC_API_KEY`, etc.). Para Anthropic, usá la clave exclusiva de demos, con tope de gasto.

### 3. Desplegar

`git push` a `main`. El workflow sube el código al KVM, escribe el `.env` y levanta el contenedor. No hay que entrar al servidor. Si falta un secret, corta y dice cuál.

### 4. Agregar la card al panel

En `infraHostinger`, sumá una entrada en `landing/site/demos.json`:

```json
{
  "name": "Nombre de la demo",
  "desc": "Una o dos oraciones sobre qué hace.",
  "path": "/demos/<slug>/",
  "status": "En vivo",
  "tags": ["RAG", "LLM"]
}
```

Push, y en el KVM: `cd /srv/infra && git pull`. No hay que reiniciar nada.

### 5. Verificar

```bash
curl -I https://lsuarez-tools.com/demos/<slug>/health    # 200
curl -I https://lsuarez-tools.com/demos/<slug>           # 200 (o 401 si usa demo-auth)
```

Y en el navegador: que carguen los estilos y que las llamadas a la API no den 404 (pestaña Network). Si la página carga sin estilos, es el base path.

## Base path

Traefik saca `/demos/<slug>` antes de pasarle el pedido a la app, así que el servidor cree que está en `/`. El problema está en el navegador: una ruta absoluta como `/assets/app.js` o `/api/datos` apunta a `lsuarez-tools.com/assets/...` y da 404.

| Stack | Qué configurar |
|---|---|
| Vite + React | `base: '/demos/<slug>/'` en `vite.config.ts`. Llamadas a la API con `import.meta.env.BASE_URL` adelante. Si usa router, `basename`. |
| Next.js | `basePath: '/demos/<slug>'` y **sacar** el middleware `-strip` del compose. |
| Express / Fastify que sirve HTML | Rutas relativas en el HTML, o un `prefix` en el servidor y sacar el `-strip`. |
| API pura (sin frontend) | Nada. |

En `demo-rag` el base path se pasa como argumento de build (`BASE_PATH`) desde el compose, así la app sigue funcionando en `/` en la PC y en `/demos/rag/` en el KVM sin tocar código.

## Alternativa: subdominio

Si una app se complica mucho con el base path, se publica en `<slug>.lsuarez-tools.com` y no necesita saber nada de rutas.

1. **DNS, una sola vez**: registro `A` con nombre `*` apuntando a la IP del KVM.
2. En el compose de la demo, reemplazá las labels del router por:

```yaml
- traefik.http.routers.${DEMO_SLUG}.rule=Host(`${DEMO_SLUG}.lsuarez-tools.com`)
- traefik.http.routers.${DEMO_SLUG}.entrypoints=websecure
- traefik.http.routers.${DEMO_SLUG}.tls.certresolver=le
- traefik.http.routers.${DEMO_SLUG}.middlewares=demo-ratelimit@file,demo-auth@file
- traefik.http.services.${DEMO_SLUG}.loadbalancer.server.port=${APP_PORT}
```

   Sin `-strip` y sin `priority`.
3. En `demos.json`, `path` lleva la URL completa: `"https://<slug>.lsuarez-tools.com/"`.

El certificado del subdominio lo pide Traefik solo, la primera vez que levanta el contenedor.

## Problemas que ya aparecieron

| Síntoma | Causa | Arreglo |
|---|---|---|
| El contenedor se reinicia en bucle con "Read-only file system" | La app o su runtime escriben fuera de `/tmp`. | Agregar la ruta a `tmpfs`, o apuntar `HOME` y cachés a `/tmp`. |
| El contenedor muere sin error claro al cargar un modelo | Se pasó del `mem_limit`. | Medir con `docker stats` y subir el límite. |
| `npx algo` falla al arrancar | `npx` quiere escribir en `~/.npm`, que es de solo lectura. | Llamar al binario directo: `node_modules/.bin/algo`. |
| La demo da 404 aunque el contenedor está arriba | No está en la red `proxy`, le falta `traefik.enable=true`, o el healthcheck todavía no pasó. | `docker network inspect proxy` y `docker compose ps`. |
| Traefik rechaza una regla con `Host(...)` | En Traefik v3 `Host()` acepta un solo dominio. | Combinar con `\|\|`: `Host(a) \|\| Host(b)`. |
| La página carga sin estilos | Base path mal configurado. | Ver la tabla de arriba. |

Para diagnosticar en el KVM:

```bash
cd /srv/demos/<repo> && docker compose ps && docker compose logs --tail=50
cd /srv/infra/traefik && docker compose logs --tail=50 traefik
```

## Prompt para Claude Code en el repo de la demo

```
Preparame este repo para desplegarlo en mi KVM detrás de Traefik, siguiendo
NUEVA-DEMO.md del repo infraHostinger (lo tengo en D:\Proyectos\HostingerInfra\infra).
Slug: <slug>, puerto: <puerto>, ruta pública: /demos/<slug>.
Hacé: Dockerfile multi-stage con usuario no-root, .dockerignore, docker-compose.yml
y workflow de deploy tomados de demo-template, .env.example, endpoint /health y el
base path correcto para este framework. No toques secretos ni hagas push.
```
