# Internet-facing rules for the ingress controller (server node only).
resource "aws_security_group" "web" {
  name        = "${var.prefix}-web-sg"
  description = "HTTP/HTTPS from the internet, SSH from the operator only"
  vpc_id      = aws_vpc.main.id

  # trivy:ignore:AVD-AWS-0107 -- the ingress controller must be reachable on 80/443
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # trivy:ignore:AVD-AWS-0107 -- the ingress controller must be reachable on 80/443
  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH from the operator IP only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }

  # trivy:ignore:AVD-AWS-0104 -- nodes download packages and pull images
  egress {
    description = "Outbound for package installs and image pulls"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.prefix}-web-sg" }
}

# Traffic between the k3s nodes (API, flannel, kubelet, SSH hop to the agent).
resource "aws_security_group" "cluster" {
  name        = "${var.prefix}-cluster-sg"
  description = "Node to node traffic inside the cluster"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "All traffic between cluster nodes"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  # trivy:ignore:AVD-AWS-0104 -- nodes download packages and pull images
  egress {
    description = "Outbound for package installs and image pulls"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.prefix}-cluster-sg" }
}
