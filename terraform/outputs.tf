# Outputs: whatever you need to reach and use your servers (the public address, the private addresses, the two URLs...).
output "web_public_ip" {
  description = "Public IP address of the web-server (jump host)"
  value       = aws_instance.web.public_ip
}

output "worker_private_ip" {
  description = "Private IP address of the worker-server"
  value       = aws_instance.worker.private_ip
}

output "data_private_ip" {
  description = "Private IP address of the data-server"
  value       = aws_instance.data.private_ip
}

output "vote_url" {
  description = "URL for the voting web app"
  value       = "http://${aws_instance.web.public_ip}"
}

output "result_url" {
  description = "URL for the results web app"
  value       = "http://${aws_instance.web.public_ip}:8080"
}
