# ADR 0001: Dedicated MySQL backup identity

- Status: Accepted — deployed and manually verified on 2026-12-19.
- Context: The CSS4003 Printing queue variant uses MySQL, a backup cron of `22 3 * * *` UTC, and seven-day S3 retention. The original CronJob used `app_ro`, which has SELECT on application tables but is not an explicit backup identity.
- Decision: Add a dedicated `backup` MySQL account with SELECT, SHOW VIEW and TRIGGER privileges on the `campus` database. Fetch its password from SSM SecureString and mount it in the backup CronJob. The backup job runs a non-destructive consistent `mysqldump` and uploads the resulting gzip to S3. Keep a tested, separately approved restoration process.
- Consequences: New initializations require a `backup_password` SSM parameter before the first MySQL startup. Existing MySQL volumes are not migrated by an init script: operators must create this user separately, with a password from SSM, using a privileged SQL session. The migration helper below performs this narrowly scoped change on the existing cluster. The shell initialization script rejects unsupported quote/backslash characters for DB passwords; secret-generation procedures must use the supported alphabet. The new account does not fix the existing application `app_rw` schema DDL exception, which remains a follow-up task.
- Verification: The operator supplied CloudShell output showing the dedicated-account backup Job completed in 16s, uploaded the dump, and restored four print jobs to an isolated MySQL pod. See [verification evidence](../verification/backup-restore-20261219.md). The next automatic scheduled execution after repair remains to be observed.

## Existing cluster migration

From a reviewed checkout on the existing CSS4003 k3s server (with its instance IAM role), run:

```bash
sudo bash ops/migrate-backup.sh --apply ops/backup.sh
````

This verifies both named nodes, reuses an existing valid SSM credential or creates a Standard SecureString, provisions the dedicated MySQL identity without restarting MySQL, merges only the new Kubernetes Secret key, updates the backup ConfigMap and patches the CronJob. It does not redeploy the app or recreate the database. It does not print the secret value. Subsequently create a Job from the CronJob and verify its dump and S3 upload; a separately controlled isolated restore is still required.

If the helper creates the parameter outside Terraform, adopt it into the previously existing Terraform state before a future apply (using the same Terraform working directory and variables):

```bash
terraform import 'aws_ssm_parameter.secret["db/backup_password"]' '/dv-takahindangen-rick-8477/db/backup_password'
```

Do not apply infrastructure changes until a reviewed plan confirms no unexpected replacements; protect the state file as sensitive. If the parameter is already managed by Terraform, no import is necessary.
