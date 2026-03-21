#!/bin/bash
set -e # Salir inmediatamente si un comando falla

# ==============================================================================
# TSOL (T-Solución Brasil) - Script de Despliegue Avanzado
# ==============================================================================

# Verificación de versión de Bash (mínimo 4.0 para arrays asociativos)
if (( BASH_VERSINFO[0] < 4 )); then
    echo "Error: Este script requiere Bash 4.0 o superior."
    exit 1
fi

# Colores para la interfaz
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Funciones de visualización
print_banner() {
    echo -e "${GREEN}"
    echo "================================================================="
    echo "          🚀 TSOL - SISTEMA DE DESPLIEGUE AUTOMATIZADO          "
    echo "================================================================="
    echo -e "${NC}"
}

print_step() {
    echo -e "\n${YELLOW}==>${NC} ${GREEN}$1${NC}"
}

print_error() {
    echo -e "\n${RED}Error:${NC} $1"
}

# ============================================================
# 0. Inicialización y Selección de Modo
# ============================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Variables de entorno por defecto
PROJECT_PATH="/var/www/tsolucionbrasil"
REPO_URL="https://github.com/ireunlocker/web_tusolucionbrasil.git"

print_banner

# Selección de modo
INSTALL_MODE=false
SETUP_MODE=false
SKIP_GIT=false

for arg in "$@"; do
    if [[ "$arg" == "--install" ]]; then INSTALL_MODE=true; fi
    if [[ "$arg" == "--setup" ]]; then SETUP_MODE=true; fi
    if [[ "$arg" == "--skip-git" ]]; then SKIP_GIT=true; fi
done

if [[ "$INSTALL_MODE" == true ]]; then
    echo -e "${YELLOW}MODO INSTALACIÓN COMPLETA ACTIVADO${NC}"
fi

if [[ "$SETUP_MODE" == true ]]; then
    echo -e "${YELLOW}MODO CONFIGURACIÓN NGINX/SSL ACTIVADO${NC}"
fi

# ============================================================
# 1. Instalación de Dependencias (Solo con --install)
# ============================================================
if [[ "$INSTALL_MODE" == true ]]; then
    print_step "Instalando dependencias base (requiere sudo)..."
    sudo apt-get update -y
    sudo apt-get install -y curl git nginx certbot python3-certbot-nginx build-essential
    
    # Instalación de Docker oficial para Ubuntu/Debian si no existe
    if ! command -v docker &> /dev/null; then
        echo "Instalando Docker Engine..."
        curl -fsSL https://get.docker.com -o get-docker.sh
        sudo sh get-docker.sh
        sudo usermod -aG docker "$USER"
        rm get-docker.sh
    fi
fi

# ============================================================
# 2. Verificación de Dependencias del sistema
# ============================================================
print_step "Verificando dependencias del sistema..."

check_cmd() {
    if ! command -v "$1" &> /dev/null; then
        print_error "$1 no está instalado. Por favor, instálalo antes de continuar."
        exit 1
    fi
}

check_cmd docker
check_cmd git
check_cmd nginx

# ============================================================
# 2. Configuración Inicial (Nginx & SSL) - Solo con --setup
# ============================================================
if [[ "$SETUP_MODE" == true ]]; then
    print_step "Configurando Nginx y SSL para los dominios..."
    
    read -p "Email para Certbot (SSL): " SSL_EMAIL
    if [[ -z "$SSL_EMAIL" ]]; then
        print_error "El email es requerido para el certificado SSL."
        exit 1
    fi

    declare -A DOMAINS=(
        ["tsolucionbrasil.com"]="8080"
        ["app.tsolucionbrasil.com"]="3000"
        ["api.tsolucionbrasil.com"]="3001"
    )

    for DOMAIN in "${!DOMAINS[@]}"; do
        PORT=${DOMAINS[$DOMAIN]}
        NGINX_CONF="/etc/nginx/sites-available/$DOMAIN"
        
        echo "Configurando $DOMAIN -> Puerto $PORT..."
        
        sudo bash -c "cat > $NGINX_CONF << EOF
server {
    listen 80;
    server_name $DOMAIN;

    location / {
        proxy_pass http://127.0.0.1:$PORT;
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
EOF"
        sudo ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/"
        sudo rm -f /etc/nginx/sites-enabled/default
        
        sudo systemctl restart nginx
        
        print_step "Generando SSL para $DOMAIN..."
        sudo certbot --nginx --non-interactive --agree-tos -m "$SSL_EMAIL" -d "$DOMAIN"
    done
    
    print_step "Configuración inicial completada."
fi

# ============================================================
# 2.5 Instalación del Proyecto en /var/www (Solo con --install)
# ============================================================
if [[ "$INSTALL_MODE" == true ]]; then
    print_step "Configurando el directorio de despliegue en $PROJECT_PATH..."
    
    if [[ ! -d "$PROJECT_PATH" ]]; then
        echo "Creando directorio $PROJECT_PATH..."
        sudo mkdir -p "$PROJECT_PATH"
        sudo chown "$USER":"$USER" "$PROJECT_PATH"
    fi

    if [[ "$SCRIPT_DIR" != "$PROJECT_PATH" ]]; then
        echo "Clonando/Sincronizando archivos en $PROJECT_PATH..."
        if [[ -d "$PROJECT_PATH/.git" ]]; then
            echo "El repositorio ya existe en el destino, saltando clonación."
        else
            # Si ya estamos en un repo git, intentamos copiar archivos locales en lugar de clonar de nuevo
            if [[ -d ".git" ]]; then
                echo "Sincronizando archivos locales hacia $PROJECT_PATH..."
                sudo cp -r . "$PROJECT_PATH/"
            else
                echo "Clonando desde GitHub..."
                git clone "$REPO_URL" "$PROJECT_PATH"
            fi
        fi
        
        echo -e "${GREEN}Cambiando al directorio oficial de despliegue...${NC}"
        cd "$PROJECT_PATH"
        SCRIPT_DIR="$PROJECT_PATH"
    fi
fi

# ============================================================
# 3. Despliegue de Aplicación (Core)
# ============================================================
print_step "Iniciando proceso de actualización de la aplicación..."

# Manejador de errores usando trap
handle_error() {
  print_error "El despliegue falló en la línea $1"
  exit 1
}
trap 'handle_error $LINENO' ERR

# 3.1 GitHub Sync
if [[ "$SKIP_GIT" == true ]]; then
    print_step "⏭️  Saltando sincronización con GitHub (--skip-git)"
else
    print_step "📥 Descargando últimos cambios de GitHub..."
    # Intentar descargar, pero no fallar si hay error de autenticación (útil si ya se sincronizó localmente)
    if ! git fetch origin main 2>/dev/null; then
        echo -e "${YELLOW}⚠️  Aviso: Error de autenticación en GitHub. Saltando sincro...${NC}"
        echo -e "   (Usa --skip-git para evitar este mensaje en el futuro)"
    else
        git reset --hard origin/main
        git pull origin main
    fi
fi

# 3.2 Carga de Variables de Entorno
print_step "🌐 Cargando variables de entorno..."

# Usar un método más robusto para exportar variables (maneja mejor espacios y caracteres especiales)
load_env() {
    if [[ -f "$1" ]]; then
        echo -e "  Cargando $1..."
        set -a
        # shellcheck disable=SC1090
        source "$1"
        set +a
        echo -e "  ${GREEN}✔${NC} $(basename "$1") cargado"
    else
        echo -e "  ${YELLOW}⚠️  Aviso: $1 no encontrado.${NC}"
    fi
}

load_env "app/backend/.env"
load_env "app/frontend/.env.local"

# Verificación para el build
if [[ -z "$NEXT_PUBLIC_SUPABASE_URL" ]]; then
    print_error "La variable NEXT_PUBLIC_SUPABASE_URL está vacía. Verifica app/frontend/.env.local"
    # No detenemos el script aquí, dejaremos que docker-compose falle si es necesario
fi

# 3.3 Limpieza Local
print_step "🧹 Limpiando artefactos locales..."
rm -rf app/backend/dist app/frontend/.next app/frontend/out || true

# 3.4 Docker Build & Up
print_step "🏗️ Construyendo imágenes y levantando contenedores (Docker)..."
docker builder prune -f
docker compose build --no-cache
docker compose up -d

# 3.5 Limpieza de Recursos Docker
print_step "🧹 Liberando espacio (Docker prune)..."
docker image prune -f || true

# ============================================================
# 4. Verificación de Salud
# ============================================================
print_step "🔍 Verificando estado de los servicios..."
sleep 5
SERVICES=("backend" "frontend" "landing")

for SERVICE in "${SERVICES[@]}"; do
    STATUS=$(docker compose ps "$SERVICE" -q 2>/dev/null || echo "")
    if [[ -z "$STATUS" ]]; then
       echo -e "  ${RED}❌ $SERVICE:${NC} NO ESTÁ CORRIENDO"
       docker compose logs --tail=20 "$SERVICE"
    else
       echo -e "  ${GREEN}✅ $SERVICE:${NC} Activo y funcionando"
    fi
done

# ============================================================
# 5. Finalización
# ============================================================
print_step "🔄 Recargando Nginx..."
if command -v systemctl &> /dev/null; then
  sudo systemctl reload nginx || echo -e "  ${YELLOW}⚠️  Aviso: Nginx no se pudo recargar.${NC}"
fi

echo -e "\n${GREEN}================================================================="
echo "        🎉 ¡DESPLIEGUE COMPLETADO CON ÉXITO!                     "
echo "================================================================="
echo -e "${NC}"
echo "Dominios activos:"
echo " - Landing:  https://tsolucionbrasil.com"
echo " - App:      https://app.tsolucionbrasil.com"
echo " - API:      https://api.tsolucionbrasil.com"
echo ""
