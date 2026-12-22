#!/usr/bin/env bash
# Creates a small always-on Google Cloud VM that runs the Claude Code server.
# Secrets are NOT passed here: you add them over SSH afterwards (see README).
#   PROJECT=my-gcp-project ZONE=us-west1-b ./create-vm.sh
set -euo pipefail
: "${PROJECT:?set PROJECT to your Google Cloud project id}"
ZONE="${ZONE:-us-west1-b}"
NAME="${NAME:-claude-code}"
here="$(cd "$(dirname "$0")" && pwd)"

gcloud compute instances create "$NAME" \
  --project "$PROJECT" --zone "$ZONE" \
  --machine-type e2-standard-2 \
  --image-family debian-12 --image-project debian-cloud \
  --boot-disk-size 30GB \
  --no-address \
  --metadata-from-file startup-script="$here/startup.sh"

cat <<NEXT

VM "$NAME" is starting (no public IP: reach it over Tailscale).
Next:
  gcloud compute ssh $NAME --project $PROJECT --zone $ZONE --tunnel-through-iap
then follow "Finish on the VM" in code-server/README.md.
NEXT
