# Changelog

All notable changes to this project are documented in this file.
Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]
- Dedicated least-privilege MySQL backup account, retry logic and isolated restore drill.
- Private S3 attachments shared by all application replicas.
- Prometheus/Grafana and Loki/Alloy monitoring and structured centralized logs.
- CI-gated deployment to the existing k3s cluster using immutable ECR images, GitHub environment approval and SSM. Live CD deployment and release evidence are pending.

## [0.1.0] - 2026-12-08

### Added
- Personal variant table (`VARIANT.md`).
- Printing queue theme: `PrintJob` model (`print_jobs` table) and `/api/jobs` with `pages` and `status`.
- Password policy from the variant: minimum length 15, symbol optional (`AUTH_POLICY_REQUIRE_SYMBOL`),
  plus `ops/check_password_policy.py`.
- CI security gates: gitleaks, pip-audit, Trivy image scan, Trivy config scan, password policy check.

### Changed
- App name is now `printing-queue`; MySQL is the default engine in `.env.example`.
- MySQL password policy (`validate_password`) set to length 15 without a required symbol.

### Security
- Bumped fastapi, starlette, cryptography and python-multipart to fix known CVEs.
- Patched OS packages (openssl, zstd) in the container image.
