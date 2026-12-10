output "vpc_id" {
  description = "VPC id."
  value       = aws_vpc.main.id
}

output "server_public_ip" {
  description = "Public IP of the k3s server (ingress entry point)."
  value       = aws_eip.server.public_ip
}

output "server_private_ip" {
  description = "Private IP of the k3s server."
  value       = aws_instance.server.private_ip
}

output "agent_private_ip" {
  description = "Private IP of the k3s agent (no public address)."
  value       = aws_instance.agent.private_ip
}

output "ssh_server" {
  description = "SSH command for the server."
  value       = "ssh -i ~/.ssh/${var.prefix} ubuntu@${aws_eip.server.public_ip}"
}

output "ssh_agent_via_server" {
  description = "SSH command for the agent through the server."
  value       = "ssh -i ~/.ssh/${var.prefix} -J ubuntu@${aws_eip.server.public_ip} ubuntu@${aws_instance.agent.private_ip}"
}

output "kubectl_tunnel" {
  description = "Tunnel for kubectl (port 6443 is not exposed to the internet)."
  value       = "ssh -i ~/.ssh/${var.prefix} -L 6443:127.0.0.1:6443 -N ubuntu@${aws_eip.server.public_ip}"
}
