#!/usr/bin/env bash
# Prepares App Store signing for Anami on Codemagic, using the team's App Store Connect key
# and the Apple Distribution certificate already stored in Codemagic.
# 1) makes sure the app ID exists with Push Notifications on
# 2) finds the portal certificate that matches the identity in the keychain
# 3) reuses (or creates) the App Store profile and saves it for Xcode
set -euo pipefail
BUNDLE_ID="${BUNDLE_ID:-com.eazyabc.anami}"
PROFILE_NAME="Anami App Store (Codemagic)"
ASC="app-store-connect --no-color"

echo "== App ID $BUNDLE_ID"
$ASC bundle-ids list --bundle-id-identifier "$BUNDLE_ID" --strict-match-identifier --platform IOS --json > /tmp/bid.json || echo '[]' > /tmp/bid.json
BID_RES=$(python3 -c "import json;d=json.load(open('/tmp/bid.json'));print(d[0]['id'] if d else '')")
if [ -z "$BID_RES" ]; then
  $ASC bundle-ids create "$BUNDLE_ID" --name "Anami" --platform IOS --json > /tmp/bid-new.json
  BID_RES=$(python3 -c "import json;print(json.load(open('/tmp/bid-new.json'))['id'])")
  echo "created app ID ($BID_RES)"
fi
$ASC bundle-ids enable-capabilities "$BID_RES" --capability "Push Notifications" >/dev/null 2>&1 || true

echo "== Distribution certificate"
security find-identity -v -p codesigning | awk '/Distribution/{print toupper($2)}' > /tmp/hashes.txt
cat /tmp/hashes.txt
$ASC certificates list --type DISTRIBUTION IOS_DISTRIBUTION --json > /tmp/certs.json
CERT_ID=$(python3 - <<'PY'
import json, base64, hashlib
hashes = set(open('/tmp/hashes.txt').read().split())
for c in json.load(open('/tmp/certs.json')):
    der = base64.b64decode(c['attributes']['certificateContent'])
    if hashlib.sha1(der).hexdigest().upper() in hashes:
        print(c['id']); break
PY
)
if [ -z "$CERT_ID" ]; then echo "No portal certificate matches the keychain identity" >&2; exit 1; fi
echo "certificate $CERT_ID"

echo "== Provisioning profile"
# Look at every profile on this app ID (by resource id, then by identifier) and reuse an active App Store one.
$ASC bundle-ids profiles --bundle-ids "$BID_RES" --json > /tmp/prof.json 2>/dev/null \
  || $ASC bundle-ids profiles --bundle-ids "$BUNDLE_ID" --json > /tmp/prof.json 2>/dev/null || echo '[]' > /tmp/prof.json
PROF_ID=$(python3 - <<'PY'
import json
try: d = json.load(open('/tmp/prof.json'))
except Exception: d = []
for p in d:
    a = p.get('attributes', {})
    if a.get('profileState') == 'ACTIVE' and a.get('profileType') == 'IOS_APP_STORE':
        print(p['id']); break
PY
)
if [ -n "$PROF_ID" ]; then
  $ASC profiles get "$PROF_ID" --save >/dev/null
  echo "reused profile $PROF_ID"
else
  $ASC profiles create "$BID_RES" --type IOS_APP_STORE --certificate-ids "$CERT_ID" --name "$PROFILE_NAME $(date +%Y%m%d%H%M)" --save >/dev/null
  echo "created new profile"
fi
ls ~/Library/MobileDevice/Provisioning\ Profiles/
