#!/bin/bash
# Installs HCC.SourceControl into a namespace of a running IRIS container and runs the README's
# admin checklist (steps 1-6) for it. Re-runnable.
#
#   scripts/install.sh <container> <namespace> <owner-username>
#
# GitLab settings come from the environment (all required except the CA file):
#   HCCSC_GITLAB      GitLab host, optionally :port, no scheme      e.g. gitlab.example.com
#   HCCSC_PROJECT     GitLab project ID (numeric or group%2Fproject)
#   HCCSC_SSL         name of the IRIS SSL configuration to use (created when HCCSC_CA_FILE is given)
#   HCCSC_TOKEN_FILE  file holding the GitLab access token for this namespace (copied in, then deleted)
#   HCCSC_CA_FILE     optional PEM file of the CA that signed GitLab's certificate
#   HCCSC_BRANCH      default branch (default: main)
#   HCCSC_HISTORY     local history snapshots kept per document (default: 25)
#
# Step 7 (importing code already on GitLab) is left to the administrator, in the namespace:
#   Do ##class(HCC.SourceControl.Hooks).SetUpFromGitLab()
set -e
C="$1"; NS="$2"; OWNER="$3"
if [ -z "$C" ] || [ -z "$NS" ] || [ -z "$OWNER" ]; then
    echo "usage: $0 <container> <namespace> <owner-username>" >&2
    exit 2
fi
for v in HCCSC_GITLAB HCCSC_PROJECT HCCSC_SSL HCCSC_TOKEN_FILE; do
    if [ -z "${!v}" ]; then echo "$v is not set" >&2; exit 2; fi
done
BRANCH="${HCCSC_BRANCH:-main}"
HISTORY="${HCCSC_HISTORY:-25}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
STAGE="/tmp/hccsc-$$"

docker exec "$C" mkdir -p "$STAGE"
docker cp "$HERE/src" "$C:$STAGE/src"
docker cp "$HERE/HCCSourceControl-en.xml" "$C:$STAGE/HCCSourceControl-en.xml"
docker cp "$HERE/scripts/hccscinstall.mac" "$C:$STAGE/hccscinstall.mac"
docker cp "$HCCSC_TOKEN_FILE" "$C:$STAGE/token"
CA=""
if [ -n "$HCCSC_CA_FILE" ]; then
    docker cp "$HCCSC_CA_FILE" "$C:$STAGE/ca.pem"
    CA="$STAGE/ca.pem"
fi
docker exec -u root "$C" chown -R irisowner "$STAGE" 2>/dev/null || true

docker exec -i "$C" iris session iris -U %SYS <<EOF | grep -v -E '^\s*$|^%SYS>|^Node:'
do \$system.OBJ.Load("$STAGE/hccscinstall.mac","ck-d")
set ok=\$\$run^hccscinstall("$NS","$OWNER","$STAGE","$CA","$HCCSC_SSL","$HCCSC_GITLAB","$HCCSC_PROJECT","$BRANCH","$HISTORY")
do ##class(%Routine).Delete("hccscinstall.mac")
halt
EOF
