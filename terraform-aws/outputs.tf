output "cliente_url" {
  value = "http://${aws_eip.gestor.public_ip}:8080"
}

output "grafana_url" {
  value = "http://${aws_eip.gestor.public_ip}:3000"
}

output "instance_id" {
  value = aws_instance.gestor.id
}

output "ssh" {
  value = "ssh -i ~/.ssh/gestor ubuntu@${aws_eip.gestor.public_ip}"
}
