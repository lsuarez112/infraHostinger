#!/usr/bin/env bash
# Endurece el VPS (Ubuntu/Debian). Correr UNA vez como root. Es idempotente.
# Antes: tener tu clave SSH publicada en el servidor (el script aborta si no hay).
set -euo pipefail

[ "$EUID" -eq 0 ] || { echo "Correr como root"; exit 1; }
DEPLOY_USER="${DEPLOY_USER:-deploy}"

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y ufw fail2ban unattended-upgrades apache2-utils

# 1) Usuario de deploy (sin password, solo clave SSH)
id "$DEPLOY_USER" &>/dev/null || adduser --disabled-password --gecos "" "$DEPLOY_USER"
install -d -m 700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "/home/$DEPLOY_USER/.ssh"
AK="/home/$DEPLOY_USER/.ssh/authorized_keys"
if [ ! -s "$AK" ] && [ -s /root/.ssh/authorized_keys ]; then
  cp /root/.ssh/authorized_keys "$AK"
fi
chown "$DEPLOY_USER:$DEPLOY_USER" "$AK" 2>/dev/null || true
chmod 600 "$AK" 2>/dev/null || true
if [ ! -s "$AK" ]; then
  echo "ERROR: $DEPLOY_USER no tiene clave SSH. Abortando para no dejarte afuera."
  exit 1
fi

# 2) SSH: sin root, sin passwords
cat > /etc/ssh/sshd_config.d/99-hardening.conf <<EOF
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
EOF
sshd -t
systemctl reload ssh 2>/dev/null || systemctl reload sshd

# 3) Firewall: solo SSH (con límite de intentos), HTTP y HTTPS
ufw default deny incoming
ufw default allow outgoing
ufw limit 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

# 4) fail2ban para SSH
cat > /etc/fail2ban/jail.d/sshd.local <<EOF
[sshd]
enabled = true
maxretry = 4
findtime = 10m
bantime = 1h
EOF
systemctl enable --now fail2ban
systemctl restart fail2ban

# 5) Parches de seguridad automáticos
dpkg-reconfigure -f noninteractive unattended-upgrades

# 6) Docker: rotación de logs (para que no llenen el disco) si no hay config previa
if command -v docker >/dev/null && [ ! -f /etc/docker/daemon.json ]; then
  cat > /etc/docker/daemon.json <<EOF
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }
EOF
  systemctl restart docker
fi
if command -v docker >/dev/null && getent group docker >/dev/null; then
  usermod -aG docker "$DEPLOY_USER"
fi

echo
echo "Listo. NO cierres esta sesión todavía."
echo "Abrí otra terminal y probá:  ssh $DEPLOY_USER@<IP>"
echo "Si entra, ya está. Desde ahora usá ese usuario (root ya no puede entrar por SSH)."
