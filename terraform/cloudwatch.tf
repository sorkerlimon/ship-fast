resource "aws_cloudwatch_log_group" "app" {
  name              = "/ship-fast/${var.environment}/app"
  retention_in_days = var.log_retention_days
}
