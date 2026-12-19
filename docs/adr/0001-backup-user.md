# ADR 0001: Dedicated MySQL backup identity

- Status: Proposed
- Context: The CSS4003 Printing queue variant uses MySQL, a backup cron of `22 3 * * *` UTC, and seven-day S3 retention. The original CronJob used `app_ro`, which has SELECT on application tables but is not an explicit backup identity.
- Decision: Add a dedicated `backup` MySQL account with SELECT, SHOW VIEW and TRIGGER privileges on the `campus` database. Fetch its password from SSM SecureString and mount it in the backup CronJob. The backup job runs a non-destructive consistent `mysqldump` and uploads the resulting gzip to S3. Keep a tested, separately approved restoration process.
- Consequences: New initializations require a `backup_password` SSM parameter before the first MySQL startup. Existing MySQL volumes are not migrated by an init script: operators must create this user separately, with a password from SSM, using a privileged SQL session. The shell initialization script rejects unsupported quote/backslash characters for DB passwords; secret-generation procedures must use the supported alphabet. The new account does not fix the existing application `app_rw` schema DDL exception, which remains a follow-up task.
- Verification pending: A successful CronJob, S3 upload, lifecycle configuration, and isolated restore test must be recorded with evidence. No cloud runtime evidence is claimed by this ADR.
