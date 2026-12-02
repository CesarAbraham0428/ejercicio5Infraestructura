# Postgres + API + Cliente en una sola EC2 (Ubuntu 24.04 + Docker Compose).
# Autenticacion: variables AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (no se guardan en el repo).
terraform {
  required_version = ">= 1.10" # use_lockfile (bloqueo del estado en S3) exige 1.10
  # Estado remoto: el bucket se creo a mano una sola vez (privado, cifrado, con versionado).
  backend "s3" {
    bucket       = "ejercicio-devops-bucket"
    key          = "gestor/terraform.tfstate"
    region       = "us-east-2"
    encrypt      = true
    use_lockfile = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

resource "aws_key_pair" "gestor" {
  key_name   = "gestor"
  public_key = file(pathexpand(var.public_key_path))
}

# Usa la VPC por defecto. 22 solo desde tu IP; 8080 (Cliente) publico. API y Postgres quedan internos.
resource "aws_security_group" "gestor" {
  name        = "gestor"
  description = "SSH desde mi IP y Cliente en 8080"

  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.my_ip_cidrs
  }
  ingress {
    description = "Grafana"
    from_port   = 3000
    to_port     = 3000
    protocol    = "tcp"
    cidr_blocks = var.my_ip_cidrs
  }
  ingress {
    description = "Cliente"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Disco aparte para los datos de Postgres (/mnt/datos/pgdata): sobrevive al reemplazo de la instancia,
# asi los datos de la BD no se pierden en un nuevo despliegue. 20 GB raiz + 8 GB = 28 GB, dentro de los 30 GB gratis de EBS.
resource "aws_ebs_volume" "datos" {
  # shortcut: AZ fija (us-east-2b, donde ya corre la instancia); un EBS solo se adjunta a instancias de su misma zona.
  availability_zone = "${var.region}b"
  size              = 8
  type              = "gp3"
  tags              = { Name = "gestor-datos" }
}

# Rol para AWS Systems Manager (SSM): deploy.yml lo usa para ejecutar el despliegue dentro de la instancia
# sin abrir el puerto 22 a los runners de GitHub. El agente SSM ya viene en la AMI de Ubuntu.
resource "aws_iam_role" "ssm" {
  name = "gestor-ssm"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ssm" {
  name = "gestor-ssm"
  role = aws_iam_role.ssm.name
}

resource "aws_instance" "gestor" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  key_name               = aws_key_pair.gestor.key_name
  vpc_security_group_ids = [aws_security_group.gestor.id]
  iam_instance_profile   = aws_iam_instance_profile.ssm.name
  availability_zone      = aws_ebs_volume.datos.availability_zone

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  # shortcut: DB_PASSWORD queda en el user_data y en el tfstate (ignorado por git); migrar a SSM Parameter Store si se comparte el estado.
  user_data = templatefile("${path.module}/user-data.sh.tftpl", {
    infra_repo   = var.infra_repo_url
    api_repo     = var.api_repo_url
    cliente_repo = var.cliente_repo_url
    db_name      = var.db_name
    db_username  = var.db_username
    db_password  = var.db_password

    grafana_password = var.grafana_password
    data_volume_id   = aws_ebs_volume.datos.id
  })
  user_data_replace_on_change = true

  tags = { Name = "gestor" }
}

resource "aws_volume_attachment" "datos" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.datos.id
  instance_id = aws_instance.gestor.id
  # Al reemplazar la instancia no se intenta soltar el disco en caliente: AWS lo libera al terminarla.
  skip_destroy = true
}

# IP fija: no cambia si apagas y prendes la instancia.
resource "aws_eip" "gestor" {
  instance = aws_instance.gestor.id
}
