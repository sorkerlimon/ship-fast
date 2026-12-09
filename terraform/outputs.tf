output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.app.id
}

output "public_ip" {
  description = "Public IPv4 — set GitHub variable EC2_HOST to this after apply"
  value       = aws_instance.app.public_ip
}

output "public_dns" {
  value = aws_instance.app.public_dns
}

output "security_group_id" {
  value = aws_security_group.app.id
}

output "cloudwatch_log_group" {
  value = aws_cloudwatch_log_group.app.name
}

output "health_url" {
  value = "http://${aws_instance.app.public_ip}:${var.app_port}/health"
}

output "ssh_example" {
  value = "ssh -i <key.pem> ubuntu@${aws_instance.app.public_ip}"
}
