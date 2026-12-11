# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## 1.15.0 (2026-12-11)

### Feat

- Allow major engine version upgrades (#58)

## 1.14.0 (2026-12-03)

### Feat

- harden read-only database users (DEV-417) (#56)
- Allow sharing the cluster through VPC Lattice and AWS RAM. (#54)

### Fix

- Unable to grant `db_users` access to objects owned by `iam_db_users`. (DEV-431) (#57)

## 1.13.1 (2026-10-20)

### Fix

- Prevent root from getting locked out of the Data API (#50)

## 1.13.0 (2026-10-19)

### Feat

- Add optional pgaudit auditing support (SOC-2745) (#51)

## 1.12.0 (2026-09-30)

### Feat

- Add Aurora Global Database support (SOC-2705) (#48)

## 1.11.0 (2026-09-09)

### Feat

- Enforce SSL/TLS connections to the database by default (#44)

## 1.10.1 (2026-08-25)

### Fix

- catch username collisions after Postgres's 63-byte truncation (#42)
- reject usernames over Postgres's 63-byte limit outright (review round 2) (#42)

## 1.10.0 (2026-08-24)

### Feat

- Create and own app databases for the apps variable (DEV-261) (#40)

## 1.9.0 (2026-08-19)

### Feat

- Add predictable, collision-proof database and role naming for apps. (DEV-260) (#38)

### Fix

- Remove unused apps_database_owners local flagged by tflint. (DEV-260) (#38)
- Scope each service to its own declared extra_databases, not every database its app owns. (DEV-260) (#38)

## 1.8.0 (2026-03-12)

> [!WARNING]
> This release bumps the minimum required version of OpenTofu/Terraform to `1.11`.

### Feat

- Support creation of readonly database users. (WRSAT-447) (#35)

## 1.7.0 (2026-02-25)

### Feat

- Configure IAM users for IAM based authentication. (#31)

## 1.6.0 (2026-02-17)

### Feat

- Add long term backups configuration. (WRSAT-232) (#29)

## 1.5.1 (2026-01-20)

### Fix

- Added `cluster_resource_id` output. (#27)

## 1.5.0 (2026-01-20)

### Feat

- Added `cluster_id` output. (#25)

## 1.4.0 (2025-12-19)

### Feat

- Allow password rotation to be configured. (#23)

## 1.3.1 (2025-07-24)

### Fix

- Set final snapshot identifier. (#22)
- Only enable supported log exports. (#20)

## 1.3.0 (2025-05-09)

### Feat

- Reduce length of the monitoring role name with new (optional) `short_*` inputs. (#18)

### Fix

- Added default value for `cluster_parameters`. (#16)

## 1.2.0 (2025-04-24)

### Feat

- Allow database engine and version to be configured. (#15)
- Added more advanced security group configuration. (#13)

## 1.1.0 (2025-04-24)

### Feat

- Added support for cluster parameters. (#12)
- Configured CloudWatch log exports. (#11)
- Added IAM authentication and backup retention settings. (#8)
- Allow enabling the Data API. (#6)
- Allow the number of instances to be configured. (#7)

## 1.0.0 (2024-12-05)

### Feat

- Initial release. (#1)
