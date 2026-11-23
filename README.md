# Ejercicio5Infraestructura

Infraestructura del proyecto admin-proyectos (repos hermanos: `Ejercicio5Cliente`, `Ejercicio5MyAPIGestor`).

## Entorno local (Docker Compose)
Requiere las tres carpetas en el mismo directorio padre.

    cp .env.example .env   # y edita DB_PASSWORD
    docker compose up --build

- Cliente: http://localhost:8080
- API: http://localhost:8081

Cada repo (`Ejercicio5Cliente`, `Ejercicio5MyAPIGestor`) trae su propio `Dockerfile`; Compose los usa.

## Despliegue en Render
Render solo permite una base Postgres gratuita por workspace, asi que la base del Gestor es **externa y gratuita** (Neon o Supabase). Anota host, nombre, usuario y contrasena; las bases externas exigen SSL (`DB_PARAMS=?sslmode=require`, ya incluido).

La API (`gestor-api`) y el Cliente (`gestor-cliente`) corren en plan gratuito. Hay tres formas de crearlos:

- **Ya creados** en el workspace GestoPago desde el asistente; solo faltan las variables `DB_HOST`, `DB_NAME`, `DB_USERNAME` y `DB_PASSWORD` de `gestor-api` (Dashboard > Environment).
- **Blueprint:** `render.yaml`. Render > New > Blueprint > este repo; pide las variables `DB_*` y `BACKEND_URL` (URL publica de `gestor-api`, p. ej. `https://gestor-api.onrender.com`).
- **Terraform:** carpeta `terraform/`.

      cd terraform
      cp terraform.tfvars.example terraform.tfvars   # datos de la base externa
      export RENDER_API_KEY=rnd_...                  # Dashboard > Account Settings > API Keys
      terraform init && terraform apply

  Si los servicios ya existen, importalos antes del `apply` para no duplicarlos:

      terraform import render_web_service.api srv-xxxx
      terraform import render_web_service.cliente srv-yyyy

La API crea las tablas sola (`JPA_DDL_AUTO=update`) y la base arranca vacia: registra un usuario desde `/register`. Para cargar los datos de ejemplo, ejecuta una vez `Ejercicio5MyAPIGestor/db/init/01-schema.sql` con `psql` (el script borra y recrea las tablas).

Notas del plan gratuito: los servicios se duermen tras 15 min sin trafico (la primera peticion tarda ~1 min) y comparten las 750 horas gratuitas mensuales del workspace.
