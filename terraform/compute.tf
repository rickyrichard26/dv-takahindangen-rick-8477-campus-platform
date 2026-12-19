data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false

  # The imported random provider metadata assumes special characters even though
  # the existing token was verified alphanumeric and identical on both nodes.
  # Keep the existing join token; changing it requires an explicit rotation.
  lifecycle {
    ignore_changes = [special]
  }
}

resource "aws_key_pair" "main" {
  key_name   = "${var.prefix}-key"
  public_key = var.ssh_public_key

  # The AWS provider cannot reconstruct public_key from an imported key pair.
  # Use the supplied key on creation; key rotation is an explicit operation.
  lifecycle {
    ignore_changes = [public_key]
  }
}

resource "aws_instance" "server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.cluster.id, aws_security_group.web.id]
  key_name               = aws_key_pair.main.key_name
  iam_instance_profile   = var.instance_profile

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 2          # pods may reach the instance role
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/k3s-server.sh.tftpl", {
    token     = random_password.k3s_token.result
    node_name = "${var.prefix}-server"
  })
  user_data_replace_on_change = true

  lifecycle {
    # Preserve the bootstrapped control plane and node-local persistent data.
    # Bootstrap/AMI changes affect newly created nodes, not existing nodes.
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "${var.prefix}-k3s-server"
    Role = "k3s-server"
  }
}

resource "aws_eip" "server" {
  domain     = "vpc"
  instance   = aws_instance.server.id
  depends_on = [aws_internet_gateway.main]

  tags = { Name = "${var.prefix}-server-eip" }
}

resource "aws_instance" "agent" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  vpc_security_group_ids      = [aws_security_group.cluster.id]
  key_name                    = aws_key_pair.main.key_name
  iam_instance_profile        = var.instance_profile
  associate_public_ip_address = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/k3s-agent.sh.tftpl", {
    token     = random_password.k3s_token.result
    server_ip = aws_instance.server.private_ip
    node_name = "${var.prefix}-agent"
  })
  user_data_replace_on_change = true

  lifecycle {
    # Preserve the bootstrapped control plane and node-local persistent data.
    # Bootstrap/AMI changes affect newly created nodes, not existing nodes.
    ignore_changes = [ami, user_data]
  }

  tags = {
    Name = "${var.prefix}-k3s-agent"
    Role = "k3s-agent"
  }

  depends_on = [aws_route_table_association.private, aws_nat_gateway.main]
}
