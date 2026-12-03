resource "aws_iam_policy" "iam_db_user" {
  for_each = local.combined_iam_db_users

  name        = join("-", [local.prefix, "db", each.key])
  description = "Allows IAM authentication to the ${local.prefix} Aurora cluster as \"${each.key}\"."

  policy = jsonencode(yamldecode(templatefile("${path.module}/templates/iam-user-policy.yaml.tftpl", {
    account : data.aws_caller_identity.identity.account_id,
    cluster_id : module.database.cluster_resource_id
    partition : data.aws_partition.current.partition,
    region : data.aws_region.current.region,
    username : each.key,
  })))

  tags = local.tags
}

resource "null_resource" "iam_db_user" {
  for_each   = local.combined_iam_db_users
  depends_on = [module.database]

  # Only merged in for apps-sourced usernames — adding these keys for every
  # entry would change legacy roles' triggers shape and force-replace them.
  triggers = merge(
    {
      username    = each.key
      cluster_arn = module.database.cluster_arn
      secret_arn  = module.database.cluster_master_user_secret[0].secret_arn
      region      = data.aws_region.current.region
      engine      = var.engine
      databases   = join(",", each.value.databases)
      privileges  = each.value.privileges
    },
    contains(local.apps_service_usernames, each.key) ? {
      manage_databases    = "true"
      owned_databases_csv = join(",", lookup(local.apps_service_owned_databases, each.key, []))
    } : {}
  )

  provisioner "local-exec" {
    command = templatefile("${path.module}/templates/iam-user-create.sh.tftpl", {
      username            = each.key
      cluster_arn         = module.database.cluster_arn
      secret_arn          = module.database.cluster_master_user_secret[0].secret_arn
      region              = data.aws_region.current.region
      engine              = var.engine
      databases_csv       = join(",", each.value.databases)
      privileges          = each.value.privileges
      manage_databases    = contains(local.apps_service_usernames, each.key)
      owned_databases_csv = join(",", lookup(local.apps_service_owned_databases, each.key, []))
    })
    interpreter = ["bash", "-c"]
  }

  provisioner "local-exec" {
    when = destroy
    command = templatefile("${path.module}/templates/iam-user-destroy.sh.tftpl", {
      run_sql_lib         = file("${path.module}/files/run-sql.sh")
      username            = self.triggers.username
      cluster_arn         = self.triggers.cluster_arn
      secret_arn          = self.triggers.secret_arn
      region              = self.triggers.region
      engine              = self.triggers.engine
      manage_databases    = lookup(self.triggers, "manage_databases", "false")
      owned_databases_csv = lookup(self.triggers, "owned_databases_csv", "")
    })
    interpreter = ["bash", "-c"]
  }
}

# Generates a random password via the AWS Secrets Manager API. Ephemeral
# resources are not persisted to state, so the password is only held in
# memory during the apply and never written to the state file.
ephemeral "aws_secretsmanager_random_password" "db_user" {
  for_each = var.db_users

  password_length = 32
  # Exclude characters that would break SQL string literals or bash expansion.
  exclude_characters = "'\"\\/`@"
}

resource "aws_secretsmanager_secret" "db_user" {
  for_each = var.db_users

  kms_key_id = var.secrets_key_arn
  name = join("/", compact([
    var.project,
    var.environment,
    var.service,
    "database",
    "user",
    each.key,
  ]))

  tags = local.tags
}

resource "aws_secretsmanager_secret_version" "db_user" {
  for_each = var.db_users

  secret_id = aws_secretsmanager_secret.db_user[each.key].id

  secret_string_wo = jsonencode({
    username = each.key
    password = ephemeral.aws_secretsmanager_random_password.db_user[each.key].random_password
    host     = module.database.cluster_endpoint
    engine   = var.engine
  })
  secret_string_wo_version = 1

  lifecycle {
    # Ignore changes to this secret, we only want to set the initial values.
    ignore_changes = [secret_string_wo_version]
  }
}

resource "null_resource" "db_user" {
  for_each = var.db_users
  # iam_db_user must exist first: db_users_write_roles can name a role
  # created by that resource, and ALTER DEFAULT PRIVILEGES FOR ROLE fails
  # outright if the role isn't there yet.
  depends_on = [module.database, aws_secretsmanager_secret_version.db_user, null_resource.iam_db_user]

  # Only merged in for users with a non-default schemas/write-roles/role
  # setting — adding these keys for every entry would change legacy users'
  # triggers shape and force-replace them.
  triggers = merge(
    {
      username        = each.key
      cluster_arn     = module.database.cluster_arn
      secret_arn      = module.database.cluster_master_user_secret[0].secret_arn
      user_secret_arn = aws_secretsmanager_secret.db_user[each.key].arn
      region          = data.aws_region.current.region
      engine          = var.engine
      databases       = join(",", each.value.databases)
    },
    (
      length(each.value.schemas) == 1 && each.value.schemas[0] == "public" &&
      length(local.db_users_write_roles[each.key]) == 0 &&
      each.value.default_transaction_read_only == null &&
      each.value.statement_timeout == null &&
      each.value.connection_limit == null
      ) ? {} : {
      schemas                      = join(",", each.value.schemas)
      default_privileges_for_roles = join(",", local.db_users_write_roles[each.key])
      # Replace this user whenever one of its write roles is replaced. The
      # recreated role is a new role with none of the default privileges
      # granted for the old one, and destroying the user first revokes the
      # old role's default privileges so it can be dropped.
      write_role_ids = join(",", [
        for role in local.db_users_write_roles[each.key] : null_resource.iam_db_user[role].id
      ])
      default_transaction_read_only = each.value.default_transaction_read_only == null ? "" : (each.value.default_transaction_read_only ? "on" : "off")
      statement_timeout             = each.value.statement_timeout == null ? "" : tostring(each.value.statement_timeout)
      connection_limit              = each.value.connection_limit == null ? "" : tostring(each.value.connection_limit)
    }
  )

  provisioner "local-exec" {
    command = templatefile("${path.module}/templates/db-user-create.sh.tftpl", {
      run_sql_lib                      = file("${path.module}/files/run-sql.sh")
      revoke_database_privileges_lib   = file("${path.module}/files/revoke-database-privileges.sh")
      username                         = self.triggers.username
      cluster_arn                      = self.triggers.cluster_arn
      secret_arn                       = self.triggers.secret_arn
      user_secret_arn                  = self.triggers.user_secret_arn
      region                           = self.triggers.region
      engine                           = self.triggers.engine
      databases_csv                    = self.triggers.databases
      schemas_csv                      = lookup(self.triggers, "schemas", "public")
      default_privileges_for_roles_csv = lookup(self.triggers, "default_privileges_for_roles", "")
      default_transaction_read_only    = lookup(self.triggers, "default_transaction_read_only", "")
      statement_timeout                = lookup(self.triggers, "statement_timeout", "")
      connection_limit                 = lookup(self.triggers, "connection_limit", "")
    })
    interpreter = ["bash", "-c"]
  }

  provisioner "local-exec" {
    when = destroy
    command = templatefile("${path.module}/templates/db-user-destroy.sh.tftpl", {
      run_sql_lib                      = file("${path.module}/files/run-sql.sh")
      revoke_database_privileges_lib   = file("${path.module}/files/revoke-database-privileges.sh")
      username                         = self.triggers.username
      cluster_arn                      = self.triggers.cluster_arn
      secret_arn                       = self.triggers.secret_arn
      region                           = self.triggers.region
      engine                           = self.triggers.engine
      schemas_csv                      = lookup(self.triggers, "schemas", "public")
      default_privileges_for_roles_csv = lookup(self.triggers, "default_privileges_for_roles", "")
    })
    interpreter = ["bash", "-c"]
  }
}
