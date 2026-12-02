# Ejercicio5Infraestructura

Infraestructura del proyecto admin-proyectos (repos hermanos: `Ejercicio5Cliente`, `Ejercicio5MyAPIGestor`). Tres servicios de aplicación: PostgreSQL, API (puerto 8081) y Cliente (puerto 8080), más el stack de monitoreo. Todo el despliegue en AWS está definido como código y se puede ejecutar desde tu equipo o desde GitHub Actions.

## Contenido

| Ruta | Qué es |
|---|---|
| `terraform-aws/` | IaC del despliegue en AWS (EC2, firewall, llave SSH, IP elástica, disco de datos y estado remoto en S3). Detalle en [terraform-aws/README.md](terraform-aws/README.md) |
| `.env.example` | Plantilla del `.env` local (`DB_NAME`, `DB_USERNAME`, `DB_PASSWORD`); en AWS lo genera el `user-data` |
| `docker-compose.yml` | Base: PostgreSQL + API + Cliente |
| `docker-compose.aws.yml` | Solo AWS: los datos de PostgreSQL van al disco EBS aparte (sobreviven al reemplazo de la instancia) |
| `docker-compose.monitoring.yml` | Suma Prometheus, node-exporter, Grafana, Loki, Alloy y Tempo |
| `monitoring/` | Configuración aprovisionada: tablero, alertas y orígenes de datos de Grafana; Prometheus, Loki, Tempo y Alloy |
| `k6/carga.js` | Prueba de carga controlada |
| `.github/workflows/ci.yml` | CI: valida Terraform y los archivos de Compose |
| `.github/workflows/deploy.yml` | Despliegue: `terraform apply` → espera a la app → prueba de carga con k6 |

## Local (Docker Compose)

Requiere las tres carpetas en el mismo directorio padre.

    cp .env.example .env   # edita DB_PASSWORD
    docker compose up --build

Cliente: http://localhost:8080 · API: http://localhost:8081

## AWS (EC2 + Terraform)

`terraform-aws/` crea con código una EC2 `m7i-flex.large` (8 GB, Ubuntu 24.04, región `us-east-2`), su firewall, la llave SSH, una IP fija y un disco EBS aparte para la base de datos. El `user-data` instala Docker, clona los tres repos, construye las imágenes y levanta el stack, así que no hace falta base de datos externa.

### Requisitos que se hacen una sola vez

1. **Llave SSH.** Solo se sube la parte pública.

        ssh-keygen -t ed25519 -f ~/.ssh/gestor

2. **Bucket S3 para el estado de Terraform.** Debe existir antes del primer `terraform init` (Terraform no puede crear el lugar donde guarda su propio estado). Privado, con versionado y sin acceso público. El nombre debe ser único en todo AWS; el que usa `main.tf` es `ejercicio-devops-bucket` (cámbialo ahí si reproduces el proyecto con otra cuenta).

        aws s3api create-bucket --bucket <nombre> --region us-east-2 --create-bucket-configuration LocationConstraint=us-east-2
        aws s3api put-public-access-block --bucket <nombre> --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
        aws s3api put-bucket-versioning --bucket <nombre> --versioning-configuration Status=Enabled

   (En este proyecto se creó desde la consola de AWS con el usuario principal, porque el usuario IAM `terraform` solo tiene permisos de EC2.)

3. **Permiso del usuario IAM `terraform` sobre ese bucket** (política en línea mínima, solo ese bucket):

        { "Version": "2012-10-17", "Statement": [
          { "Effect": "Allow", "Action": "s3:ListBucket", "Resource": "arn:aws:s3:::<nombre>" },
          { "Effect": "Allow", "Action": ["s3:GetObject","s3:PutObject","s3:DeleteObject"], "Resource": "arn:aws:s3:::<nombre>/*" } ] }

### Aprovisionar desde tu equipo

    cd terraform-aws
    cp terraform.tfvars.example terraform.tfvars   # my_ip_cidrs, db_password y grafana_password
    export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...   # usuario IAM `terraform`; nunca al repo
    terraform init && terraform plan && terraform apply

Al terminar imprime `cliente_url`, `grafana_url` y el comando `ssh`. La aplicación tarda unos 10 minutos en estar lista porque la instancia construye las imágenes desde cero. Para borrar todo: `terraform destroy` (**también borra el disco de datos**).

### Estado remoto

El estado de Terraform vive en S3 (`gestor/terraform.tfstate`), con cifrado y bloqueo por archivo (`use_lockfile`, exige Terraform 1.10 o superior). Así tu equipo y GitHub Actions comparten el mismo estado. El estado contiene `db_password`: el bucket debe seguir privado.

### Persistencia de los datos

Los datos de PostgreSQL (`/mnt/datos/pgdata`) están en un disco EBS (`gestor-datos`, 8 GB) que **no se destruye al reemplazar la instancia**. `docker-compose.aws.yml` sustituye el volumen de Docker por esa carpeta. Registrar un usuario y volver a ejecutar el despliegue no lo borra: el script `01-schema.sql` solo se ejecuta cuando la carpeta de datos está vacía y la API usa `ddl-auto=update`. Solo se pierden los datos si se destruye el disco (`terraform destroy` o reemplazar `aws_ebs_volume.datos`).

Solo se persisten los datos de la base: no se persiste `/var/lib/docker`, porque su caché de construcción apunta a capas de `/var/lib/containerd` (disco raíz) que no sobreviven al reemplazo (ver incidencia 8 en [terraform-aws/README.md](terraform-aws/README.md)).

### Acceso por IP

SSH (22) y Grafana (3000) solo aceptan las IPs de `my_ip_cidrs`, una lista (`["<IP>/32", ...]`) para poder usar varias redes (casa, universidad...). La IP pública de casa puede cambiar: antes de una demostración comprueba la tuya (`https://checkip.amazonaws.com`) y, si no está en la lista, agrégala y aplica de nuevo (cambia solo el firewall). El Cliente (8080) es público.

Notas de la cuenta: el proyecto de AWS solo permite EC2 en su región asignada (`us-east-2`) y no requirió plan de pago.

## Despliegue automático (GitHub Actions)

`.github/workflows/deploy.yml` encadena: **`terraform apply` → espera a que `:8080` responda (hasta 20 min) → prueba de carga con k6**. Los umbrales de `k6/carga.js` hacen fallar el job si no se cumplen, y los resultados quedan como artifact `resultados-k6` (`resultados-k6.txt`, `resumen-k6.json` y el reporte HTML `reporte-k6.html`). El workflow ya corrió completo en verde el 1 de diciembre de 2026.

Se dispara de dos formas:

| Disparo | Qué hace |
|---|---|
| `repository_dispatch` (`app-ci-passed`) | Lo envía el CI de la API o del Cliente cuando termina en verde en `main` (JaCoCo, SonarCloud, Semgrep e imagen ya pasaron). **No reemplaza la instancia**: por AWS SSM ejecuta en ella `git pull`, `docker build` y `docker compose up -d --no-deps` **solo del servicio que cambió** (API o Cliente, según el repo que disparó el despliegue), así el otro no se reinicia. Grafana y Prometheus siguen arriba, así que se ve la API/Cliente caer unos segundos y volver. Necesita permisos SSM en el usuario de AWS (ver más abajo). |
| Manual (Actions → Desplegar → *Run workflow*) | Con `redeploy` apagado solo aplica los cambios de Terraform (sin cambios no toca nada) y mide. Con `redeploy` activado reemplaza la instancia (despliegue limpio; la monitorización se reinicia y tarda unos minutos). |

Los despliegues se ejecutan de uno en uno (`concurrency`); si la API y el Cliente se suben a la vez, el segundo espera al primero y vuelve a actualizar la instancia.

**Permisos de AWS** del usuario cuyas llaves están en los secretos, además de los de EC2/S3: `ssm:SendCommand`, `ssm:GetCommandInvocation` y `ssm:DescribeInstanceInformation`; y, para que Terraform cree el rol de SSM, `iam:CreateRole`, `iam:AttachRolePolicy`, `iam:CreateInstanceProfile`, `iam:AddRoleToInstanceProfile`, `iam:PassRole`, `iam:GetRole`, `iam:GetInstanceProfile`, `iam:List*` (rol y perfil) y `ec2:AssociateIamInstanceProfile`/`ec2:DescribeIamInstanceProfileAssociations`.

**Secretos del repositorio** (Settings → Secrets and variables → Actions → *Repository secrets*):

| Secreto | Valor |
|---|---|
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | Llave de acceso del usuario IAM `terraform` (conviene una llave propia para GitHub, revocable) |
| `TF_VAR_db_password`, `TF_VAR_grafana_password` | **Los mismos** que en `terraform.tfvars`; si difieren, Terraform recrea la instancia |
| `TF_VAR_my_ip_cidrs` | Lista en formato HCL: `["1.2.3.4/32","5.6.7.8/32"]` |
| `SSH_PUBLIC_KEY` | Contenido de `~/.ssh/gestor.pub` (la llave pública no es secreta, pero así se mantiene junto al resto) |

El CI de la API y del Cliente necesita además el secreto `INFRA_DISPATCH_TOKEN` (token de grano fino con acceso solo a este repositorio y permiso *Contents: write*); sin él solo muestran una advertencia y no despliegan.

## CI

`.github/workflows/ci.yml` valida en cada `push` y *pull request*: `terraform fmt -check`, `init -backend=false` y `validate` de `terraform-aws`, y `docker compose config` del compose base, del de AWS y del de monitoreo. No toca AWS.

## Monitoreo (Prometheus + Grafana)

`docker-compose.monitoring.yml` + `monitoring/` suman Prometheus, Grafana, node-exporter, Loki, Alloy y Tempo. Las apps exponen métricas con Actuator en puertos internos (API 8091, Cliente 8092) que no se publican. Tablero y 4 alertas (servicio caído, CPU, memoria y errores 5xx) se cargan solos desde archivos.

- Local: `docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d --build` → Grafana en http://localhost:3000 (admin / `GRAFANA_PASSWORD`, por defecto `admin`).
- AWS: el despliegue lo levanta; Grafana en `grafana_url` (puerto 3000 abierto solo a las IPs de `my_ip_cidrs`). La contraseña sale de `grafana_password`.
- Logs: Loki + Alloy (en Grafana: Explore → Loki, o el panel "Logs" del tablero, que se controla con el selector **Servicio** y el cuadro **Filtrar logs** de la barra superior del tablero). Alloy descubre contenedores nuevos cada 5 s (`refresh_interval`); ese cambio, como cualquier cambio en `monitoring/` salvo los dashboards, requiere un `redeploy` manual porque el despliegue por servicio no reinicia Alloy, Prometheus, Loki ni Tempo.
- Tablero: Disponibilidad muestra «Arriba»/«Caído» (mapeo de `up`); Errores 5xx muestra 0 cuando no hay errores (consulta con `or sum by (job) (0 * up{...})`; sin ella Prometheus no crea la serie y el panel decía «No data»). Trazas: agente OpenTelemetry → Alloy (puerto 4317 interno, descarta los spans de `/actuator/*`, que son el scrape de Prometheus) → Tempo (Explore → Tempo).

### Aplicar cambios de `monitoring/` o del compose en la instancia

El despliegue por servicio no reinicia Alloy, Prometheus, Loki ni Tempo. Para aplicar un cambio de esos archivos (o del `docker-compose.monitoring.yml`) sin `redeploy` ni perder el historial, por SSH:

    cd /opt/app/ejercicio5Infraestructura && sudo git pull --ff-only
    C="sudo docker compose -f docker-compose.yml -f docker-compose.aws.yml -f docker-compose.monitoring.yml"
    $C up -d              # recrea solo los servicios cuya definicion cambio (la API y el Cliente se caen unos segundos si cambio su entorno)
    $C restart alloy      # necesario si solo cambio config.alloy: el archivo esta montado, no se relee solo

### Probar las alertas y ver las trazas

Alertas: Grafana → ☰ → **Alerting → Alert rules** → carpeta **Gestor**. Cada regla pasa de **Normal** a **Pending** (se cumple la condición, falta el tiempo `for`) y a **Firing**; la pestaña **History** de la regla muestra los cambios. No hay *contact point*, así que no llegan notificaciones. Define `C` como en la sección anterior y, en la instancia:

| Alerta | Cómo provocarla | Tarda en disparar |
|---|---|---|
| Servicio caído | `$C stop api` (restaurar: `$C start api`) | 1–3 min |
| Errores 5xx altos (> 5 %) | Con la API detenida: `for i in $(seq 1 300); do curl -s -o /dev/null -X POST http://localhost:8080/consultarProyectos; sleep 1; done`. El Cliente responde 500 porque no captura el error de la API. | 4–7 min (promedio de 5 min + `for` 2 min) |
| CPU alta (> 85 %) | `for i in 1 2; do timeout 240 yes > /dev/null & done` | ≈ 3–4 min |
| Memoria alta (> 90 %) | No saturar la memoria real. En Grafana, **More → Duplicate** de la regla con umbral 20 (las provisionadas no se editan) y borrar la copia al terminar. | ≈ 2 min |

Trazas: Grafana → **Explore** → origen **Tempo** → **Search** → *Service Name* `cliente` o `api` → **Run query** → clic en un Trace ID para ver la cascada (cliente → api → base de datos). Hace falta tráfico que llegue a la API (por ejemplo abrir `/inicio` o `POST /consultarProyectos`); `GET /login` solo toca al Cliente. En la pestaña **TraceQL**: `{ status = error }` o `{ duration > 500ms }`. Desde un log con `trace_id=` el botón **Tempo** abre su traza, y **Logs for this span** vuelve al log. Los spans de `/actuator/*` (scrape de Prometheus) se descartan en Alloy; los de archivos estáticos (`GET /**`) siguen apareciendo.

## Prueba de carga (k6)

`k6/carga.js`: escenario de ~4 minutos (sube a 10 usuarios virtuales, luego a 50, sostiene 2 minutos y baja), solo lecturas. Umbrales: errores < 1 % y p95 < 800 ms (< 1000 ms en la consulta que llega a la API). Solo se ejecuta contra la instancia propia. Desde el workflow corre automáticamente en el runner de GitHub Actions contra la IP elástica de AWS; a mano:

    docker run --rm -i -e BASE_URL=http://<IP>:8080 grafana/k6 run - < k6/carga.js

Última ejecución (1 de diciembre de 2026, 50 usuarios virtuales, desde el workflow): 14 343 peticiones (59.0 req/s), p95 global 72.7 ms, p95 de la consulta a la API 46.7 ms, 0 % de errores y los tres umbrales cumplidos. El análisis completo está en el informe técnico entregado (sección 10).

## Seguridad y limitaciones

- Sin contraseñas, tokens ni llaves privadas en el repositorio: `.env`, `*.tfvars`, `*.tfstate*` y `respaldo*.sql` están en `.gitignore`.
- El estado (con `db_password`) vive en un bucket S3 privado, cifrado y versionado. Mejora futura: SSM Parameter Store para las contraseñas.
- La zona de disponibilidad del disco de datos está fija en `us-east-2b` (un EBS solo se adjunta a instancias de su misma zona).
- Cada despliegue desde el CI reconstruye las imágenes en la misma instancia (la app responde con la versión vieja hasta el intercambio de contenedores, unos segundos). Los cambios en los archivos de `monitoring/` no se recargan solos: requieren un despliegue manual con `redeploy`.
- Una sola instancia: sin alta disponibilidad ni HTTPS.
- Costo: una `m7i-flex.large` consume créditos del plan gratuito; ejecuta `terraform destroy` cuando no la uses (recuerda que borra también los datos).
