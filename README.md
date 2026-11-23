# Ejercicio5Infraestructura

Infraestructura del proyecto admin-proyectos (repos hermanos: `Ejercicio5Cliente`, `Ejercicio5MyAPIGestor`).

## Entorno local (Docker Compose)
Requiere las tres carpetas en el mismo directorio padre.

    cp .env.example .env   # y edita DB_PASSWORD
    docker compose up --build

- Cliente: http://localhost:8080
- API: http://localhost:8081

## Pendiente
- Terraform (Render): base Postgres + API + Cliente.
