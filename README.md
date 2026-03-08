# Next.js VPS Deployment Auto-Installer

Este repositorio contiene un script simplificado (`nextinstaller.sh`) para desplegar aplicaciones Next.js en un VPS (Ubuntu/Debian) de forma segura y rápida. Está optimizado para proyectos que utilizan Supabase, por lo que no incluye la instalación de bases de datos locales.

## Características:

- Instalación de dependencias (Node.js 20, PM2, Nginx, Certbot).
- Soporte para `npm` o `pnpm`.
- Soporte opcional para `Docker`.
- Seguridad mejorada con `ufw` y `fail2ban`.
- Configuración automática de Proxy Inverso (Nginx) y SSL (Let's Encrypt).
- Entorno aislado mediante un usuario `deploy`.

## Instalación:

Para descargar e iniciar el instalador en tu VPS, ejecuta el siguiente comando:

```bash
sudo apt update && sudo apt install -y git && git clone https://github.com/ireunlocker/nextinstaller.git nextinstaller && cd nextinstaller && sudo chmod +x nextinstaller.sh && sudo ./nextinstaller.sh
```

El script te guiará de forma interactiva para configurar tu proyecto.

## Actualizaciones Posteriores

Para actualizar tu código una vez instalado, ingresa a tu VPS y ejecuta:

```bash
sudo su - deploy
cd /home/deploy/tu_proyecto
git pull
pnpm install # o npm install
pnpm build
pm2 restart tu_proyecto
```

---

**Mejorado para: ireunlocker, flipoteca, lead_inmofinan.**
Sitio web: [www.ireunlocker.com](https://www.ireunlocker.com)
