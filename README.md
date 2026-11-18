# infra — lsuarez-tools.com

Un Traefik en el KVM; cada demo es un repo/contenedor aparte que se cuelga en `lsuarez-tools.com/demos/<slug>`. El panel de cards vive en `/demos`.

```
lsuarez-tools.com/            -> redirige a /demos/
lsuarez-tools.com/demos       -> panel de cards (landing/)
lsuarez-tools.com/demos/rag   -> contenedor del repo rag-ingenieria
lsuarez-tools.com/demos/sql   -> contenedor del repo text-to-sql
gestion-servirepo.tech        -> a futuro, otro Host(...) en el mismo Traefik
```

## Puesta en marcha

1. **DNS** (en el proveedor del dominio): registro `A` de `lsuarez-tools.com` y de `www` apuntando a la IP del KVM. Esperar a que propague.
2. **Hardening** (una vez, como root, con tu clave SSH ya cargada):
   `sudo bash scripts/harden.sh`. Probá `ssh deploy@IP` en otra terminal antes de cerrar la sesión.
3. **Docker** instalado en el KVM, y la red compartida: `docker network create proxy`
4. **Copiar el repo** a `/srv/infra` (como `deploy`).
5. **Traefik**:
   ```bash
   cd /srv/infra/traefik
   cp .env.example .env            # poné tu email real (Let's Encrypt)
   mkdir -p letsencrypt logs && touch letsencrypt/acme.json && chmod 600 letsencrypt/acme.json
   htpasswd -cB dynamic/users.htpasswd tuusuario   # crea el usuario de basic auth
   docker compose up -d
   ```
6. **Panel**: `cd ../landing && docker compose up -d` → abrir `https://lsuarez-tools.com/demos`
7. **Cada demo nueva**: copiar `demo-template/` al repo de la demo, definir `DEMO_SLUG` y `APP_PORT` en su `.env`, y agregar la card en `landing/site/demos.json` (no hace falta reiniciar nada).

## Seguridad incluida

| Capa | Qué hace |
|---|---|
| Firewall (`ufw`) + firewall de Hostinger | Solo 22, 80, 443. Recomendado: replicar la regla en el panel de Hostinger. |
| SSH | Sin root, sin password, solo clave; límite de intentos + `fail2ban`. |
| HTTPS | Let's Encrypt automático, HTTP redirige a HTTPS, TLS ≥ 1.2, HSTS. |
| Socket de Docker | Traefik no lo monta: pasa por `socket-proxy` de solo lectura, en red interna. |
| Contenedores | `read_only`, `cap_drop: ALL`, `no-new-privileges`, límites de RAM/CPU. Ningún contenedor publica puertos: todo entra por Traefik. |
| Rate limit | General por IP, y más estricto en demos (`demo-ratelimit`) para cuidar tus créditos de API y frenar fuerza bruta. |
| Auth | `demo-auth` (basic auth en el borde) en cada demo; sacala si la app trae login propio. Usá una contraseña distinta por demo si querés (un `usersFile` por middleware). |
| Cabeceras | HSTS, nosniff, frame-deny, referrer-policy, `X-Robots-Tag: noindex` (que Google no indexe las demos), CSP estricta en el panel. |
| Secretos | `.env` solo en el servidor, fuera de git. Claves de API con **límite de gasto** en la consola de Anthropic. |
| Parches | `unattended-upgrades` para actualizaciones de seguridad del SO. |

## Ojo con las rutas (`/demos/rag`)

Traefik saca el prefijo antes de pasarle el pedido a la app, así que la app cree que está en `/`. El problema son los links y assets absolutos (`/assets/app.js`), que apuntarían a `lsuarez-tools.com/assets/...` y fallarían. Por demo:

- **Vite/React**: `base: '/demos/rag/'` en `vite.config.ts`, y `basename` en el router.
- **Next.js**: `basePath: '/demos/rag'`. Acá conviene **quitar** el `stripprefix` del compose.
- **Fastify/Express** que sirve API + HTML: usá rutas relativas, o un `prefix` y quitá el `stripprefix`.
- Si una demo se pone difícil, la salida limpia es un subdominio (`rag.lsuarez-tools.com`) con wildcard en el DNS; el resto de la infra no cambia.

## Prioridades de Traefik
Por defecto gana la regla más larga. El panel tiene `priority=10` y las demos `priority=100`, para que `/demos/rag` siempre le gane a `/demos`. No lo saques.

## Pendiente que conviene decidir
- Si las demos usan la clave de Anthropic, **cambiarla por una de uso exclusivo de demos** con tope de gasto.
- Backups: snapshot del VPS desde el panel de Hostinger antes de cambios grandes.
