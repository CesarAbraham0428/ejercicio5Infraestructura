# Despliegue en AWS con Terraform (IaC)

Esta carpeta crea con código, y de forma repetible, la infraestructura donde corre el proyecto en AWS. No se hace nada a mano en la consola (salvo crear una sola vez el bucket del estado): `terraform apply` crea todo y `terraform destroy` lo borra.

## Qué se despliega

Una sola máquina virtual (EC2) con Docker y un disco de datos aparte. Dentro corren los contenedores definidos en `../docker-compose.yml`, `../docker-compose.aws.yml` y `../docker-compose.monitoring.yml`:

    Internet --:8080--> [ EC2 m7i-flex.large, Ubuntu 24.04 ]
                          ├─ cliente  (Spring Boot, puerto 8080)  --red interna--> api
                          ├─ api      (Spring Boot, puerto 8081)  --red interna--> postgres
                          ├─ postgres (PostgreSQL 16)  ──datos──> /mnt/datos/pgdata  (disco EBS gestor-datos, 8 GB)
                          └─ prometheus, node-exporter, loki, alloy, tempo, grafana (:3000)

    Terraform ──estado──> bucket S3 (privado, cifrado, versionado, con bloqueo)

Solo el 8080 (Cliente) está abierto a todo internet. El 22 (SSH) y el 3000 (Grafana) solo aceptan las IPs de `my_ip_cidrs`. La API y la base de datos no son accesibles desde Internet.

## Qué crea cada archivo

| Archivo | Para qué sirve |
|---|---|
| `main.tf` | Backend remoto (S3), proveedor y los recursos de AWS (ver tabla siguiente). |
| `variables.tf` | Parámetros: región, tipo de instancia, IPs permitidas (`my_ip_cidrs`, lista), contraseñas de la base y de Grafana, URLs de los repos. |
| `outputs.tf` | Imprime la URL del Cliente, la de Grafana y el comando SSH al terminar. |
| `user-data.sh.tftpl` | Script que la máquina ejecuta en su primer arranque (cloud-init): espera y monta el disco de datos, instala Docker, clona los 3 repos, construye las imágenes y ejecuta `docker compose up`. Es la parte de **configuración**. |
| `terraform.tfvars.example` | Plantilla de valores. Se copia a `terraform.tfvars` (ignorado por git, contiene secretos). |
| `.terraform.lock.hcl` | Versión fijada del proveedor de AWS (sí se versiona). |

Recursos de AWS creados (`main.tf`):

| Recurso | Qué es |
|---|---|
| `backend "s3"` | No es un recurso: guarda el estado en el bucket S3 `gestor/terraform.tfstate`, cifrado y con bloqueo (`use_lockfile`). Requiere Terraform ≥ 1.10. |
| `aws_key_pair.gestor` | Sube la llave pública SSH (`public_key_path`, por defecto `~/.ssh/gestor.pub`) para poder entrar a la máquina. La llave privada nunca sale de la PC. |
| `aws_security_group.gestor` | Firewall: SSH (22) y Grafana (3000) solo desde `my_ip_cidrs`; Cliente (8080) abierto. |
| `aws_ebs_volume.datos` | Disco `gestor-datos` de 8 GB (gp3) en `us-east-2b`. Guarda los datos de PostgreSQL y **sobrevive al reemplazo de la instancia**. |
| `aws_iam_role.ssm` / `aws_iam_instance_profile.ssm` | Rol con `AmazonSSMManagedInstanceCore` para que `deploy.yml` ejecute el despliegue dentro de la instancia (AWS SSM) sin abrir el puerto 22. |
| `aws_instance.gestor` | La máquina: Ubuntu 24.04, `m7i-flex.large` (2 vCPU, 8 GB), disco raíz de 20 GB gp3, con el `user-data`. |
| `aws_volume_attachment.datos` | Adjunta el disco de datos a la instancia como `/dev/sdf` (con `skip_destroy`: al reemplazar la instancia AWS lo libera al terminarla). |
| `aws_eip.gestor` | IP pública fija, para que no cambie si la máquina se apaga y se prende o se reemplaza. |
| `data.aws_ami.ubuntu` | No crea nada: busca la imagen oficial de Ubuntu 24.04 (Canonical) en la región. |

## Flujo de ejecución

1. `terraform init` descarga el proveedor de AWS y se conecta al estado remoto en S3.
2. `terraform apply` autentica con las claves del usuario IAM `terraform`, compara lo que hay en AWS contra el código y crea lo que falta (9 recursos).
3. La EC2 arranca y cloud-init ejecuta `user-data.sh.tftpl`: espera a que se adjunte el disco de datos y lo monta en `/mnt/datos` (solo lo formatea la primera vez), instala Docker, hace `git clone` de los 3 repos en `/opt/app`, genera el `.env` con las contraseñas y levanta el stack. El primer build de Maven tarda unos 5-10 minutos después de que Terraform ya terminó.
4. La app queda en `http://<IP>:8080` (la IP la imprime `terraform apply` como `cliente_url`).

## Cómo reproducirlo

Requisitos: cuenta AWS, [Terraform](https://developer.hashicorp.com/terraform/install) ≥ 1.10, un usuario IAM `terraform` con la política `AmazonEC2FullAccess`, una política en línea de acceso al bucket del estado y otra (`gestor-ssm-deploy`) para crear el rol `gestor-ssm` y usar SSM (permisos exactos en el README de la raíz del proyecto, sección «Despliegue en la misma instancia»), su access key y **el bucket S3 ya creado** (ver el README de la raíz de este repo: pasos de una sola vez).

```powershell
ssh-keygen -t ed25519 -f $HOME\.ssh\gestor          # solo se sube la .pub
cd terraform-aws
copy terraform.tfvars.example terraform.tfvars       # completa my_ip_cidrs, db_password y grafana_password
$env:AWS_ACCESS_KEY_ID="..."                         # claves del usuario IAM; nunca al repo
$env:AWS_SECRET_ACCESS_KEY="..."
terraform init
terraform validate
terraform apply
```

También se puede ejecutar desde GitHub Actions con el workflow `deploy.yml` (ver el [README de este repositorio](../README.md)). Ojo: el `user-data` y la descripción del security group forman parte del recurso; cambiarlos (incluso un comentario del `user-data.sh.tftpl`) hace que `terraform apply` **reemplace la instancia** (`user_data_replace_on_change`) y se pierda el historial de Grafana. Los despliegues disparados por el CI de la API o el Cliente no reemplazan la instancia: actualizan el servicio que cambió por AWS SSM.

## Cómo verificar el despliegue

- Abrir `cliente_url` en el navegador y registrar un usuario en `/register` (frontend -> backend -> base de datos).
- Entrar por SSH con el comando que imprime `ssh`, y revisar:

```bash
sudo docker ps                                  # deben verse los 9 contenedores
df -h /mnt/datos                                # el disco de datos, en un dispositivo distinto del raíz
sudo tail -f /var/log/cloud-init-output.log     # avance del primer arranque
sudo docker exec ejercicio5infraestructura-postgres-1 psql -U postgres -d dbgestor -c 'select count(*) from usuario'
```

- Prueba de persistencia: registrar un usuario, volver a ejecutar el workflow `Desplegar` con `redeploy` activado (reemplaza la instancia) y comprobar que el usuario sigue en la base.

## Cómo borrar todo

```powershell
terraform destroy
```

Elimina la máquina, la IP, el firewall, la llave **y el disco de datos**, y deja de consumir créditos. **La base de datos se pierde con el disco**; el estado en S3 y el bucket no se tocan. Reemplazar solo la instancia (por ejemplo con `-replace=aws_instance.gestor`) sí conserva los datos.

## Bitácora de incidencias

| # | Problema | Diagnóstico | Corrección |
|---|---|---|---|
| 1 | `No valid credential sources found` | Las variables `AWS_*` no estaban en esa ventana de PowerShell (solo duran mientras la ventana siga abierta). | Definirlas de nuevo en la misma ventana. |
| 2 | `terraform.tfvars line 2: Argument or block definition required` | Se reemplazó el nombre de la variable en vez de su valor. | Dejar `my_ip_cidrs = ["<IP>/32"]`. |
| 3 | `explicit deny in a service control policy` en `DescribeImages`, `ssm:GetParameter`, `ImportKeyPair` y `CreateSecurityGroup` | La cuenta es un proyecto de la experiencia nueva de AWS: AWS administra una política de restricción que solo permite EC2 en la **región asignada al proyecto**. El código usaba `us-east-1`, que no es la asignada (la URL de la consola mostraba `us-east-2`). Es la causa más probable según la documentación de AWS; no se leyó la política completa. | Cambiar `region` por defecto a `us-east-2`. No hizo falta el plan de pago. |
| 4 | Aviso `Value for undeclared variable "ami_id"` | Quedó una variable del intento de poner la AMI a mano. | Es solo un aviso; se borra la línea `ami_id` de `terraform.tfvars`. |

Incidencia 5 (primer arranque): `additional privileges requested: pass "--allow=fs.read=.."` y `Failed to run module scripts_user` en `/var/log/cloud-init-output.log`. El Docker Compose instalado delega el build en `bake`, que exige permiso para leer los contextos `../Ejercicio5MyAPIGestor` y `../Ejercicio5Cliente` (fuera de la carpeta del compose); como el script tiene `set -e`, se detuvo y la app no levantó. Primer intento de corrección: `COMPOSE_BAKE=false`; **no funcionó** (el mismo error se repitió en la instancia recreada). Corrección final: `user-data.sh.tftpl` construye las dos imágenes con `docker build` (sin bake) y ejecuta `docker compose up -d` sin `--build`, de modo que Compose reutiliza las imágenes ya construidas. `terraform apply` reemplaza la instancia porque cambió el `user-data`.

Incidencias del estado remoto y del despliegue continuo:

| # | Problema | Diagnóstico | Corrección |
|---|---|---|---|
| 6 | El workflow `deploy.yml` aparecía fallido sin ningún job, con el nombre del archivo | Archivo inválido: se usó `${{ runner.temp }}` en el `env` del job, y el contexto `runner` solo existe dentro de los pasos. | Escribir la llave pública en un paso con `$RUNNER_TEMP` y exportar `TF_VAR_public_key_path` con `GITHUB_ENV`. |
| 7 | `ssh: connect to host … port 22: Connection timed out` y `Terraform` proponía reemplazar la instancia | (a) La IP pública del desarrollador cambió y el firewall solo aceptaba la anterior. (b) El `user_data` cambió porque `grafana_password` en `terraform.tfvars` ya no era la desplegada (`user_data_replace_on_change`). | (a) `my_ip_cidr` pasó a la lista `my_ip_cidrs` para aceptar varias redes. (b) Restaurar la contraseña desplegada y revisar el `plan` antes de aplicar. |
| 8 | Tras reemplazar la instancia, la app no levantaba: `failed to extract layer … content digest … not found`, contenedores `Exited` y el puerto 8080 rechazaba conexiones | Se había persistido todo `/var/lib/docker` en el disco de datos. Su caché de construcción (`CACHED`) apuntaba a capas guardadas en `/var/lib/containerd`, que está en el disco raíz de la instancia nueva y ya no existía. | El disco solo guarda los datos de PostgreSQL (`/mnt/datos/pgdata`, `docker-compose.aws.yml`); Docker y sus imágenes se reconstruyen limpios en cada instancia. |
| 9 | Dos ejecuciones seguidas de `Desplegar` reemplazaron la instancia dos veces; la primera falló por esperar 15 minutos | La API y el Cliente se subieron casi a la vez y cada CI disparó un despliegue; `concurrency` los puso en cola (como estaba previsto), pero el segundo reemplazó la instancia que el primero acababa de crear. | Se amplió la espera a 20 minutos. Subir un repositorio a la vez, o aceptar el reemplazo doble. |

## Decisiones y limitaciones

- **Terraform y no Ansible:** el aprovisionamiento (recursos de AWS) lo hace Terraform. La configuración de la máquina es mínima y cabe en un script cloud-init, así que Ansible no aporta.
- **Estado remoto en S3 (y no HCP Terraform):** la cuenta gratuita de HCP Terraform no permitió crear la organización (límite de organizaciones gratuitas por usuario). S3 ya estaba en la cuenta de AWS, cuesta centavos (cubierto por los créditos) y sirve igual a GitHub Actions.
- **Todo en una sola EC2:** es lo más barato y simple para una demo. No hay alta disponibilidad.
- **Datos en un disco EBS aparte:** protegen la base de datos de los reemplazos de instancia, pero no de un `terraform destroy` ni de un fallo del disco; no hay respaldos automáticos.
- **Secretos:** `db_password` queda en el `user-data` y en el estado (bucket privado y cifrado). `.gitignore` excluye `*.tfvars` y `*.tfstate*`; no subirlos ni incluirlos en evidencias. Mejora futura: AWS SSM Parameter Store.
- **IPs permitidas:** SSH y Grafana dependen de `my_ip_cidrs`; si cambias de red hay que actualizar la lista y aplicar.
- **Sin HTTPS:** el Cliente se sirve por HTTP en el puerto 8080.
- **Clonado desde GitHub sin credenciales:** los repos deben ser públicos.
