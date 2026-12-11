resource "random_password" "db" {
  length  = 32
  special = false
}

resource "aws_db_subnet_group" "postgres" {
  name       = "${local.name_prefix}-db-subnets"
  subnet_ids = values(aws_subnet.private)[*].id
}

resource "aws_db_instance" "postgres" {
  identifier = "${local.name_prefix}-postgres"

  engine         = "postgres"
  engine_version = "16"
  instance_class = var.db_instance_class
  multi_az       = var.db_multi_az

  allocated_storage     = 20
  max_allocated_storage = 100 # Auto-scales storage up to 100 GB so prod never runs out of disk
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name  = "ta_admin"
  username = "ta_admin"
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.postgres.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false

  # Production durability & safety
  backup_retention_period   = var.db_backup_retention_days
  deletion_protection       = true
  skip_final_snapshot       = false
  final_snapshot_identifier = "${local.name_prefix}-postgres-final"
  copy_tags_to_snapshot     = true

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [engine_version]
  }
}
