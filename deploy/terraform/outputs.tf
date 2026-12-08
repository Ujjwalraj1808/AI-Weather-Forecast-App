output "app_url" {
  description = "Open this in a browser a few minutes after apply (first boot installs Docker and pulls the image)."
  value       = "http://${aws_instance.app.public_dns}"
}

output "health_url" {
  description = "Health endpoint of the app."
  value       = "http://${aws_instance.app.public_dns}/health"
}

output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.app.id
}

output "shell_command" {
  description = "Open a shell on the instance without SSH (needs the AWS CLI Session Manager plugin)."
  value       = "aws ssm start-session --region ${var.region} --target ${aws_instance.app.id}"
}
