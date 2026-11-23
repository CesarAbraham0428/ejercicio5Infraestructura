# API + Cliente en Render (plan gratuito). La base Postgres es externa (Neon, Supabase...).
# Autenticacion: variable de entorno RENDER_API_KEY (no se guarda en el repo).
terraform {
  required_version = ">= 1.0"
  required_providers {
    render = {
      source  = "render-oss/render"
      version = ">= 1.0"
    }
  }
}

provider "render" {
  owner_id = var.render_owner_id
}

resource "render_web_service" "api" {
  name           = "gestor-api"
  plan           = "free"
  region         = var.region
  environment_id = var.render_environment_id

  runtime_source = {
    docker = {
      repo_url        = var.api_repo_url
      branch          = "main"
      dockerfile_path = "./Dockerfile"
      auto_deploy     = true
    }
  }

  env_vars = {
    DB_HOST      = { value = var.db_host }
    DB_PORT      = { value = var.db_port }
    DB_NAME      = { value = var.db_name }
    DB_USERNAME  = { value = var.db_username }
    DB_PASSWORD  = { value = var.db_password }
    DB_PARAMS    = { value = var.db_params }
    JPA_SHOW_SQL = { value = "false" }
    JPA_DDL_AUTO = { value = "update" }
  }
}

resource "render_web_service" "cliente" {
  name              = "gestor-cliente"
  plan              = "free"
  region            = var.region
  environment_id    = var.render_environment_id
  health_check_path = "/login"

  runtime_source = {
    docker = {
      repo_url        = var.cliente_repo_url
      branch          = "main"
      dockerfile_path = "./Dockerfile"
      auto_deploy     = true
    }
  }

  env_vars = {
    BACKEND_URL = { value = render_web_service.api.url }
  }
}
