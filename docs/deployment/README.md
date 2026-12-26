# Deployment & Development Setup Guides

Use the platform-specific guide below. Dev setup is now kept inside the Windows/Linux deployment docs, not in a separate `docs/development/` folder.

## Guides

| File | Purpose |
|---|---|
| [K3S-PRODUCTION.md](K3S-PRODUCTION.md) | How production is deployed: CI, Flux, and k3s |
| [VPS-FRESH-UBUNTU-SETUP.md](VPS-FRESH-UBUNTU-SETUP.md) | Fresh Ubuntu VPS deployment with systemd (no longer used by production) |
| [STORAGE-MIGRATION.md](STORAGE-MIGRATION.md) | Plan for moving production storage from MinIO to Versity Gateway |
| [DEV-SETUP-WINDOWS.md](DEV-SETUP-WINDOWS.md) | Windows development setup |
| [DEV-SETUP-LINUX.md](DEV-SETUP-LINUX.md) | Linux development setup |

## Current local flow

1. Copy `.env.example` to `.env`
2. Start services with `docker compose up -d`
3. Run the app with `mvn spring-boot:run` or from your IDE
4. Check object storage at `http://localhost:9000/health`

## Notes

- Use `docker compose --profile with-db up -d` only if you want the Docker MariaDB too.
- Object storage is Versity Gateway; its files are in `data/storage`. If you used MinIO before, run `docker compose up -d --remove-orphans` once.
- The canonical signature bucket is `approval-signatures`; the app should auto-create it, but manual fallback must use the same name.
