# Despliegue en AWS con Terraform (IaC)

Esta carpeta crea con código, y de forma repetible, la infraestructura donde corre el proyecto en AWS. No se hace nada a mano en la consola: `terraform apply` crea todo y `terraform destroy` lo borra.

## Qué se despliega

Una sola máquina virtual (EC2) con Docker. Dentro corren tres contenedores definidos en `../docker-compose.yml`:

    Internet --:8080--> [ EC2 t3.small, Ubuntu 24.04 ]
                          ├─ cliente  (Spring Boot, puerto 8080)  --red interna--> api
                          ├─ api      (Spring Boot, puerto 8081)  --red interna--> postgres
                          └─ postgres (PostgreSQL 16, volumen pgdata)

Solo el puerto 8080 (Cliente) y el 22 (SSH, solo desde la IP del autor) están abiertos. La API y la base de datos no son accesibles desde Internet.

## Qué crea cada archivo

| Archivo | Para qué sirve |
|---|---|
| `main.tf` | Los recursos de AWS (ver tabla siguiente). |
| `variables.tf` | Parámetros: región, tipo de instancia, IP permitida, contraseña de la base, URLs de los repos. |
| `outputs.tf` | Imprime la URL del Cliente y el comando SSH al terminar. |
| `user-data.sh.tftpl` | Script que la máquina ejecuta en su primer arranque (cloud-init): instala Docker, clona los 3 repos y ejecuta `docker compose up`. Es la parte de **configuración**. |
| `terraform.tfvars.example` | Plantilla de valores. Se copia a `terraform.tfvars` (ignorado por git, contiene secretos). |

Recursos de AWS creados (`main.tf`):

| Recurso | Qué es |
|---|---|
| `aws_key_pair.gestor` | Sube la llave pública SSH (`~/.ssh/gestor.pub`) para poder entrar a la máquina. La llave privada nunca sale de la PC. |
| `aws_security_group.gestor` | Firewall: SSH (22) solo desde `my_ip_cidrs` y Cliente (8080) abierto. |
| `aws_instance.gestor` | La máquina: Ubuntu 24.04, `t3.small`, disco de 20 GB gp3, con el `user-data`. |
| `aws_eip.gestor` | IP pública fija, para que no cambie si la máquina se apaga y se prende. |
| `data.aws_ami.ubuntu` | No crea nada: busca la imagen oficial de Ubuntu 24.04 (Canonical) en la región. |

## Flujo de ejecución

1. `terraform init` descarga el proveedor de AWS.
2. `terraform apply` autentica con las claves del usuario IAM `terraform`, compara lo que hay en AWS contra el código y crea lo que falta (4 recursos).
3. La EC2 arranca y cloud-init ejecuta `user-data.sh.tftpl`: Docker, `git clone` de los 3 repos en `/opt/app`, genera el `.env` con la contraseña de la base y levanta el stack. El primer build de Maven tarda unos 5-10 minutos después de que Terraform ya terminó.
4. La app queda en `http://<IP>:8080` (la IP la imprime `terraform apply` como `cliente_url`).

## Cómo reproducirlo

Requisitos: cuenta AWS, [Terraform](https://developer.hashicorp.com/terraform/install), un usuario IAM `terraform` con la política `AmazonEC2FullAccess` y su access key.

```powershell
ssh-keygen -t ed25519 -f $HOME\.ssh\gestor          # solo se sube la .pub
cd terraform-aws
copy terraform.tfvars.example terraform.tfvars       # completa my_ip_cidrs y db_password
$env:AWS_ACCESS_KEY_ID="..."                         # claves del usuario IAM; nunca al repo
$env:AWS_SECRET_ACCESS_KEY="..."
terraform init
terraform validate
terraform apply
```

## Cómo verificar el despliegue

- Abrir `cliente_url` en el navegador y registrar un usuario en `/register` (frontend -> backend -> base de datos).
- Entrar por SSH con el comando que imprime `ssh`, y revisar:

```bash
docker ps                                       # deben verse postgres, api y cliente
sudo tail -f /var/log/cloud-init-output.log     # avance del primer arranque
docker compose -f /opt/app/ejercicio5Infraestructura/docker-compose.yml logs api
```

## Cómo borrar todo

```powershell
terraform destroy
```

Elimina la máquina, la IP, el firewall y la llave, y deja de consumir créditos. La base de datos se pierde con la máquina (vive en un volumen Docker dentro de ella).

## Bitácora de incidencias

| # | Problema | Diagnóstico | Corrección |
|---|---|---|---|
| 1 | `No valid credential sources found` | Las variables `AWS_*` no estaban en esa ventana de PowerShell (solo duran mientras la ventana siga abierta). | Definirlas de nuevo en la misma ventana. |
| 2 | `terraform.tfvars line 2: Argument or block definition required` | Se reemplazó el nombre de la variable en vez de su valor. | Dejar `my_ip_cidr = "<IP>/32"`. |
| 3 | `explicit deny in a service control policy` en `DescribeImages`, `ssm:GetParameter`, `ImportKeyPair` y `CreateSecurityGroup` | La cuenta es un proyecto de la experiencia nueva de AWS: AWS administra una política de restricción que solo permite EC2 en la **región asignada al proyecto**. El código usaba `us-east-1`, que no es la asignada (la URL de la consola mostraba `us-east-2`). Es la causa más probable según la documentación de AWS; no se leyó la política completa. | Cambiar `region` por defecto a `us-east-2`. No hizo falta el plan de pago. |
| 4 | Aviso `Value for undeclared variable "ami_id"` | Quedó una variable del intento de poner la AMI a mano. | Es solo un aviso; se borra la línea `ami_id` de `terraform.tfvars`. |

Incidencia 5 (primer arranque): `additional privileges requested: pass "--allow=fs.read=.."` y `Failed to run module scripts_user` en `/var/log/cloud-init-output.log`. El Docker Compose instalado delega el build en `bake`, que exige permiso para leer los contextos `../Ejercicio5MyAPIGestor` y `../Ejercicio5Cliente` (fuera de la carpeta del compose); como el script tiene `set -e`, se detuvo y la app no levantó. Primer intento de corrección: `COMPOSE_BAKE=false`; **no funcionó** (el mismo error se repitió en la instancia recreada). Corrección final: `user-data.sh.tftpl` construye las dos imágenes con `docker build` (sin bake) y ejecuta `docker compose up -d` sin `--build`, de modo que Compose reutiliza las imágenes ya construidas. `terraform apply` reemplaza la instancia porque cambió el `user-data`.

## Decisiones y limitaciones

- **Terraform y no Ansible:** el aprovisionamiento (recursos de AWS) lo hace Terraform. La configuración de la máquina es mínima y cabe en un script cloud-init, así que Ansible no aporta.
- **Todo en una sola EC2:** es lo más barato y simple para una demo. No hay alta disponibilidad: si la máquina falla, se pierden datos.
- **Secretos:** `db_password` queda en el `user-data` y en `terraform.tfstate`. `.gitignore` ya excluye `*.tfvars` y `*.tfstate`; no subirlos ni incluirlos en evidencias. Mejora futura: AWS SSM Parameter Store.
- **Sin HTTPS:** el Cliente se sirve por HTTP en el puerto 8080.
- **Clonado desde GitHub sin credenciales:** los repos deben ser públicos.
