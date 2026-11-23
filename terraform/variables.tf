variable "render_owner_id" {
  description = "ID del workspace de Render (tea-...)."
  type        = string
  default     = "tea-cvjkp4d6ubrc73cmblq0"
}

variable "render_environment_id" {
  description = "ID del environment del proyecto de Render donde se crean los servicios (evm-...). Vacio = sin proyecto."
  type        = string
  default     = null
}

variable "region" {
  type    = string
  default = "oregon"
}

variable "api_repo_url" {
  type    = string
  default = "https://github.com/CesarAbraham0428/Ejercicio5MyAPIGestor"
}

variable "cliente_repo_url" {
  type    = string
  default = "https://github.com/CesarAbraham0428/Ejercicio5Cliente"
}

variable "db_host" {
  description = "Host del Postgres externo."
  type        = string
}

variable "db_port" {
  type    = string
  default = "5432"
}

variable "db_name" {
  type = string
}

variable "db_username" {
  type = string
}

variable "db_password" {
  type      = string
  sensitive = true
}

variable "db_params" {
  description = "Parametros JDBC; los proveedores externos suelen exigir SSL."
  type        = string
  default     = "?sslmode=require"
}
