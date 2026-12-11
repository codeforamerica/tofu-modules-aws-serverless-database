variable "allow_major_version_upgrade" {
  type        = bool
  description = <<-EOT
    Whether to allow upgrading to a new major engine version, such as PostgreSQL
    16 to 17. Required when `engine_version` changes major version. Major version
    upgrades cause downtime.
    EOT
  default     = false
}

variable "apply_immediately" {
  type        = bool
  description = <<-EOT
    Whether to apply changes immediately rather than during the next maintenance
    window.
    EOT
  default     = false
}

variable "apps" {
  type = map(object({
    extra_databases = optional(list(string), [])
    services = map(object({
      privileges      = optional(string, "all")
      extra_databases = optional(list(string), [])
    }))
  }))
  description = <<-EOT
    Map of applications to provision on the cluster, keyed by the app's
    full, unsanitized name (e.g. "my-application"). Requires
    `enable_data_api = true` and `iam_authentication = true`, same as
    `iam_db_users`. See the README for the full naming/scoping model and an
    example.

    Each app gets a primary database plus any `extra_databases`, and one
    IAM role per declared service, named "<primary database>_<service
    key>". A service only gets an `extra_databases` entry if it also lists
    that entry in its own `extra_databases` (which must already be
    declared at the app level).

    Names are derived and collision-checked by this module — don't
    pre-sanitize the app name, `extra_databases`, or service keys
    yourself. Independent of `iam_db_users`/`db_users`, aside from sharing
    the same underlying role-creation scripts.
    EOT
  default     = {}

  validation {
    condition     = var.enable_data_api || length(var.apps) == 0
    error_message = "Apps cannot be provisioned unless enable_data_api is true."
  }

  validation {
    condition     = var.iam_authentication || length(var.apps) == 0
    error_message = "IAM authentication must be enabled to provision apps."
  }

  validation {
    condition     = var.engine == "postgresql" || length(var.apps) == 0
    error_message = "Apps is only supported with engine = \"postgresql\"."
  }

  validation {
    condition = alltrue([
      for app, _ in var.apps :
      can(regex("^[a-zA-Z][a-zA-Z0-9-]{0,62}$", app))
    ])
    error_message = <<-EOT
      App names (the apps map keys) must start with a letter and contain
      only letters, digits, or hyphens, and be 1 to 63 characters in length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, cfg in var.apps : alltrue([
        for extra in cfg.extra_databases :
        can(regex("^[a-zA-Z0-9-]{1,63}$", extra))
      ])
    ])
    error_message = <<-EOT
      extra_databases entries must contain only letters, digits, or hyphens,
      and be 1 to 63 characters in length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, cfg in var.apps : alltrue([
        for _, svc in cfg.services : alltrue([
          for extra in svc.extra_databases : contains(cfg.extra_databases, extra)
        ])
      ])
    ])
    error_message = <<-EOT
      Each service's extra_databases must already be declared in its app's
      own extra_databases — a service can't opt into a database its app
      never declared.
      EOT
  }

  validation {
    condition     = alltrue([for _, cfg in var.apps : length(cfg.services) > 0])
    error_message = "Each app must declare at least one service, or its primary database is never created."
  }

  validation {
    condition = alltrue([
      for _, cfg in var.apps : alltrue([
        for extra in cfg.extra_databases :
        length([for _, svc in cfg.services : svc if contains(svc.extra_databases, extra)]) > 0
      ])
    ])
    error_message = <<-EOT
      Every extra_databases entry must be claimed by at least one service's
      own extra_databases, or that database is never created — either have
      a service opt in, or remove the entry.
      EOT
  }

  validation {
    condition = alltrue([
      for _, cfg in var.apps : alltrue([
        for service, _ in cfg.services :
        can(regex("^[a-zA-Z_][a-zA-Z0-9_-]{0,62}$", service))
      ])
    ])
    error_message = <<-EOT
      Service names (apps.*.services map keys) must start with a letter or
      underscore and contain only letters, digits, hyphens, or underscores,
      and be 1 to 63 characters in length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, cfg in var.apps : alltrue([
        for _, svc in cfg.services : contains(["all", "readonly"], svc.privileges)
      ])
    ])
    error_message = "Service privileges must be \"all\" or \"readonly\"."
  }
}

variable "automatic_backup_retention_period" {
  type        = number
  description = "Number of days to retain automatic backups, between 1 and 35."
  default     = 31

  validation {
    condition     = var.automatic_backup_retention_period > 0 && var.automatic_backup_retention_period < 36
    error_message = "Automatic backup retention must be between 1 and 35 days."
  }
}

variable "backup_namespace" {
  type        = string
  description = "Namespace for database backups"
  default     = "cfa"

}

variable "backup_replica_region" {
  type        = string
  description = <<-EOT
    Region to use for cross-region backup replication. If not specified, no
    replica will be created. If specified, the module will create a backup vault
    in the specified region and configure the backup schedules to replicate to
    the replica vault.
    EOT
  default     = null
}

variable "backup_retention_period" {
  type        = number
  description = "Deprecated: Use `automatic_backup_retention_period` instead."
  default     = null
  deprecated  = "Use automatic_backup_retention_period instead."

  validation {
    condition     = var.backup_retention_period == null || (var.backup_retention_period > 0 && var.backup_retention_period < 36)
    error_message = "Backup retention must be between 1 and 35 days."
  }
}

variable "backup_schedules" {
  type = list(object({
    name              = string
    schedule          = string
    start_window      = optional(number, 320)
    completion_window = optional(number, 1440)
    retention         = number
  }))
  description = "Backup schedules to create for the database cluster."
  default = [{
    name              = "daily"
    schedule          = "cron(0 9 ? * * *)"
    start_window      = 320
    completion_window = 1440
    retention         = 31
    }, {
    name              = "monthly"
    schedule          = "cron(0 9 1 * ? *)"
    start_window      = 320
    completion_window = 1440
    retention         = 395
    }, {
    name              = "yearly"
    schedule          = "cron(0 9 1 1 ? *)"
    start_window      = 320
    completion_window = 1440
    retention         = 1095
  }]
}

variable "cluster_parameters" {
  type = list(object({
    name         = string
    value        = string
    apply_method = optional(string, "immediate")
  }))
  description = "Parameters to be set on the database cluster."
  default     = []
}

variable "configure_aws_backup" {
  type        = bool
  description = <<-EOT
    Whether to configure AWS Backup with the defined backup schedules.
    EOT
  default     = false
}

variable "db_users" {
  type = map(object({
    databases  = list(string)
    privileges = optional(string, "readonly")

    schemas                       = optional(list(string), ["public"])
    default_transaction_read_only = optional(bool)
    statement_timeout             = optional(number)
    connection_limit              = optional(number)
  }))
  description = <<-EOT
    Map of database users to create on the cluster. The map key becomes the
    database username. Requires `enable_data_api = true` and the AWS CLI must
    be installed on the OpenTofu runner.

    `schemas`, `default_transaction_read_only`, `statement_timeout`, and
    `connection_limit` are only supported with `engine = "postgresql"`.
    EOT
  default     = {}

  validation {
    condition     = var.enable_data_api || length(var.db_users) == 0
    error_message = <<-EOT
      Database users cannot be created unless enable_data_api is true.
      EOT
  }

  validation {
    condition = alltrue([
      for username, _ in var.db_users :
      can(regex("^[a-zA-Z_][a-zA-Z0-9_-]{2,62}$", username))
    ])
    error_message = <<-EOT
      Database user names must start with a letter or underscore and contain
      only letters, digits, hyphens, or underscores, and be 3 to 63 characters
      in length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      user.databases != null && length(user.databases) > 0
    ])
    error_message = "db_users databases must be a non-empty list."
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      alltrue([
        for db in try(user.databases, []) :
        can(regex("^[a-zA-Z0-9_-]{1,63}$", db))
      ])
    ])
    error_message = <<-EOT
      All database user database names must contain only letters, digits,
      hyphens, or underscores, and be 1 to 63 characters in length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      user.privileges == "readonly"
    ])
    error_message = "Database user privileges must be \"readonly\"; only read-only access is supported for db_users."
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      length(user.schemas) > 0 && alltrue([for s in user.schemas : can(regex("^[a-zA-Z_][a-zA-Z0-9_-]{0,62}$", s))])
    ])
    error_message = "db_users schemas must be a non-empty list of valid identifiers."
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      user.connection_limit == null || (user.connection_limit >= -1 && floor(user.connection_limit) == user.connection_limit)
    ])
    error_message = "db_users connection_limit must be a whole number >= -1."
  }

  validation {
    condition = alltrue([
      for _, user in var.db_users :
      user.statement_timeout == null || (user.statement_timeout >= 0 && floor(user.statement_timeout) == user.statement_timeout)
    ])
    error_message = "db_users statement_timeout must be a whole number of milliseconds >= 0."
  }

  validation {
    condition = var.engine == "postgresql" || alltrue([
      for _, user in var.db_users :
      length(user.schemas) == 1 && user.schemas[0] == "public" &&
      user.default_transaction_read_only == null &&
      user.statement_timeout == null &&
      user.connection_limit == null
    ])
    error_message = "schemas, default_transaction_read_only, statement_timeout, and connection_limit on db_users require engine = \"postgresql\"."
  }
}

variable "enable_data_api" {
  type        = bool
  description = "Whether to enable the Data API for the database cluster."
  default     = false
}

variable "enable_pgaudit" {
  type        = bool
  description = "Whether to audit database activity via the pgaudit extension. PostgreSQL only."
  default     = false

  validation {
    condition     = var.engine == "postgresql" || !var.enable_pgaudit
    error_message = "enable_pgaudit is only supported with engine = \"postgresql\"."
  }

  # Stops an explicit shared_preload_libraries override from quietly dropping pgaudit.
  validation {
    condition = !var.enable_pgaudit || alltrue([
      for p in var.cluster_parameters :
      p.name != "shared_preload_libraries" || (
        contains([for v in split(",", p.value) : trimspace(v)], "pgaudit") &&
        p.apply_method == "pending-reboot"
      )
    ])
    error_message = "enable_pgaudit needs \"pgaudit\" in your shared_preload_libraries override with apply_method = \"pending-reboot\", or it'll get clobbered."
  }

  # Same idea for SSL - don't let an explicit override quietly turn it back off.
  validation {
    condition = !var.enable_pgaudit || alltrue([
      for p in var.cluster_parameters :
      p.name != "rds.force_ssl" || (trimspace(p.value) == "1" && p.apply_method == "pending-reboot")
    ])
    error_message = "enable_pgaudit needs your rds.force_ssl override set to \"1\" with apply_method = \"pending-reboot\", or it'll silently undo SSL enforcement."
  }

  # pgaudit.log must still select something, or the audit control is a no-op.
  validation {
    condition = !var.enable_pgaudit || alltrue([
      for p in var.cluster_parameters :
      p.name != "pgaudit.log" || (
        trimspace(p.value) != "none" &&
        anytrue([for v in split(",", p.value) : !startswith(trimspace(v), "-") && trimspace(v) != ""])
      )
    ])
    error_message = "enable_pgaudit needs your pgaudit.log override to actually select a statement class - \"none\" or an all-negation value won't satisfy the audit requirement."
  }
}

variable "enforce_ssl" {
  type        = bool
  description = <<-EOT
    Whether to require SSL/TLS for all connections to the database cluster.
    Sets `rds.force_ssl` for `"postgresql"` or `require_secure_transport` for
    `"mysql"` via the cluster parameter group. Set to `false` to allow
    unencrypted connections.
    EOT
  default     = true
}

variable "engine" {
  type        = string
  description = <<-EOT
    Database engine to use for the cluster. Valid values are `"mysql"` and
    `"postgresql"`.
    EOT
  default     = "postgresql"

  validation {
    condition     = contains(["mysql", "postgresql"], var.engine)
    error_message = "Valid engines are \"mysql\" and \"postgresql\"."
  }
}

variable "engine_version" {
  type        = string
  description = <<-EOT
    Version of the database engine to use. If left empty, the latest version
    will be used. Changing this value will result in downtime.
    EOT
  default     = null
}

variable "environment" {
  type        = string
  description = "Environment for the deployment."
  default     = "dev"
}

variable "force_delete" {
  type        = bool
  description = <<-EOT
    Force deletion of resources. If changing to true, be sure to apply before
    destroying.
    EOT
  default     = false
}

variable "lattice_share" {
  type = object({
    principals                = list(string)
    resource_gateway_id       = string
    security_group_id         = string
    allow_external_principals = optional(bool, false)
  })
  description = <<-EOT
    Configures an ARN-type resource share through VPC Lattice, using AWS
    Resource Access Manager (RAM) to share with the specified principals.
    Disabled when `null`.
    EOT
  default     = null

  validation {
    condition     = var.lattice_share == null || can(regex("^rgw-[0-9a-f]+$", var.lattice_share.resource_gateway_id))
    error_message = "lattice_share.resource_gateway_id must be a resource gateway ID (rgw-...)."
  }

  validation {
    condition     = var.lattice_share == null || length(var.lattice_share.principals) > 0
    error_message = "lattice_share.principals must contain at least one principal."
  }
}

variable "logging_key_arn" {
  type        = string
  description = "ARN of the KMS key for logging."
}

variable "iam_authentication" {
  type        = bool
  description = "Whether to enable IAM authentication for the database cluster."
  default     = true
}

variable "iam_db_users" {
  type = map(object({
    databases  = optional(list(string), [])
    privileges = optional(string, "all")
  }))
  description = <<-EOT
    Map of IAM database users to create on the cluster. The map key becomes the
    database username. Requires `iam_authentication = true` and the AWS CLI must
    be installed on the OpenTofu runner.
    EOT
  default     = {}

  validation {
    condition     = var.enable_data_api || length(var.iam_db_users) == 0
    error_message = <<-EOT
      IAM database users cannot be created unless enable_data_api is true.
      EOT
  }


  validation {
    condition     = var.iam_authentication || length(var.iam_db_users) == 0
    error_message = <<-EOT
      IAM authentication must be enabled to create IAM database users.
      EOT
  }

  validation {
    condition = alltrue([
      for username, _ in var.iam_db_users :
      can(regex("^[a-zA-Z_][a-zA-Z0-9_-]{2,62}$", username))
    ])
    error_message = <<-EOT
        IAM user names must start with a letter or underscore and contain only
        letters, digits, hyphens, or underscores, and be 3 to 63 characters in
        length.
      EOT
  }

  validation {
    condition = alltrue([
      for _, user in var.iam_db_users :
      alltrue([
        for db in try(user.databases, []) :
        can(regex("^[a-zA-Z0-9_-]{1,63}$", db))
      ])
    ])
    error_message = <<-EOT
      All IAM user database names must contain only letters, digits, hyphens, or
      underscores, and be 1 to 63 characters in length.
    EOT
  }

  validation {
    condition = alltrue([
      for _, user in var.iam_db_users :
      contains(["all", "readonly"], user.privileges)
    ])
    error_message = "IAM user privileges must be \"all\" or \"readonly\"."
  }

  validation {
    condition = alltrue([
      for username in keys(var.iam_db_users) : !contains(keys(var.db_users), username)
    ])
    error_message = <<-EOT
      All database users across iam_db_users and db_users must be unique.
      EOT
  }
}

variable "ingress_cidrs" {
  type        = list(string)
  description = <<-EOT
    List of CIDR blocks to allow ingress. This is typically your private
    subnets.
    EOT
}

variable "instances" {
  type        = number
  description = "Number of instances to create in the database cluster."
  default     = 2
}

variable "key_recovery_period" {
  type        = number
  default     = 30
  description = <<-EOT
    Recovery period for deleted KMS keys in days. Must be between `7` and `30`.
    EOT

  validation {
    condition     = var.key_recovery_period > 6 && var.key_recovery_period < 31
    error_message = "Recovery period must be between 7 and 30."
  }
}

variable "min_capacity" {
  type        = number
  description = "Minimum capacity for the serverless cluster in ACUs."
  default     = 2
}

variable "max_capacity" {
  type        = number
  description = "Maximum capacity for the serverless cluster in ACUs."
  default     = 10
}

variable "password_rotation_frequency" {
  type        = number
  description = <<-EOT
    Number of days between automatic password rotations for the root user. Set
    to `0` to disable automatic rotation.
    EOT
  default     = 30
}

variable "project" {
  type        = string
  description = "Project that these resources are supporting."
}

variable "project_short" {
  type        = string
  description = <<-EOT
    Short name for the project. Used in resource names with character limits.
    Defaults to project.
    EOT
  default     = ""
}

variable "secrets_key_arn" {
  type        = string
  description = <<-EOT
    ARN of the KMS key for secrets. This will be used to encrypt database
    credentials.
    EOT
}

variable "security_group_rules" {
  type = map(object({
    description              = optional(string, "Managed by OpenTofu")
    type                     = optional(string, "ingress")
    protocol                 = optional(string, "tcp")
    from_port                = optional(number)
    to_port                  = optional(number)
    cidr_blocks              = optional(list(string), [])
    ipv6_cidr_blocks         = optional(list(string), [])
    prefix_list_ids          = optional(list(string), [])
    source_security_group_id = optional(string, null)
  }))
  description = "Security group rules to control cluster ingress and egress."
  default     = {}
}

variable "service" {
  type        = string
  description = <<-EOT
    Optional service that these resources are supporting. Example: `"api"`,
    `"web"`, `"worker"`. Used in resource names to differentiate from other
    services.
    EOT
  default     = ""
}

variable "service_short" {
  type        = string
  description = <<-EOT
    Short name for the service. Used in resource names with character limits.
    Defaults to the same value as `service`.
    EOT
  default     = ""
}

variable "skip_final_snapshot" {
  type        = bool
  description = <<-EOT
    Whether to skip the final snapshot when destroying the database cluster.
    EOT
  default     = false
}

variable "snapshot_identifier" {
  type        = string
  description = <<-EOT
    Optional name or ARN of the snapshot to restore the cluster from. Only
    applicable on create.
    EOT
  default     = ""
}

variable "replica" {
  type = object({
    enabled         = optional(bool, false)
    region          = optional(string)
    vpc_id          = optional(string)
    subnets         = optional(list(string), [])
    ingress_cidrs   = optional(list(string), [])
    logging_key_arn = optional(string)
    min_capacity    = optional(number, 2)
    max_capacity    = optional(number, 10)
    instances       = optional(number, 2)
    security_group_rules = optional(map(object({
      description              = optional(string, "Managed by OpenTofu")
      type                     = optional(string, "ingress")
      protocol                 = optional(string, "tcp")
      from_port                = optional(number)
      to_port                  = optional(number)
      cidr_blocks              = optional(list(string), [])
      ipv6_cidr_blocks         = optional(list(string), [])
      prefix_list_ids          = optional(list(string), [])
      source_security_group_id = optional(string, null)
    })), {})
  })
  description = <<-EOT
    Configures a live, failover-ready read replica cluster in another
    region, using Aurora Global Database. No second AWS provider needed -
    just set `region` to where the replica should live.
    EOT
  default     = {}

  validation {
    condition     = !var.replica.enabled || var.replica.region != null
    error_message = "replica.region must be set when replica.enabled is true."
  }

  validation {
    condition     = !var.replica.enabled || var.replica.region != data.aws_region.current.region
    error_message = "replica.region must be different from the region the primary cluster is created in."
  }

  validation {
    condition     = !var.replica.enabled || var.replica.vpc_id != null
    error_message = "replica.vpc_id must be set when replica.enabled is true."
  }

  validation {
    condition     = !var.replica.enabled || length(var.replica.subnets) > 0
    error_message = "replica.subnets must be set when replica.enabled is true."
  }

  validation {
    condition     = !var.replica.enabled || var.replica.logging_key_arn != null
    error_message = "replica.logging_key_arn must be set when replica.enabled is true."
  }
}

variable "subnets" {
  type        = list(string)
  description = "List of subnet ids the database instances may be placed in"
}

variable "tags" {
  type        = map(string)
  description = "Tags to apply to all resources."
  default     = {}
}

variable "vpc_id" {
  type        = string
  description = "Id of the VPC to launch the database cluster into."
}
