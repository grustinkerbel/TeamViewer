# IoT Asset Manager

Internal inventory and maintenance app for school IoT devices, including Deco units, Apple TV, Roku, and similar equipment. It supports local Administrator sign-in, manual device entry, CSV import, PostgreSQL persistence, audit history, and daily ICMP reachability checks.

## Services

- `frontend`: React + TypeScript staff interface
- `backend`: Django REST API and Django Admin
- `worker`: daily ping checks for active inventoried IP addresses only
- `db`: PostgreSQL
- `nginx`: reverse proxy and TLS termination

## Local development

1. Copy `.env.example` to `.env`, set a private `DJANGO_SECRET_KEY` and local database password, and set `MONITORED_DEVICE_NETWORKS` to the authorized IoT address ranges.
2. Start the stack: `docker compose -f docker-compose.yml -f docker-compose.dev.yml up --build`.
3. Create the first Administrator: `docker compose exec backend python manage.py createsuperuser`.
4. Open `http://localhost:8080`; sign in at `/admin/` before using inventory tools.

The worker checks each active inventory device with a known IP once per `CHECK_INTERVAL_SECONDS` (default: 86,400 seconds). It sends one ping per device, only when the address is inside `MONITORED_DEVICE_NETWORKS`; it never scans a subnet. A device may block ICMP or sleep, so missed pings are advisory rather than definitive proof of failure.

CSV imports require `asset_tag`, `device_type`, and `building`. Optional columns are `manufacturer,area,ip_address,model,serial_number,mac_address,status,notes`. Rows are reported individually; valid rows can be imported even if other rows contain errors.

## VMware deployment

Copy the project and `.env` to the host. Set `DJANGO_DEBUG=0`, `DJANGO_SECRET_KEY`, `DJANGO_ALLOWED_HOSTS`, and `DJANGO_CSRF_TRUSTED_ORIGINS` for the deployed hostname. Set `TLS_CERT_DIR=/etc/iot-asset-manager/tls`; place `fullchain.pem` and `privkey.pem` in that root-only directory, outside the project checkout, then start with:

```sh
docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build
```

The production Nginx service exposes ports 80 and 443, redirects HTTP to HTTPS, and mounts TLS material read-only. Keep the TLS private key and `.env` out of source control. The worker needs outbound ICMP access only to inventoried devices within the configured IoT ranges.

## Login troubleshooting

`MONITORED_DEVICE_NETWORKS` limits which device IP addresses can be entered and pinged; it does not allowlist staff client networks. `DJANGO_ALLOWED_HOSTS` must list the hostname or IP address users enter in their browser (without a scheme, port, or CIDR). If Django rejects an unsafe request from a different origin, `DJANGO_CSRF_TRUSTED_ORIGINS` must list the exact browser origin including its scheme, such as `https://iot.school.edu`.

If login returns 403, check whether the page says CSRF verification failed. Also confirm the account is active and has Django `is_staff=True` (the initial Administrator should be created with `createsuperuser`). Review backend logs with `docker compose logs backend --tail=100`.

## TeamViewer Host deployment

`Deploy-TeamViewer.ps1` installs TeamViewer Host silently. Run it from the OCS Inventory Rework Deploy PowerShell/script package using:

```text
powershell.exe -NoProfile -ExecutionPolicy Bypass -File Deploy-TeamViewer.ps1
```

Before the script runs, make sure the MSI is available at `C:\Windows\Temp\TeamViewer_Host.msi`. The script checks both 64-bit and 32-bit uninstall registry locations for the full TeamViewer client and skips installation if it finds one. Otherwise it installs the Host with `REMOVE=f.DesktopShortcut`, the configured custom configuration and assignment IDs, and no automatic restart.

The script writes its activity log to `C:\Windows\Temp\TeamViewerInstallLogs\TeamViewerHost-install.log` and the verbose Windows Installer log to `C:\Windows\Temp\TeamViewerInstallLogs\TeamViewerHost-msi.log`. Exit code `0` means success or skipped because the full client is installed; `1` means failure; MSI exit code `3010` is logged as success with a restart required.

Run the deployment with an account that can install software and write to `C:\Windows\Temp` (typically the OCS agent service account). Configure the package using the deployment options available in your OCS Rework console; the command above assumes the deployed script is named `Deploy-TeamViewer.ps1`.
