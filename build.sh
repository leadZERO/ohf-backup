# Local test build only. Release images are built by GitHub Actions on a
# v* tag (.github/workflows/image.yml); bart no longer pushes to GHCR.
docker build --network=host -t ohf-backup:latest .
