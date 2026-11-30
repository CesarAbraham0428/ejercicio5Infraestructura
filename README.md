# Ejercicio5Infraestructura

Infraestructura del proyecto admin-proyectos (repos hermanos: `Ejercicio5Cliente`, `Ejercicio5MyAPIGestor`). Tres servicios: PostgreSQL, API (puerto 8081) y Cliente (puerto 8080).

## Local (Docker Compose)
Requiere las tres carpetas en el mismo directorio padre.

    cp .env.example .env   # edita DB_PASSWORD
    docker compose up --build

Cliente: http://localhost:8080 · API: http://localhost:8081

## AWS (EC2 + Terraform) — despliegue principal
`terraform-aws/` crea con código una EC2 Ubuntu 24.04 (`t3.small`), su firewall (SSH solo desde tu IP y 8080 público), llave SSH e IP fija. El `user-data` instala Docker, clona los tres repos y levanta el stack, así que no hace falta base externa.

    ssh-keygen -t ed25519 -f ~/.ssh/gestor
    cd terraform-aws
    cp terraform.tfvars.example terraform.tfvars   # my_ip_cidr y db_password
    export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...   # usuario IAM con AmazonEC2FullAccess
    terraform init && terraform apply

Al terminar imprime `cliente_url` (http://IP:8080); el primer arranque tarda unos 10 min. Para borrar todo: `terraform destroy`.

Notas de la cuenta: el proyecto de AWS solo permite EC2 en su región asignada (`us-east-2`) y no requirió plan de pago. Detalle, flujo, verificación e incidencias resueltas en [terraform-aws/README.md](terraform-aws/README.md).

## Monitoreo (Prometheus + Grafana)
`docker-compose.monitoring.yml` + `monitoring/` suman Prometheus, Grafana y node-exporter. Las apps exponen métricas con Actuator en puertos internos (API 8091, Cliente 8092) que no se publican. Dashboard y alertas (servicio caído, CPU, memoria) se cargan solos desde archivos.

- Local: `docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d --build` → Grafana en http://localhost:3000 (admin / `GRAFANA_PASSWORD`, por defecto `admin`).
- AWS: `terraform apply` lo levanta; Grafana en `grafana_url` (puerto 3000 abierto solo a tu IP). Pide `grafana_password` en `terraform.tfvars`.
- Logs: Loki + Alloy (en Grafana: Explore → Loki, o el panel "Logs" del tablero). Trazas: agente OpenTelemetry → Tempo (Explore → Tempo).

## Render (alternativa, ya no es el despliegue principal)
`render.yaml` (Blueprint) y `terraform/` (proveedor Render) despliegan API y Cliente en plan gratuito con una base Postgres externa (Neon o Supabase, `DB_PARAMS=?sslmode=require`). Requieren las variables `DB_*` y `BACKEND_URL`.
