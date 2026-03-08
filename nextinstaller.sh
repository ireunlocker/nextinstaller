#!/bin/bash

# ==============================================================================
# Next.js Server Deployment Script
# ==============================================================================

# Variables
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Print banner function
print_banner() {
    clear
    echo -e "${GREEN}"
    echo "================================================================="
    echo "                 Next.js VPS Deployment Auto-Installer           "
    echo "================================================================="
    echo -e "${NC}"
}

print_step() {
    echo -e "\n${YELLOW}==>${NC} ${GREEN}$1${NC}"
}

print_error() {
    echo -e "\n${RED}Error:${NC} $1"
}

# ==============================================================================
# 1. Interactive Prompts
# ==============================================================================
print_banner

echo -e "Por favor, completa la siguiente información para tu proyecto Next.js:\n"

read -p "Nombre del proyecto (sin espacios, minúsculas): " PROJECT_NAME
if [[ -z "$PROJECT_NAME" ]]; then
    print_error "El nombre del proyecto no puede estar vacío."
    exit 1
fi

read -p "URL del repositorio de GitHub (ej. https://github.com/usuario/repo.git): " GITHUB_REPO
if [[ -z "$GITHUB_REPO" ]]; then
    print_error "La URL del repositorio no puede estar vacía."
    exit 1
fi

read -p "Dominio de la aplicación (ej. midominio.com): " DOMAIN
if [[ -z "$DOMAIN" ]]; then
    print_error "El dominio no puede estar vacío."
    exit 1
fi

read -p "Puerto de la aplicación Next.js (ej. 3000): " APP_PORT
if [[ -z "$APP_PORT" ]]; then
    APP_PORT=3000
    echo -e "Usando puerto por defecto: 3000"
fi

read -p "¿Instalar Docker? (y/n) [n]: " INSTALL_DOCKER
INSTALL_DOCKER=${INSTALL_DOCKER:-n}

echo -e "\nSelecciona el gestor de paquetes:"
echo "1) npm"
echo "2) pnpm"
read -p "Opción [1]: " PKG_MANAGER_CHOICE
if [[ "$PKG_MANAGER_CHOICE" == "2" ]]; then
    PKG_MANAGER="pnpm"
else
    PKG_MANAGER="npm"
fi

read -p "Email para Certbot (SSL): " SSL_EMAIL
if [[ -z "$SSL_EMAIL" ]]; then
    print_error "El email es requerido para el certificado SSL."
    exit 1
fi

echo -e "\n${YELLOW}Resumen de la configuración:${NC}"
echo "Proyecto: $PROJECT_NAME"
echo "Repo: $GITHUB_REPO"
echo "Dominio: $DOMAIN"
echo "Puerto: $APP_PORT"
echo "Docker: $INSTALL_DOCKER"
echo "Gestor de paquetes: $PKG_MANAGER"
echo "Email SSL: $SSL_EMAIL"
echo ""

read -p "¿Continuar con la instalación? (y/n) [y]: " CONTINUE
CONTINUE=${CONTINUE:-y}
if [[ "$CONTINUE" != "y" ]]; then
    echo "Instalación cancelada."
    exit 0
fi

# ==============================================================================
# 2. VPS Security Enhancements (UFW & Fail2Ban)
# ==============================================================================
print_step "Mejorando la seguridad del VPS..."

export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y ufw fail2ban

# Configure UFW
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

systemctl enable fail2ban
systemctl start fail2ban

# ==============================================================================
# 3. System Dependencies
# ==============================================================================
print_step "Instalando dependencias del sistema..."

apt-get install -y curl git nginx certbot python3-certbot-nginx build-essential

# Install Node.js v20
if ! command -v node &> /dev/null; then
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y nodejs
fi

# Install pm2
if ! command -v pm2 &> /dev/null; then
    npm install -g pm2
fi

# Install pnpm if selected
if [[ "$PKG_MANAGER" == "pnpm" ]]; then
    if ! command -v pnpm &> /dev/null; then
        npm install -g pnpm
    fi
fi

# Install Docker conditionally
if [[ "$INSTALL_DOCKER" == "y" ]]; then
    print_step "Instalando Docker..."
    if ! command -v docker &> /dev/null; then
        apt-get remove -y docker docker-engine docker.io containerd runc
        apt-get install -y apt-transport-https ca-certificates curl software-properties-common
        curl -fsSL https://download.docker.com/linux/ubuntu/gpg | apt-key add -
        add-apt-repository -y "deb [arch=amd64] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable"
        apt-get update -y
        apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
        systemctl enable docker
        systemctl start docker
    else
        echo "Docker ya está instalado."
    fi
fi

# ==============================================================================
# 4. Application Setup & Deployment
# ==============================================================================
print_step "Configurando el entorno de la aplicación..."

# Create deploy user if it doesn't exist
if ! id "deploy" &>/dev/null; then
    useradd -m -s /bin/bash deploy
    usermod -aG sudo deploy
fi

if [[ "$INSTALL_DOCKER" == "y" ]]; then
    usermod -aG docker deploy
fi

DEPLOY_DIR="/home/deploy/$PROJECT_NAME"

print_step "Clonando repositorio..."
if [ -d "$DEPLOY_DIR" ]; then
    echo "El directorio $DEPLOY_DIR ya existe. Eliminándolo para una instalación limpia..."
    rm -rf "$DEPLOY_DIR"
fi

sudo -u deploy git clone "$GITHUB_REPO" "$DEPLOY_DIR"
chown -R deploy:deploy "$DEPLOY_DIR"

print_step "Instalando dependencias y construyendo la aplicación..."

# Execute setup via deploy user
sudo -u deploy bash << EOF
cd "$DEPLOY_DIR"

# Create a basic .env file if it doesn't exist
if [ ! -f .env ]; then
    echo "NEXT_PUBLIC_SITE_URL=https://$DOMAIN" > .env
    echo "PORT=$APP_PORT" >> .env
fi

if [ "$PKG_MANAGER" = "pnpm" ]; then
    pnpm install
    pnpm run build
else
    npm install
    npm run build
fi

# Start with PM2
pm2 delete "$PROJECT_NAME" 2>/dev/null || true
pm2 start npm --name "$PROJECT_NAME" -- run start -- -p "$APP_PORT"
pm2 save
EOF

# Setup PM2 Startup script for deploy user
env PATH=$PATH:/usr/bin pm2 startup systemd -u deploy --hp /home/deploy 2>/dev/null || true

# ==============================================================================
# 5. Networking (Nginx & SSL)
# ==============================================================================
print_step "Configurando Nginx y SSL..."

NGINX_CONF="/etc/nginx/sites-available/$PROJECT_NAME"

cat > "$NGINX_CONF" << EOF
server {
    server_name $DOMAIN;

    location / {
        proxy_pass http://127.0.0.1:$APP_PORT;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \\\$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \\\$host;
        proxy_cache_bypass \\\$http_upgrade;
        proxy_set_header X-Real-IP \\\$remote_addr;
        proxy_set_header X-Forwarded-For \\\$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \\\$scheme;
    }
}
EOF

ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/"
rm -f /etc/nginx/sites-enabled/default

systemctl restart nginx

print_step "Generando Certificado SSL con Certbot..."
certbot --nginx --non-interactive --agree-tos -m "$SSL_EMAIL" -d "$DOMAIN"

print_step "¡Instalación completada exitosamente!"
echo -e "${GREEN}Tu aplicación de Next.js está corriendo en https://$DOMAIN${NC}"
echo -e "${YELLOW}Nota: No olvides agregar variables de entorno adicionales (ej. Supabase) en $DEPLOY_DIR/.env y reiniciar PM2 (pm2 restart $PROJECT_NAME)${NC}"
echo ""
