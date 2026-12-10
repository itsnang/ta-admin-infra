# Generates a strong 24-char DB password (no special chars to avoid URL-encoding issues)
resource "random_password" "db" {
  length  = 24
  special = false
}

# Tells RDS which private subnets it may live in (RDS requires >= 2 AZs)
resource "aws_db_subnet_group" "postgres" {
  name       = "${local.name_prefix}-db-subnets"
  subnet_ids = values(aws_subnet.private)[*].id
}

resource "aws_db_instance" "postgres" {
  identifier = "${local.name_prefix}-postgres"

  engine         = "postgres"
  engine_version = "16"
  instance_class = "db.t4g.micro"

  allocated_storage = 20 # Dev Free Plan cap; set max_allocated_storage = 100 in company prod
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "ta_admin"
  username = "ta_admin"
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.postgres.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false # Strictly private inside your VPC

  backup_retention_period = 1    # Free Plan max (we'll set 14–30 in company prod)
  skip_final_snapshot     = true # Dev only — set false + prevent_destroy = true in prod!

  # Prevent AWS minor-version auto-upgrades from causing Terraform drift
  lifecycle {
    ignore_changes = [engine_version]
  }
}
