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

print_banner

# --- Inputs Interactivos ---
echo -e "${YELLOW}🔹 Configuración inicial del proyecto:${NC}"
read -p "Nombre del proyecto (ej: tsolucionbrasil): " PROJECT_NAME
PROJECT_NAME=${PROJECT_NAME:-tsolucionbrasil}

read -p "URL del repositorio Git: " REPO_URL
REPO_URL=${REPO_URL:-https://github.com/ireunlocker/web_tusolucionbrasil.git}

read -p "Ruta de despliegue [/var/www/$PROJECT_NAME]: " PROJECT_PATH
PROJECT_PATH=${PROJECT_PATH:-/var/www/$PROJECT_NAME}

echo -e "\n${YELLOW}🔹 Configuración de Dominios:${NC}"
read -p "Dominio Web (Landing) [tsolucionbrasil.com]: " DOMAIN_WEB
DOMAIN_WEB=${DOMAIN_WEB:-tsolucionbrasil.com}

read -p "Dominio App (Frontend) [app.tsolucionbrasil.com]: " DOMAIN_APP
DOMAIN_APP=${DOMAIN_APP:-app.tsolucionbrasil.com}

read -p "Dominio API (Backend) [api.tsolucionbrasil.com]: " DOMAIN_API
DOMAIN_API=${DOMAIN_API:-api.tsolucionbrasil.com}

echo -e "\n${YELLOW}🔹 Configuración de Puertos (Internos):${NC}"
read -p "Puerto Web [8080]: " PORT_WEB
PORT_WEB=${PORT_WEB:-8080}

read -p "Puerto App [3000]: " PORT_APP
PORT_APP=${PORT_APP:-3000}

read -p "Puerto API [3001]: " PORT_API
PORT_API=${PORT_API:-3001}

# Selección de modo mediante argumentos
INSTALL_MODE=false
SETUP_MODE=false
SKIP_GIT=false

for arg in "$@"; do
    if [[ "$arg" == "--install" ]]; then INSTALL_MODE=true; fi
    if [[ "$arg" == "--setup" ]]; then SETUP_MODE=true; fi
    if [[ "$arg" == "--skip-git" ]]; then SKIP_GIT=true; fi
done

# Resumen de configuración
echo -e "\n${GREEN}Resumen de configuración:${NC}"
echo "  - Proyecto: $PROJECT_NAME"
echo "  - Web: $DOMAIN_WEB -> $PORT_WEB"
echo "  - App: $DOMAIN_APP -> $PORT_APP"
echo "  - API: $DOMAIN_API -> $PORT_API"
echo ""

if [[ "$INSTALL_MODE" == true ]]; then echo -e "${YELLOW}MODO INSTALACIÓN ACTIVADO${NC}"; fi
if [[ "$SETUP_MODE" == true ]]; then echo -e "${YELLOW}MODO CONFIGURACIÓN NGINX/SSL ACTIVADO${NC}"; fi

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
        ["$DOMAIN_WEB"]="$PORT_WEB"
        ["$DOMAIN_APP"]="$PORT_APP"
        ["$DOMAIN_API"]="$PORT_API"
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
        
        sudo systemctl restart nginx || echo "Aviso: Nginx no pudo reiniciarse. Verifica configuraciones."
        
        print_step "Generando SSL para $DOMAIN..."
        sudo certbot --nginx --non-interactive --agree-tos -m "$SSL_EMAIL" -d "$DOMAIN"
    done
    
    print_step "Configuración inicial de Nginx y SSL completada."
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
        echo "Cambiando archivos al directorio oficial de despliegue..."
        if [[ -d "$PROJECT_PATH/.git" ]]; then
            echo "El repositorio ya existe en el destino."
        else
            if [[ -d ".git" ]]; then
                sudo cp -r . "$PROJECT_PATH/"
            else
                git clone "$REPO_URL" "$PROJECT_PATH"
            fi
        fi
        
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
    if ! git fetch origin main 2>/dev/null; then
        echo -e "${YELLOW}⚠️  Aviso: Error al conectar con GitHub. Continuando con archivos locales...${NC}"
    else
        git reset --hard origin/main
        git pull origin main
    fi
fi

# 3.2 Configuración de Variables de Entorno
print_step "⚙️  Configurando variables de entorno para los 3 servicios..."

# Función para preparar archivos .env (crea desde .env.example si existe)
prepare_env() {
    local env_file="$1"
    local service_name="$2"
    local template="${env_file}.example"
    
    if [[ ! -f "$env_file" ]]; then
        echo -e "  Configurando $service_name..."
        if [[ -f "$template" ]]; then
            cp "$template" "$env_file"
            echo -e "  ${GREEN}✔${NC} Creado $env_file desde plantilla."
        else
            touch "$env_file"
            echo -e "  ${YELLOW}⚠️${NC} Creado $env_file vacío (no se encontró plantilla)."
        fi
    fi
}

# Asegurar que los archivos existan
prepare_env "app/backend/.env" "API (Backend)"
prepare_env "app/frontend/.env.local" "App (Frontend)"
# Landing/Web (si requiere variables específicas)
if [[ -d "app/landing" ]]; then
    prepare_env "app/landing/.env" "Landing (Web)"
fi

echo -e "\n${YELLOW}👉 ACCIÓN REQUERIDA:${NC}"
echo -e "El script se ha detenido para que puedas configurar tus credenciales."
echo -e "Por favor, abre otra terminal o usa el editor para ajustar los archivos en:"
echo -e "  - ${GREEN}$PROJECT_PATH/app/backend/.env${NC}"
echo -e "  - ${GREEN}$PROJECT_PATH/app/frontend/.env.local${NC}"
[[ -d "app/landing" ]] && echo -e "  - ${GREEN}$PROJECT_PATH/app/landing/.env${NC}"

echo -e "\n${YELLOW}Nota:${NC} Es crítico configurar NEXT_PUBLIC_SUPABASE_URL para el build de Frontend."
read -p "Presiona [Enter] una vez hayas guardado todos los archivos para continuar..." continue_build

# Carga de Variables para validación y uso en el script
load_env() {
    if [[ -f "$1" ]]; then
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
[[ -d "app/landing" ]] && load_env "app/landing/.env"

# Verificación crítica para el build
if [[ -z "$NEXT_PUBLIC_SUPABASE_URL" ]]; then
    print_error "La variable NEXT_PUBLIC_SUPABASE_URL está vacía. El build de Next.js podría fallar."
fi

# 3.3 Limpieza Local
print_step "🧹 Limpiando artefactos locales..."
rm -rf app/backend/dist app/frontend/.next app/frontend/out || true

# 3.4 Docker Build & Up
print_step "🏗️ Construyendo imágenes y levantando contenedores (Docker)..."
# Exportar puertos para Docker Compose
export PORT_WEB PORT_APP PORT_API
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
echo " - Landing:  https://$DOMAIN_WEB"
echo " - App:      https://$DOMAIN_APP"
echo " - API:      https://$DOMAIN_API"
echo ""
