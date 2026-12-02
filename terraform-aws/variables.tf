variable "region" {
  description = "Region asignada a tu proyecto AWS (la politica de la cuenta niega EC2 en las demas). Ver el selector de region de la consola."
  type        = string
  default     = "us-east-2"
}

variable "instance_type" {
  description = "m7i-flex.large (8 GB, elegible en el Free Plan) para API + Cliente + Postgres + Prometheus/Grafana/Loki/Tempo."
  type        = string
  default     = "m7i-flex.large"
}

variable "public_key_path" {
  description = "Llave publica SSH (genera el par con: ssh-keygen -t ed25519 -f ~/.ssh/gestor)."
  type        = string
  default     = "~/.ssh/gestor.pub"
}

variable "my_ip_cidrs" {
  description = "IPs publicas con acceso a SSH (22) y Grafana (3000), cada una con /32, p. ej. [\"201.1.2.3/32\", \"190.4.5.6/32\"] (casa, universidad...)."
  type        = list(string)
}

variable "db_name" {
  type    = string
  default = "dbgestor"
}

variable "db_username" {
  type    = string
  default = "postgres"
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "grafana_password" {
  description = "Contrasena del usuario admin de Grafana."
  type        = string
  sensitive   = true
}

variable "infra_repo_url" {
  type    = string
  default = "https://github.com/CesarAbraham0428/ejercicio5Infraestructura.git"
}

variable "api_repo_url" {
  type    = string
  default = "https://github.com/CesarAbraham0428/Ejercicio5MyAPIGestor.git"
}

variable "cliente_repo_url" {
  type    = string
  default = "https://github.com/CesarAbraham0428/Ejercicio5Cliente.git"
}
