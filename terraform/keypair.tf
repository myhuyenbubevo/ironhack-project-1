# The SSH key pair for the three servers, created by Terraform. deploy.sh and the checker expect:
#   - the key pair is named votingapp-<your handle> (the whole class shares one AWS account)
#   - the private key is written to votingapp.pem in the root of the repository (never commit it)
#   - all three servers use this one key pair

# 1. Generate SSH key:
resource "tls_private_key" "myssh" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

# 2. create public key to AWS:
resource "aws_key_pair" "votingapp" {
  key_name   = "votingapp-${local.student}"
  public_key = tls_private_key.myssh.public_key_openssh
}

# 3. Save private key locally as votingapp.pem:
resource "local_file" "private_key" {
  content         = tls_private_key.myssh.private_key_pem
  filename        = "${path.module}/../votingapp.pem"
  file_permission = "0400"
}
